# Oja files: prebuilt gazelle repository tools

Gazelle's `go_repository` and `go_deps` run `@bazel_gazelle_go_repository_tools`, which `go build`s `gazelle`, `fetch_repo` and `generate_repo_config` inside a repository rule on every fresh output base. This fork's `.github/workflows/oja-prebuilt.yml` builds those three tools once per release. Oja downloads them, pinned by sha256, with no fallback to a source build.

Nothing on this branch changes gazelle. The branch carries only the workflow and `oja-files/`.

## Why a fork

Upstream ships no prebuilt binaries: a release has only the source archive and its attestations. Its repository rule gives the reason (`internal/go_repository_tools.bzl`):

> go_repository depends on two Go binaries: fetch_repo and gazelle. We can't build these with Bazel inside a repository rule, and we don't want to manage prebuilt binaries, so we build them in here with go build, using whichever SDK rules_go is using.

[bazel-contrib/bazel-gazelle#2195](https://github.com/bazel-contrib/bazel-gazelle/issues/2195) asks upstream for binaries.

## Assets

Each release is tagged `<upstream tag>-oja.<n>`, for example `v0.55.0-oja.1`. It publishes `go_repository_tools-<tool>-go<GO>-<platform>` for each tool on `darwin-arm64`, `linux-amd64`, `linux-arm64` and `windows-amd64` (the Windows names end in `.exe`), with `SHA256SUMS` and a build provenance attestation for each file. `<GO>` is `GO_VERSION` in `gazelle_binary/MODULE.bazel`, which must equal Oja's.

Releases before `v0.55.0-oja.1` also carried `gazelle` and `gazelle_python`, complete gazelle binaries. Oja builds its own with Bazel, so they are gone.

## How they are built

`gazelle_binary/` is a Bazel workspace that resolves gazelle and rules_go from the BCR at the versions Oja uses and downloads Go at Oja's version. The tools are the output of upstream's own `go_repository_tools` rule, reached with `use_repo`, so they get upstream's flags and ldflags without anything copying them. The workflow then:

- runs the built `gazelle` on its own runner;
- checks that the Linux tools are static;
- on linux-amd64, compares the BCR's gazelle with the checked-out upstream tag. The only difference allowed is the `version` line in `MODULE.bazel`, which the BCR fills in.

## Keeping in step with Oja

Moving Oja's Go or gazelle needs a new release. Oja's `tools/bazel/toolchains/gazelle/README.md` has the steps, and its `prebuilt.bzl` beside that file consumes the release and refuses a mismatched one.
