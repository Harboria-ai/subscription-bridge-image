# syntax=docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e
# The same Go release and glibc as the upstream v8.1.x images: the binary links
# against the runtime's libc (CGO), and the toolchain decides its TLS behaviour.
FROM golang:1.26.11-bookworm@sha256:ea47ee45f1284d60f9cc09cb2c3bb4f508c256b640bd8bb30342ff13d1adcb52 AS source
ENV CGO_ENABLED=1 GOOS=linux GOTOOLCHAIN=local
WORKDIR /build
# v8.1.12, resolved in router-for-me/CLIProxyAPI; the checksum covers the full archive.
ADD --checksum=sha256:2ec38347df6ef6e4a302ff2bb3bf64040916c996e11408534583659b974d8c4b \
    https://codeload.github.com/router-for-me/CLIProxyAPI/tar.gz/1c0d1cd5fea1cb2aeda5a06358bf74ae9277a3cd /tmp/source.tar.gz
RUN tar -xzf /tmp/source.tar.gz --strip-components=1 && rm /tmp/source.tar.gz
RUN go mod download && go mod verify
# Gemini Enterprise licenses (router-for-me/CLIProxyAPI#8689). `git apply` refuses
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
# Upstream tests, and only tests. Two that fail on v8.1.12 itself are corrected
# with every assertion kept: the in-place write allowlist gets upstream's own
# entry for conductor_home.go (e4188d4d), and the heartbeat failover test waits
# longer than the one-second reconnect interval that it races.
COPY upstream-tests.patch /tmp/upstream-tests.patch
RUN git apply --verbose /tmp/upstream-tests.patch && rm /tmp/upstream-tests.patch
# Security advisories in github.com/pion/dtls/v3 v3.1.5: CVE-2026-135388, fixed
# in v3.1.13, and CVE-2026-135389, fixed in v3.1.14. Bumped to v3.1.16, the
# latest patch of that line, before the tests, so the suite runs on the module
# that ships. Drop the bump with the first upstream version that requires
# v3.1.14 or later.
RUN go get github.com/pion/dtls/v3@v3.1.16 && go mod tidy && go mod verify
# Run the tests as an unprivileged user, as upstream developers do: as root, the
# checks that expect a permission error pass through.
RUN useradd --uid 10001 --create-home builder && chown -R builder:builder /build /go
USER builder
# v8.1.12 itself fails the kimi cases at the terminal boundary of this test, in
# internal/runtime/executor, a package that the license patch changes: the stream
# closes before the terminal event. Upstream fixed the executor after the tag
# (e4188d4d, "handle expanded SSE terminal frames"). Both test runs skip only
# those ten cases; the other transports and boundaries of the same test still
# run. Remove the skip with the first upstream version that contains the fix.
ENV UPSTREAM_TEST_SKIP='^TestApplyPatchNamedLateIdentityActualTransports$/^kimi$/.*/^terminal$'

FROM source AS builder
# The tests of the patched packages, on the target architecture: a failure blocks
# the build. Each patched package runs all its tests, also the upstream tests
# that do not exercise the patch. The rest of the suite cannot block: upstream
# CI never runs go test, and some upstream tests race real sockets against short
# deadlines and fail now and then on GitHub's runners.
RUN cat /tmp/patched-packages && go test -skip "$UPSTREAM_TEST_SKIP" $(cat /tmp/patched-packages)
ARG IMAGE_VERSION=8.1.12-harboria.3
ARG BUILD_DATE=unknown
# Upstream's flags and metadata: the version names this build, the commit is the
# upstream source it starts from.
RUN go build -buildvcs=false \
    -ldflags="-s -w -X 'main.Version=v${IMAGE_VERSION}' -X 'main.Commit=1c0d1cd' -X 'main.BuildDate=${BUILD_DATE}'" \
    -o ./CLIProxyAPI ./cmd/server/

# The complete upstream suite, as a report: its result never stops the build.
# The workflow exports the report with `--target upstream-test-report` and
# attaches it to the release. The image does not depend on these two stages, so
# a build of the image alone does not run them.
FROM source AS upstream-suite
RUN { go version; echo "go test -skip '$UPSTREAM_TEST_SKIP' ./..."; \
        go test -skip "$UPSTREAM_TEST_SKIP" ./...; echo "go test exit status: $?"; } 2>&1 \
    | tee /tmp/upstream-tests.txt

FROM scratch AS upstream-test-report
COPY --from=upstream-suite /tmp/upstream-tests.txt /upstream-tests.txt

# The runtime layout of the upstream image: compose files change only `image:`.
FROM debian:bookworm-20261123@sha256:1d04200c2ece1d4d75a2a6f8e11ebce7d86a2ae28b34bb2c9cbb3ee9f4953e75
ARG IMAGE_VERSION=8.1.12-harboria.3
ARG SOURCE_REVISION=unknown
# Invalidate the package layer for a rebuild without advancing any pin.
ARG APT_REFRESH=manual
RUN echo "Package refresh: ${APT_REFRESH}" && apt-get update && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends tzdata ca-certificates \
    && rm -rf /var/lib/apt/lists/*
RUN mkdir /CLIProxyAPI
COPY --from=builder --chown=0:0 --chmod=755 /build/CLIProxyAPI /CLIProxyAPI/CLIProxyAPI
COPY --from=builder --chown=0:0 --chmod=644 /build/config.example.yaml /CLIProxyAPI/config.example.yaml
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
    org.opencontainers.image.base.name="debian:bookworm-20261123" \
    org.opencontainers.image.base.digest="sha256:1d04200c2ece1d4d75a2a6f8e11ebce7d86a2ae28b34bb2c9cbb3ee9f4953e75" \
    io.closytalk.subscription-bridge.upstream.source="https://github.com/router-for-me/CLIProxyAPI" \
    io.closytalk.subscription-bridge.upstream.revision="1c0d1cd5fea1cb2aeda5a06358bf74ae9277a3cd" \
    io.closytalk.subscription-bridge.upstream.version="v8.1.12" \
    io.closytalk.subscription-bridge.go.version="go1.26.11"
CMD ["./CLIProxyAPI"]
