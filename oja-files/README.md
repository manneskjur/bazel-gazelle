# Oja files: prebuilt gazelle

Gazelle 0.54.0 compiles its binaries from source wherever it is used. Oja runs these binaries in two places. `go_repository` and `go_deps` run `@bazel_gazelle_go_repository_tools`, which `go build`s `gazelle`, `fetch_repo` and `generate_repo_config` inside a repository rule on every fresh output base. `gazelle()` and `gazelle_test()` run a `gazelle_binary` that Bazel compiles, about 70 Go packages plus tree-sitter through cgo for the Python extension. This fork's `.github/workflows/oja-prebuilt.yml` builds those binaries once per release. Oja downloads them with `prebuilt.bzl`, pinned by sha256, with no fallback to a source build.

Nothing on this branch changes gazelle. The branch carries only the workflow and `oja-files/`.

## Why a fork

Upstream ships no prebuilt binaries. The v0.54.0 release has only the source archive and its attestations. Its repository rule gives the reason (`internal/go_repository_tools.bzl`):

> go_repository depends on two Go binaries: fetch_repo and gazelle. We can't build these with Bazel inside a repository rule, and we don't want to manage prebuilt binaries, so we build them in here with go build, using whichever SDK rules_go is using.

[bazel-contrib/bazel-gazelle#2195](https://github.com/bazel-contrib/bazel-gazelle/issues/2195), "Offer binary installation", is still open. The maintainer, jayconrod, replied on 2025-10-09:

> We've talked a little about prebuilt binaries, but as I understand, Bazel has some upcoming caching features that would solve most of the issues we have with building from source.

`aspect_gazelle_prebuilt` ships a prebuilt gazelle, but with Aspect's own set of language extensions. Oja wants exactly the binaries it builds today, with output identical to them. So the fork builds Oja's own composition, and also `go_repository_tools`, which no prebuilt replaces.

## Assets

Each release is tagged `<upstream tag>-oja.<n>`, for example `v0.54.0-oja.1`. It publishes the following for `darwin-arm64`, `linux-amd64`, `linux-arm64` and `windows-amd64` (the Windows names end in `.exe`), together with `SHA256SUMS` and a build provenance attestation for each file:

| Asset | Built as | Oja uses it for |
|---|---|---|
| `go_repository_tools-fetch_repo-go<GO>-<platform>` | `@bazel_gazelle_go_repository_tools//:fetch_repo` | `go_repository` and `go_deps` fetches |
| `go_repository_tools-gazelle-go<GO>-<platform>` | `@bazel_gazelle_go_repository_tools//:gazelle` | BUILD files for external Go modules |
| `go_repository_tools-generate_repo_config-go<GO>-<platform>` | `@bazel_gazelle_go_repository_tools//:generate_repo_config` | WORKSPACE mode only; shipped so the repository matches upstream's |
| `gazelle_python-go<GO>-<platform>` | `gazelle/BUILD.bazel` `//:gazelle` (proto, go and `rules_python_gazelle_plugin` 2.5.2's python, `pure = "off"`) | Oja's `//:gazelle_binary`: `//tools:gazelle`, `//tools:gazelle_test` |
| `gazelle-go<GO>-<platform>` | `@gazelle//cmd/gazelle` | `tools/bazel/go_gazelle.bzl` |

`<GO>` is the Go version that built the asset. It is `GO_VERSION` in `gazelle_binary/MODULE.bazel`, which must equal Oja's `GO_VERSION`.

## How they are built

`gazelle_binary/` is a Bazel workspace that resolves gazelle, rules_go, rules_python and rules_python_gazelle_plugin from the BCR at the versions Oja uses. It also downloads Go at Oja's version and sets Oja's `--@rules_go//go/config:pure` default. Its module graph is therefore Oja's own:

- **The repository tools** are the output of upstream's own `go_repository_tools` rule, reached with `use_repo`. They get the same flags and ldflags (`BazelModuleVersion` and `IsBazelModule`) without anything copying them. On darwin-arm64, each of the three is byte-identical to the one Oja's output base builds.
- **The gazelle binaries** are Oja's `gazelle_binary` composition and upstream's `cmd/gazelle`. Linux and Windows link them statically: Oja's Linux targets have glibc 2.31, and on Windows the binary needs no MinGW DLL. Windows compiles cgo with MSYS2's MinGW GCC, because rules_go refuses MSVC for cgo.
- **The BCR's gazelle** is upstream's release archive. On linux-amd64 the workflow diffs it against the checked-out upstream tag. The only difference allowed is the `version` line in `MODULE.bazel`, which the BCR fills in.
- **A smoke test** runs each gazelle binary on its own runner, and the Python extension parses a file through tree-sitter.

One difference from Oja remains. Oja's root `go.mod` (hcsshim) raises `golang.org/x/sync` to v0.25.0 and `golang.org/x/sys` to v0.50.0 in Oja's `go_deps` resolution, so Oja links them into its gazelle. The prebuilt links the versions gazelle and the plugin require, v0.23.0 and v0.48.0. Generated BUILD files are identical.

## Keeping in step with Oja

Moving Oja's `GO_VERSION`, gazelle, rules_go or `rules_python_gazelle_plugin` needs a new release. Update `gazelle_binary/MODULE.bazel` (and rebase this branch on a new upstream tag for a gazelle move), tag it, and paste the new `SHA256SUMS` into Oja. The asset names carry the Go version, and `prebuilt.bzl` requires exactly the assets for Oja's `GO_VERSION`. A Go bump without a release therefore fails module resolution, naming the missing assets.

## Consuming

`prebuilt.bzl` belongs in Oja as `tools/bazel/toolchains/gazelle/prebuilt.bzl`, with an empty `BUILD.bazel` beside it.

```python
gazelle_prebuilt = use_extension("//tools/bazel/toolchains/gazelle:prebuilt.bzl", "gazelle_prebuilt")
gazelle_prebuilt.release(
    go_version = GO_VERSION,
    # One entry per line of the release's SHA256SUMS.
    sha256s = {
        "gazelle-go1.26.12-darwin-arm64": "…",
        # …
    },
    urls = ["https://github.com/manneskjur/bazel-gazelle/releases/download/v0.54.0-oja.1/{artifact}"],
)
use_repo(gazelle_prebuilt, "oja_gazelle", "oja_gazelle_go_repository_tools")

# go_repository and go_deps (isolated usages too) run the prebuilt host tools.
gazelle_non_module_deps = use_extension("@gazelle//internal/bzlmod:non_module_deps.bzl", "non_module_deps")
override_repo(
    gazelle_non_module_deps,
    bazel_gazelle_go_repository_tools = "oja_gazelle_go_repository_tools",
)
```

The prebuilts are then wired in three places:

- In `BUILD.bazel`, drop `gazelle_binary` and use `gazelle(name = "gazelle", gazelle = "@oja_gazelle//:gazelle_python")`.
- In `tools/BUILD.bazel`, use `gazelle = "@oja_gazelle//:gazelle_python"`.
- In `tools/bazel/go_gazelle.bzl`, pass `gazelle = "@oja_gazelle//:gazelle"`.

The `rules_python_gazelle_plugin` dev dependency can go.

The two kinds of binary are selected on different platforms:

- **`oja_gazelle_go_repository_tools`** holds the host's binaries. Repository rules run on the host, and the extension, which depends on the host OS and architecture, passes the platform as an attribute. The repository's identity therefore names its contents.
- **`@oja_gazelle//:gazelle_python` and `:gazelle`** select on the target platform, because the `gazelle` attribute of `gazelle()`/`gazelle_test()` is `cfg = "target"` and accepts a single executable file. For `bazel run` the target platform is the host; a test runs where its target platform runs. Each platform's binary is its own repository, so only the selected one is downloaded.

The extension fails in these cases:

- the host has no asset;
- the `release` tag is missing, or declared by a module other than the root;
- the sha256 key set is not exactly the assets for `go_version`;
- a URL template lacks `{artifact}`.

A target platform without an asset fails analysis.
