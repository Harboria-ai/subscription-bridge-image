# syntax=docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e
# The same Go release and glibc as the upstream v8.1.x images: the binary links
# against the runtime's libc (CGO), and the toolchain decides its TLS behaviour.
FROM golang:1.26.12-bookworm@sha256:d82c8c8dab5c865232fec0667bc1d1e7796800739ec1cac0c9ba88dd744adeb0 AS source
ENV CGO_ENABLED=1 GOOS=linux GOTOOLCHAIN=local
WORKDIR /build
# v8.1.33, resolved in router-for-me/CLIProxyAPI; the checksum covers the full archive.
ADD --checksum=sha256:acfd9e7d73fcad1dde3c54b7b896970e39b5a92b76350d44acb308a27fa18caf \
    https://codeload.github.com/router-for-me/CLIProxyAPI/tar.gz/eaa493953b0e41801e6db03d7deda2367e3f0bab /tmp/source.tar.gz
RUN tar -xzf /tmp/source.tar.gz --strip-components=1 && rm /tmp/source.tar.gz
RUN go mod download && go mod verify
# Gemini Enterprise licenses (router-for-me/CLIProxyAPI#8689, ported to each
# upstream version in Harboria-ai/CLIProxyAPI). `git apply` refuses
# any hunk that does not match exactly, so a stale patch stops the build.
# The tests that block the build are those of the packages that the patch
# changes: the folder of each Go file that it adds, changes, removes or renames.
# The list comes from the patch itself, so it follows each new version of it.
# Each file of a Git patch has one `diff --git a/<old> b/<new>` line, so a
# rename gives both folders. A folder that the patch empties is not a package.
COPY gemini-enterprise-license.patch /tmp/gemini-enterprise-license.patch
RUN git apply --verbose /tmp/gemini-enterprise-license.patch \
    && sed -n 's|^diff --git a/\(.*\) b/\(.*\)$|\1\n\2|p' /tmp/gemini-enterprise-license.patch \
        | grep '\.go$' | xargs -n1 dirname | sort -u \
        | while read -r dir; do if [ -d "$dir" ]; then echo "./$dir"; fi; done > /tmp/patched-packages \
    && test -s /tmp/patched-packages && rm /tmp/gemini-enterprise-license.patch
# Upstream tests, and only tests. One that fails on v8.1.31 itself, and is
# unchanged in v8.1.33, is corrected with every assertion kept:
# TestAIStudioExecutorClaudeMalformedFunctionCallCancelAfterErrorRecordsConductorFailure,
# in the patched package internal/runtime/executor. It cancels the request when
# it reads the error payload, and the conductor sometimes reads the error chunk
# only after that cancel, so it records no failure and the test times out. It
# stopped three of the five amd64 builds of 18 December 2026. The correction is
# upstream's own, router-for-me/CLIProxyAPI#8685: cancel on the error chunk,
# which the conductor forwards only after it records the failure. Drop it with
# the first upstream version that contains #8685.
COPY upstream-tests.patch /tmp/upstream-tests.patch
RUN git apply --verbose /tmp/upstream-tests.patch && rm /tmp/upstream-tests.patch
# Security advisories in modules that v8.1.33 still requires, each bumped before
# the tests, so the suite runs on the modules that ship. Drop a bump with the
# first upstream version that requires its fixed release or later.
# - github.com/pion/dtls/v3 v3.1.5: CVE-2026-135388, fixed in v3.1.13, and
#   CVE-2026-135389, fixed in v3.1.14. Bumped to v3.1.16, the latest patch of
#   that line.
# - golang.org/x/net v0.62.0: CVE-2026-97044 and CVE-2026-97047, fixed in
#   v0.64.0. Bumped to v0.64.0, which also moves x/crypto, x/sync, x/sys and
#   x/text to the releases it requires.
# Not bumped: github.com/klauspost/compress v1.17.4 (CVE-2026-63209, fixed in
# v1.18.7, and CVE-2026-116591, fixed in v1.20.2, both HIGH). Every release
# after v1.17.4 decodes a single-segment zstd frame past
# WithDecoderMaxWindow, the bound that upstream's request log relies on: with
# any of them, upstream's TestCaptureRequestInfoDoesNotDecodeASingleSegmentBomb
# fails, v1.21.0 on v8.1.33 included. Bump it when upstream moves past v1.17.4
# or bounds that decoder in another way.
RUN go get github.com/pion/dtls/v3@v3.1.16 golang.org/x/net@v0.64.0 \
    && go mod tidy && go mod verify
# Run the tests as an unprivileged user, as upstream developers do: as root, the
# checks that expect a permission error pass through.
RUN useradd --uid 10001 --create-home builder && chown -R builder:builder /build /go
USER builder

FROM source AS builder
# The tests of the patched packages, on the target architecture: a failure blocks
# the build. Each patched package runs all its tests, also the upstream tests
# that do not exercise the patch. The rest of the suite cannot block: upstream
# CI never runs go test, and some upstream tests race real sockets against short
# deadlines and fail now and then on GitHub's runners.
RUN cat /tmp/patched-packages && go test $(cat /tmp/patched-packages)
ARG IMAGE_VERSION=8.1.33-harboria.1
ARG BUILD_DATE=unknown
# Upstream's flags and metadata: the version names this build, the commit is the
# upstream source it starts from.
RUN go build -buildvcs=false \
    -ldflags="-s -w -X 'main.Version=v${IMAGE_VERSION}' -X 'main.Commit=eaa4939' -X 'main.BuildDate=${BUILD_DATE}'" \
    -o ./CLIProxyAPI ./cmd/server/

# The complete upstream suite, as a report: its result never stops the build.
# The workflow exports the report with `--target upstream-test-report` and
# attaches it to the release. The image does not depend on these two stages, so
# a build of the image alone does not run them.
FROM source AS upstream-suite
RUN { go version; echo "go test ./..."; \
        go test ./...; echo "go test exit status: $?"; } 2>&1 \
    | tee /tmp/upstream-tests.txt

FROM scratch AS upstream-test-report
COPY --from=upstream-suite /tmp/upstream-tests.txt /upstream-tests.txt

# The runtime layout of the upstream image: compose files change only `image:`.
FROM debian:bookworm-20261218@sha256:b67460dbc208490b4a9bc304fbf64bdbba683ac535343686e2fe5639eeffd9e6
ARG IMAGE_VERSION=8.1.33-harboria.1
ARG SOURCE_REVISION=unknown
# Invalidate the package layer for a rebuild without advancing any pin.
ARG APT_REFRESH=manual
RUN echo "Package refresh: ${APT_REFRESH}" && apt-get update && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends tzdata ca-certificates \
    && rm -rf /var/lib/apt/lists/*
RUN mkdir /CLIProxyAPI
COPY --from=builder --chown=0:0 --chmod=755 /build/CLIProxyAPI /CLIProxyAPI/CLIProxyAPI
COPY --from=builder --chown=0:0 --chmod=644 /build/config.example.yaml /CLIProxyAPI/config.example.yaml
# Upstream's image leaves its licence out. The MIT License asks for the copyright
# lines and the permission notice with every copy, and this one is ours.
COPY --from=builder --chown=0:0 --chmod=644 /build/LICENSE /CLIProxyAPI/LICENSE
WORKDIR /CLIProxyAPI
EXPOSE 8317
ENV TZ=Asia/Shanghai
# Upstream's step, kept as it is: /etc/localtime is a symlink to Etc/UTC, so `cp`
# writes the Shanghai zone through it.
RUN cp /usr/share/zoneinfo/${TZ} /etc/localtime && echo "${TZ}" > /etc/timezone
LABEL org.opencontainers.image.source="https://github.com/Harboria-ai/subscription-bridge-image" \
    org.opencontainers.image.title="CLIProxyAPI with the Gemini Enterprise license fix" \
    org.opencontainers.image.version="${IMAGE_VERSION}" \
    org.opencontainers.image.revision="${SOURCE_REVISION}" \
    org.opencontainers.image.licenses="MIT" \
    org.opencontainers.image.base.name="debian:bookworm-20261218" \
    org.opencontainers.image.base.digest="sha256:b67460dbc208490b4a9bc304fbf64bdbba683ac535343686e2fe5639eeffd9e6" \
    io.closytalk.subscription-bridge.upstream.source="https://github.com/router-for-me/CLIProxyAPI" \
    io.closytalk.subscription-bridge.upstream.revision="eaa493953b0e41801e6db03d7deda2367e3f0bab" \
    io.closytalk.subscription-bridge.upstream.version="v8.1.33" \
    io.closytalk.subscription-bridge.go.version="go1.26.12"
CMD ["./CLIProxyAPI"]
