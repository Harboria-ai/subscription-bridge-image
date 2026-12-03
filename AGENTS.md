# AGENTS.md — Harboria subscription bridge image

This public repository builds CLIProxyAPI (`router-for-me/CLIProxyAPI`) from pinned
upstream source plus one fix. The Harboria platform runs the result as its
subscription bridge, from `ghcr.io/harboria-ai/subscription-bridge`.

## Why it exists, and when it ends

CLIProxyAPI v8.1.12 cannot serve Gemini Enterprise licenses. The fix,
`gemini-enterprise-license.patch`, is proposed upstream in
router-for-me/CLIProxyAPI#8689. Until an upstream release contains it, the
platform runs this image: the upstream release plus that patch, nothing else.

The runtime layout is the one of the upstream image (`eceasy/cli-proxy-api`):
working directory `/CLIProxyAPI`, command `./CLIProxyAPI`, user root, port 8317,
`TZ=Asia/Shanghai`. A compose file changes only its `image:` line.

Retire this repository when an upstream release contains the fix:

1. Pin the platform back to the upstream image of that release, by tag and digest.
2. Archive this repository. Publish no further release.
3. Keep the published GHCR tags: they stay available for a rollback.

## Update policy

- Submit changes through a pull request into `main`. Do not push to `main`,
  merge, tag, or publish without authorization in the current conversation.
- Keep base images and GitHub Actions pinned by digest or full commit SHA. Pin
  the upstream source as the codeload archive of one full commit, with its
  checksum.
- Build with the Go release line of the upstream images (`golang:1.26-bookworm`
  for v8.1.x), at its latest patch release, pinned by digest. The binary links
  against the glibc of the Debian runtime, so builder and runtime stay on the
  same Debian release.
- Keep upstream's build flags. `main.Version` is `v` plus the image version,
  `main.Commit` is the short upstream commit, `main.BuildDate` is the build time.
- The build runs the complete upstream `go test ./...` as an unprivileged user,
  on each architecture. Do not skip a test to make an update pass. The only skip
  is in `Dockerfile`, with its reason: the kimi cases at the terminal boundary
  of `TestApplyPatchNamedLateIdentityActualTransports` fail on v8.1.12 itself.
  Upstream fixed them in e4188d4d. Remove the skip with the first upstream
  version that contains that commit.
- `upstream-tests.patch` corrects two upstream tests that fail on v8.1.12
  itself, and keeps every assertion. It adds upstream's own entry for
  `conductor_home.go` (from e4188d4d) to the allowlist of
  `TestInPlaceByteWritesAreReviewed`. It makes
  `TestServiceHeartbeatFailoverDoesNotDrainBlockingScope` wait three seconds,
  not one, for a reconnect that comes one second after the loss. It also skips
  `TestResponsesWebsocketMidStreamOverloadConcurrentDisconnectDoesNotCloseEarly`
  with a `t.Skip` that says why: it timed out on GitHub's amd64 runners in most
  runs and passes locally; upstream CI never runs `go test`.
- On arm64 the build skips the whole `TestResponsesWebsocket*` family of
  `sdk/api/handlers/openai`: on GitHub's arm64 runners those tests close with
  1006 even alone and one at a time, and pass on a local arm64 machine. amd64
  runs them. The Go code is the same on both architectures.
- Skip a test only with that evidence, by name, and say why where it is
  skipped. With a new upstream version, drop each correction and skip that
  upstream no longer needs. Never patch production source to make a test pass.
- The build does not run `go vet ./...`: v8.1.12 itself fails it, in two
  upstream test files.

## Move to a new upstream version

1. Resolve the commit of the tag:
   `git ls-remote https://github.com/router-for-me/CLIProxyAPI 'refs/tags/vX.Y.Z*'`.
   For an annotated tag, use the `^{}` line.
2. If that release contains the fix, retire this repository (see above).
3. Download `https://codeload.github.com/router-for-me/CLIProxyAPI/tar.gz/<commit>`
   into an empty folder and compute its SHA-256.
4. Rebase the fix branch onto the new tag in a CLIProxyAPI clone, then write the
   patch again: `git diff vX.Y.Z <branch> > gemini-enterprise-license.patch`.
5. Check that the patch applies to the archive. Extract the archive into an
   empty folder `src` outside any Git repository: inside one, `git apply` ignores
   the paths outside the current folder. Then, from this repository, run
   `git -C <path>/src apply --check "$PWD/gemini-enterprise-license.patch"`.
   The build runs `git apply` too, and it stops on any hunk that does not match.
   Check `upstream-tests.patch` the same way, after the fix.
6. Update together: the archive URL, checksum, short commit and labels in
   `Dockerfile`, the revision and commit in `test-image.sh`, and `VERSION`
   (`X.Y.Z-harboria.1`).
7. Compare the runtime stage of upstream's `Dockerfile` at the new tag, and
   `docker image inspect` of its upstream image, with this `Dockerfile`.
8. Build and check locally:
   `docker build -t closytalk-test/subscription-bridge:test .`, then
   `sh test-image.sh closytalk-test/subscription-bridge:test linux/arm64`.

## Required validation

- Both native architecture jobs must pass the upstream suite in the build,
  `test-image.sh`, Trivy scanning and SBOM generation and, for publication,
  signature verification. Preserve provenance, SBOMs and full vulnerability reports.
- `CRITICAL` is the blocking gate. Review `HIGH` and other findings in the PR.
  Do not lower the gate or skip an architecture. Fix a finding first: a Go
  module with a fixed release is bumped in the `Dockerfile`, as `pion/dtls/v3` is.
  Only a finding the distribution itself does not ship goes in `.trivyignore`,
  with the reason, the source that says so, and an `exp:` date that forces a
  new review. The reports keep every finding.
- `security.yml` runs on every PR and nightly: zizmor fails on any unsuppressed
  workflow finding, Trivy rescans the latest stable release by digest on both
  architectures with the same gate.
- Run the notification tests with
  `python3 -m unittest discover -s .github/scripts -p 'test_*.py'`.
- The PR explains changed versions and digests, validation results, findings
  and any rollout requirement for the platform. Keep commits in English.

## Publication and rollout

| Version file | Git release tag | GHCR tag |
|---|---|---|
| `VERSION` = `X.Y.Z-harboria.N` | `vX.Y.Z-harboria.N` | `vX.Y.Z-harboria.N` |

- `X.Y.Z` is the upstream version. `N` starts at 1 for each upstream version and
  grows with each change of the patch, Go or a base image on the same version.
- Only an owner of the organization creates a release tag. Nobody moves or
  deletes a `v*` tag, a rebuild tag included. Never overwrite a GHCR tag.
- For a rebuild with refreshed Debian packages, run `image.yml` on `main` with
  `publish`. It creates the tag `vX.Y.Z-harboria.N-rebuild.DATE.RUN.ATTEMPT` on
  the commit it built, publishes the image, then a prerelease. If the run fails
  after it created the tag, start a new rebuild from `main`.
- Verify the signature and an anonymous pull on both architectures before the
  platform pins a new release. Publishing does not update the platform: its
  compose pin, by tag and digest, is separate work.

## Slack configuration

The notifier reads the organization Actions **variable**
`SLACK_DEVELOPMENT_CHANNEL_WEBHOOK_URL`, as Platform and sandbox-image do.
Grant this repository access in the organization's **Variables** tab. Callers
pass the variable through a reusable workflow secret parameter, so GitHub masks
it in the logs. Only `main` and validated tag pushes send messages; pull
requests, forks and manual runs on other refs do not.
