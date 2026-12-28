# AGENTS.md — Harboria subscription bridge image

This public repository builds CLIProxyAPI (`router-for-me/CLIProxyAPI`) from pinned
upstream source plus one fix. The Harboria platform runs the result as its
subscription bridge, from `ghcr.io/harboria-ai/subscription-bridge`.

## Why it exists, and when it ends

CLIProxyAPI cannot serve Gemini Enterprise licenses. The fix,
`gemini-enterprise-license.patch`, is proposed upstream in
router-for-me/CLIProxyAPI#8689. On 15 December 2026 the maintainers closed the
issue router-for-me/CLIProxyAPI#9093 as not planned: they have no Gemini
Enterprise account to test with, and do not plan to merge #8689 or #8971. So
the platform runs this image for the foreseeable future: an upstream release
plus that patch, nothing else.

Harboria-ai/CLIProxyAPI holds the fix as one commit on each upstream tag it was
ported to, on the branch `gemini-enterprise-license-vX.Y.Z`. The branch
`antigravity-business-license-location` is the head of #8689, on v8.1.12:
leave it as it is.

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
- The build blocks only on what our patch can break: the tests of the Go
  packages that `gemini-enterprise-license.patch` changes, and `test-image.sh`.
  The `Dockerfile` reads the packages from the patch: the folder of each Go file
  that it adds, changes, removes or renames. Each of those packages runs all its
  tests, as an unprivileged user, on each architecture.
- Why: upstream CI never runs `go test`, and some upstream tests race real
  sockets against short deadlines. On GitHub's runners they fail now and then.
  Three publications of 8.1.12 in a row stopped on upstream tests that the patch
  does not touch.
- The complete upstream `go test ./...` still runs on each architecture, in the
  `upstream-suite` stage, and never blocks. The workflow exports its output,
  `upstream-tests.txt`, next to the vulnerability and SBOM reports: in the
  `reports-<arch>` artifact, and as `upstream-tests-<arch>.txt` in the release.
  A failure shows in the run summary, as a warning, and in the release notes.
- A patched package also holds upstream tests that do not exercise the patch,
  and they block too. If one of them fails now and then on the runners, re-run
  the failed job. When a re-run is no longer enough, correct the test with
  upstream's own fix, as below.
- `upstream-tests.patch` corrects one upstream test that fails on v8.1.31
  itself, and keeps every assertion:
  `TestAIStudioExecutorClaudeMalformedFunctionCallCancelAfterErrorRecordsConductorFailure`,
  in the patched package `internal/runtime/executor`. It stopped three of the
  five amd64 builds of 18 December 2026, the publication of 8.1.31-harboria.1
  twice. The correction is upstream's own, router-for-me/CLIProxyAPI#8685,
  still open on 28 December 2026 and not in v8.1.39, where the test is
  unchanged: drop it with the first upstream version that contains it.
- v8.1.31 to v8.1.39 need no skip: upstream fixed the kimi cases and the two
  tests that v8.1.12-harboria.N skipped or corrected (e4188d4d and later
  commits).
- Skip or correct a test only when it fails on the upstream release itself, by
  name, and say why where you do it: a `-skip` pattern on both `go test` runs in
  `Dockerfile`, or a test-only patch applied after the fix. Do not skip a test
  to make a publication pass. With a new upstream version, drop each correction
  and skip that upstream no longer needs. Never patch production source to make
  a test pass.
- The build does not run `go vet ./...`: v8.1.31 to v8.1.39 fail it
  themselves, in one upstream test file (`internal/pluginhost/host_test.go`).

## Move to a new upstream version

1. Resolve the commit of the tag:
   `git ls-remote https://github.com/router-for-me/CLIProxyAPI 'refs/tags/vX.Y.Z*'`.
   For an annotated tag, use the `^{}` line.
2. If that release contains the fix, retire this repository (see above).
3. Download `https://codeload.github.com/router-for-me/CLIProxyAPI/tar.gz/<commit>`
   into an empty folder and compute its SHA-256.
4. Port the fix in a CLIProxyAPI clone with Harboria-ai/CLIProxyAPI as a
   remote: check out the new tag, apply the current patch with
   `git apply -3 gemini-enterprise-license.patch`, and resolve each conflict
   by the intent of the fix, not by the text. Upstream moves this code often:
   v8.1.31 moved every AICode probe into `AICodeProbeRequest.NewRequest`
   (4c365e1b), and the license resource had to move there; v8.1.39 moved the
   catalog scope check into `coreauth.AntigravityCatalogScopeDenied`
   (c98cb68a), and the license exemption moved with it. Keep the requests
   on the wire as they are: the tests of the fix check URLs, queries, tokens and
   headers. Then `go vet` and `go test` the patched packages, commit, push the
   commit as `gemini-enterprise-license-vX.Y.Z`, and write the patch again:
   `git diff vX.Y.Z HEAD > gemini-enterprise-license.patch`.
5. Check that the patch applies to the archive. Extract the archive into an
   empty folder `src` outside any Git repository: inside one, `git apply` ignores
   the paths outside the current folder. Then, from this repository, run
   `git -C <path>/src apply --check "$PWD/gemini-enterprise-license.patch"`.
   The build runs `git apply` too, and it stops on any hunk that does not match.
   Check `upstream-tests.patch` the same way, after the fix, or drop it when the
   new version contains router-for-me/CLIProxyAPI#8685.
6. Update together: the archive URL, checksum, short commit and labels in
   `Dockerfile`, the revision and commit in `test-image.sh`, and `VERSION`
   (`X.Y.Z-harboria.1`). Drop each module bump that the new `go.mod` already
   covers, and add one for each module that the last nightly scan reports with
   a fixed release. A bump that makes an upstream test fail stays out, with the
   reason in `Dockerfile`: `klauspost/compress` past v1.17.4 defeats upstream's
   bound on zstd request bodies.
7. Compare the runtime stage of upstream's `Dockerfile` at the new tag, and
   `docker image inspect` of its upstream image, with this `Dockerfile`.
8. Build and check locally:
   `docker build -t closytalk-test/subscription-bridge:test .`, then
   `sh test-image.sh closytalk-test/subscription-bridge:test linux/<arch>`.
   Read the complete upstream suite too:
   `docker build --target upstream-test-report --output type=local,dest=<empty folder> .`
   writes `upstream-tests.txt` into that folder.
9. Read the clients that the bridge presents, for the platform. The Claude Code
   version is in the binary:
   `docker run --rm --entrypoint sh <image> -c 'grep -ao "claude-cli/[0-9.]*" /CLIProxyAPI/CLIProxyAPI | sort -u'`.
   The ChatGPT and Google user agents are in the source: `codexUserAgent` and
   `codexOriginator` in `internal/runtime/executor/codex_executor_request.go`,
   `AntigravityUserAgent` in `internal/misc/antigravity_version.go` (the latest
   Hub version of its changelist table).

## Keep up with upstream

Upstream publishes several releases a week: v8.1.12 to v8.1.31 took fifteen
days. We do not follow each one, but a long gap makes the port harder and
leaves fixed advisories in the published image. Move to the latest release:

- when the nightly scan reports a `CRITICAL`, or a `HIGH` that only a new Go
  release, a module bump or a new upstream release fixes. A fix in Debian
  packages alone needs only a rebuild (see "Publication and rollout");
- when the platform needs an upstream fix or a model that needs a newer client
  version: Anthropic refuses some models below a Claude Code version, and the
  bridge presents a fixed one;
- otherwise once a week. A scheduled T3 task checks the latest release and,
  when it is newer, ports the fix, builds, tests and opens the pull request.
  It never merges, tags or publishes.

## Consumers

Publishing updates no consumer. After a release, update its pins, by tag and
digest, in pull requests of their own, after the signature check:

- Harboria-ai/platform: `docker/docker-compose.yml` and
  `.github/deploy/docker-compose.{staging,production}.yml`, together; in
  `src/lib/ai/subscription/plan-quota.ts`, `BRIDGE_CLAUDE_CODE_VERSION` and the
  user agents that the bridge presents to ChatGPT and Google
  (`CODEX_USER_AGENT`, `CODEX_ORIGINATOR`, `ANTIGRAVITY_USER_AGENT`); the
  checks that `docker/subscription-bridge/README.md` lists for each bump. Its
  `src/lib/gateway/pdf-proofs.test.ts` fails on a new digest until the live
  PDF tests of the seats pass on it and `pdf-proofs.ts` names its version.
- Harboria-ai/shipyard: `templates/deploy/stack/docker-compose.yml` (by digest),
  `tests/Feature/Deploy/StackComposeTemplateTest.php`, and the version in
  `.agents/skills/shipyard-architecture/references/machine-metrics.md`.

## Required validation

- Both native architecture jobs must pass the tests of the patched packages in
  the build, `test-image.sh`, Trivy scanning and SBOM generation and, for
  publication, signature verification. Preserve provenance, SBOMs, full
  vulnerability reports and the reports of the complete upstream suite.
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
| `VERSION` = `X.Y.Z-harboria.N` | `vX.Y.Z-harboria.N` | `X.Y.Z-harboria.N` (no `v`, as the sandbox images) |

- `X.Y.Z` is the upstream version. `N` starts at 1 for each upstream version and
  grows with each change of the patch, Go or a base image on the same version.
- Only an owner of the organization creates a release tag. Nobody moves or
  deletes a `v*` tag, a rebuild tag included. Never overwrite a GHCR tag.
- For a rebuild with refreshed Debian packages, run `image.yml` on `main` with
  `publish`. It creates the tag `vX.Y.Z-harboria.N-rebuild.DATE.RUN.ATTEMPT` on
  the commit it built, publishes the image, then a prerelease. If the run fails
  after it created the tag, start a new rebuild from `main`.
- Verify the signature and an anonymous pull on both architectures before the
  platform pins a new release. Verify with cosign v3, as the workflow signs:
  cosign v2 does not find the signature and answers «no signatures found». Publishing does not update the platform: its
  compose pin, by tag and digest, is separate work.

## Slack configuration

The notifier reads the organization Actions **variable**
`SLACK_ALERTS_CHANNEL_WEBHOOK_URL`, as sandbox-image does.
Grant this repository access in the organization's **Variables** tab. Callers
pass the variable through a reusable workflow secret parameter, so GitHub masks
it in the logs. Only `main` and validated tag pushes send messages; pull
requests, forks and manual runs on other refs do not.

A message goes out only in these cases:

- A pipeline fails.
- A publication has more `CRITICAL` or `HIGH` findings on one architecture
  than the latest earlier release (`v*-harboria.*`, rebuilds included). The
  first release alerts only on `CRITICAL`.
- The nightly scan finds more `CRITICAL` or `HIGH` findings in the release
  than its most recent usable report from an earlier nightly run. When no
  such report is left, it compares with the report attached to the release.

A successful publication and a build on `main` that publishes nothing send
no message. The totals count every finding of each severity, with or without
a vendor fix, and the findings that `.trivyignore` keeps out of the gate.
`.github/scripts/baselines.py` finds the earlier reports.
