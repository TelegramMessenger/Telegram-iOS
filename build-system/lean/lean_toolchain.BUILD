# The pinned Lean release (MODULE.bazel, lean_toolchain). Only what the build runs is exposed: the `lean` binary,
# the dylibs it loads from lib/lean (rpath @executable_path/../lib/lean), and the standard library's sources and
# compiled modules; `lake`, for SyncCore's `bazel run` tools (build-system/lean/lean_tool.sh).

package(default_visibility = ["//visibility:public"])

exports_files([
    "bin/lake",
    "bin/lean",
])

filegroup(
    name = "runtime_libs",
    srcs = glob([
        "lib/lean/libInit_shared.dylib",
        "lib/lean/libleanshared*.dylib",
    ]),
)

filegroup(
    name = "stdlib_oleans",
    srcs = glob([
        "lib/lean/Init/**",
        "lib/lean/Init.*",
        "lib/lean/Std/**",
        "lib/lean/Std.*",
    ]),
)

# The compiler as a library (`import Lean`), for the build tools (the shaker and the bindings generator).
filegroup(
    name = "compiler_oleans",
    srcs = glob([
        "lib/lean/Lean/**",
        "lib/lean/Lean.*",
    ]),
)

filegroup(
    name = "stdlib_sources",
    srcs = glob([
        "src/lean/Init/**",
        "src/lean/Init.lean",
        "src/lean/Std/**",
        "src/lean/Std.lean",
    ]),
)
