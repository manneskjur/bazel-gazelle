"""Gazelle's binaries, prebuilt by manneskjur/bazel-gazelle's Oja release workflow.

Upstream gazelle compiles its binaries from source: `go_repository_tools` runs
`go build` inside a repository rule on every fresh output base, and
`gazelle_binary` compiles gazelle and its language extensions. This extension
downloads the same binaries, built from the unmodified upstream release by
`.github/workflows/oja-prebuilt.yml` on the `oja-prebuilt-<version>` branch of
the fork, and pinned here by sha256. Nothing falls back to a source build.

It creates:

- `oja_gazelle_go_repository_tools`: the host's `fetch_repo`, `gazelle` and
  `generate_repo_config`, laid out as upstream's
  `@bazel_gazelle_go_repository_tools`, which `MODULE.bazel` replaces with it
  through `override_repo`. Repository rules run them on the host.
- `oja_gazelle`: `:gazelle_python` (Oja's go, proto and Python composition) and
  `:gazelle` (upstream's `@gazelle//cmd/gazelle`), each selecting the target
  platform's binary, because `gazelle()` and `gazelle_test()` build their
  `gazelle` attribute in the target configuration.

The release's `SHA256SUMS` names every asset; `sha256s` takes its lines. An
asset name carries the Go version that built it, and the extension requires
exactly the assets of the declared `go_version` on every platform, so Oja's
`GO_VERSION` cannot move without a release built with it.
"""

# Platform -> (Bazel os, Bazel cpu), as //tools/bazel/toolchains:pinned_tools.bzl.
_PLATFORMS = {
    "darwin-arm64": ("macos", "aarch64"),
    "linux-amd64": ("linux", "x86_64"),
    "linux-arm64": ("linux", "aarch64"),
    "windows-amd64": ("windows", "x86_64"),
}

# What upstream's go_repository_tools builds (internal/go_repository_tools.bzl).
_GO_REPOSITORY_TOOLS = ["fetch_repo", "gazelle", "generate_repo_config"]

# Hub target -> asset prefix, for the binaries Oja builds with gazelle_binary.
_BINARIES = {
    "gazelle": "gazelle",
    "gazelle_python": "gazelle_python",
}

# Upstream's _GO_REPOSITORY_TOOLS_BUILD_FILE, verbatim: go_repository and
# go_deps resolve `@bazel_gazelle_go_repository_tools//:bin/<tool>{extension}`.
_GO_REPOSITORY_TOOLS_BUILD_FILE = """
package(default_visibility = ["//visibility:public"])

filegroup(
    name = "fetch_repo",
    srcs = ["bin/fetch_repo{extension}"],
)

filegroup(
    name = "gazelle",
    srcs = ["bin/gazelle{extension}"],
)

filegroup(
    name = "generate_repo_config",
    srcs = ["bin/generate_repo_config{extension}"],
)

exports_files(["ROOT"])
"""

def _extension(platform):
    return ".exe" if platform.startswith("windows-") else ""

def _asset(prefix, go_version, platform):
    return "{}-go{}-{}{}".format(prefix, go_version, platform, _extension(platform))

def _identifier(platform):
    return platform.replace("-", "_")

def _expected_assets(go_version):
    assets = []
    for platform in _PLATFORMS:
        for tool in _GO_REPOSITORY_TOOLS:
            assets.append(_asset("go_repository_tools-" + tool, go_version, platform))
        for prefix in _BINARIES.values():
            assets.append(_asset(prefix, go_version, platform))
    return assets

def _host_platform(mctx):
    name = mctx.os.name.lower()
    if name.startswith("mac os"):
        os = "darwin"
    elif name == "linux":
        os = "linux"
    elif name.startswith("windows"):
        os = "windows"
    else:
        fail("No prebuilt gazelle for host OS {}".format(repr(mctx.os.name)))
    arch = {"aarch64": "arm64", "amd64": "amd64", "arm64": "arm64", "x86_64": "amd64"}.get(mctx.os.arch)
    platform = "{}-{}".format(os, arch)
    if platform not in _PLATFORMS:
        fail("No prebuilt gazelle for host {} {}".format(repr(mctx.os.name), repr(mctx.os.arch)))
    return platform

def _download(rctx, asset, output):
    return rctx.download(
        url = [url.format(artifact = asset) for url in rctx.attr.urls],
        output = output,
        sha256 = rctx.attr.sha256s[asset],
        executable = True,
        block = False,
    )

def _go_repository_tools_impl(rctx):
    # The platform is an attribute, not rctx.os, so the repository's identity
    # (and any repository contents cache key) names the binaries it holds.
    platform = rctx.attr.platform
    extension = _extension(platform)
    pending = [
        _download(
            rctx,
            _asset("go_repository_tools-" + tool, rctx.attr.go_version, platform),
            "bin/{}{}".format(tool, extension),
        )
        for tool in _GO_REPOSITORY_TOOLS
    ]
    for download in pending:
        download.wait()
    rctx.file("BUILD.bazel", _GO_REPOSITORY_TOOLS_BUILD_FILE.format(extension = extension), False)
    rctx.file("ROOT", "", False)
    return rctx.repo_metadata(reproducible = True)

_go_repository_tools = repository_rule(
    implementation = _go_repository_tools_impl,
    attrs = {
        "go_version": attr.string(mandatory = True),
        "platform": attr.string(mandatory = True, values = _PLATFORMS.keys()),
        "sha256s": attr.string_dict(mandatory = True),
        "urls": attr.string_list(mandatory = True),
    },
)

def _binary_impl(rctx):
    output = rctx.attr.binary + _extension(rctx.attr.platform)
    _download(rctx, _asset(_BINARIES[rctx.attr.binary], rctx.attr.go_version, rctx.attr.platform), output).wait()
    rctx.file("BUILD.bazel", 'exports_files([{}], visibility = ["//visibility:public"])\n'.format(repr(output)))
    return rctx.repo_metadata(reproducible = True)

_binary = repository_rule(
    implementation = _binary_impl,
    attrs = {
        "binary": attr.string(mandatory = True, values = _BINARIES.keys()),
        "go_version": attr.string(mandatory = True),
        "platform": attr.string(mandatory = True, values = _PLATFORMS.keys()),
        "sha256s": attr.string_dict(mandatory = True),
        "urls": attr.string_list(mandatory = True),
    },
)

def _hub_impl(rctx):
    build = ['package(default_visibility = ["//visibility:public"])']
    for platform, (os, cpu) in _PLATFORMS.items():
        build.append("config_setting(name = {}, constraint_values = {})".format(
            repr(platform),
            repr(["@platforms//os:" + os, "@platforms//cpu:" + cpu]),
        ))
    for binary in _BINARIES:
        build.append("alias(name = {}, actual = select({}, no_match_error = {}))".format(
            repr(binary),
            repr({
                ":" + platform: "@oja_{}_{}//:{}{}".format(binary, _identifier(platform), binary, _extension(platform))
                for platform in _PLATFORMS
            }),
            repr("No prebuilt {} for this target platform; the release covers {}.".format(binary, ", ".join(_PLATFORMS))),
        ))
    rctx.file("BUILD.bazel", "\n\n".join(build) + "\n")
    return rctx.repo_metadata(reproducible = True)

_hub = repository_rule(implementation = _hub_impl)

def _gazelle_prebuilt_impl(mctx):
    releases = [(module, tag) for module in mctx.modules for tag in module.tags.release]
    if len(releases) != 1 or not releases[0][0].is_root:
        fail("gazelle_prebuilt needs exactly one release tag, declared by the root module")
    tag = releases[0][1]
    expected = _expected_assets(tag.go_version)
    missing = [asset for asset in expected if asset not in tag.sha256s]
    unexpected = [asset for asset in tag.sha256s if asset not in expected]
    if missing or unexpected:
        fail("gazelle_prebuilt.release(go_version = {}) needs exactly the release's SHA256SUMS for Go {}; missing {}, unexpected {}. A Go upgrade needs a prebuilt release built with it.".format(
            repr(tag.go_version),
            tag.go_version,
            missing,
            unexpected,
        ))
    if not tag.urls or any([("{artifact}" not in url) for url in tag.urls]):
        fail("gazelle_prebuilt.release urls must each contain {artifact}")
    common = {"go_version": tag.go_version, "sha256s": tag.sha256s, "urls": tag.urls}

    _go_repository_tools(name = "oja_gazelle_go_repository_tools", platform = _host_platform(mctx), **common)
    for binary in _BINARIES:
        for platform in _PLATFORMS:
            _binary(name = "oja_{}_{}".format(binary, _identifier(platform)), binary = binary, platform = platform, **common)
    _hub(name = "oja_gazelle")

    # The host's go_repository_tools differ by OS and architecture.
    return mctx.extension_metadata(
        reproducible = True,
        root_module_direct_deps = ["oja_gazelle", "oja_gazelle_go_repository_tools"],
        root_module_direct_dev_deps = [],
    )

gazelle_prebuilt = module_extension(
    implementation = _gazelle_prebuilt_impl,
    os_dependent = True,
    arch_dependent = True,
    tag_classes = {
        "release": tag_class(attrs = {
            "go_version": attr.string(
                mandatory = True,
                doc = "Oja's GO_VERSION; every asset name carries the Go version that built it.",
            ),
            "sha256s": attr.string_dict(
                mandatory = True,
                doc = "The release's SHA256SUMS: asset name -> sha256.",
            ),
            "urls": attr.string_list(
                mandatory = True,
                doc = "Download URL templates; `{artifact}` is replaced by the asset name.",
            ),
        }),
    },
    doc = "Downloads gazelle's prebuilt binaries; see this file's docstring.",
)
