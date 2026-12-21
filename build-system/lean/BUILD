# Build rules for the Lean sync core (lean.bzl), the Lean toolchain's BUILD file, and the standard library the
# core links.

load("@lean_stdlib_modules//:modules.bzl", "LEAN_STDLIB_MODULES")
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load(":lean.bzl", "LEAN_C_COPTS", "lean_stdlib_c")

exports_files([
    "closure.py",
    "lean_build.py",
    "lean_tool.sh",
    "lean_toolchain.BUILD",
    "run_python.sh",
])


lean_stdlib_c(
    name = "lean_stdlib_c",
    modules = LEAN_STDLIB_MODULES,
    visibility = ["//visibility:public"],
)

# The module list as a file, for lean_build.py's rewrite of a package's standard-library initializer calls.
genrule(
    name = "lean_stdlib_modules_txt",
    outs = ["lean_stdlib_modules.txt"],
    cmd = "printf '%s\\n' " + " ".join(LEAN_STDLIB_MODULES) + " > $@",
    visibility = ["//visibility:public"],
)

# Every module of the closure, compiled; the link keeps what the core reaches, and the shaker decides which of its
# constants are initialized (submodules/TelegramCore/SyncCore/Tools/Shaker.lean).
cc_library(
    name = "lean_stdlib",
    srcs = [":lean_stdlib_c"],
    copts = LEAN_C_COPTS,
    deps = ["//third-party/lean-runtime:lean_runtime"],
    visibility = ["//visibility:public"],
)

# `lean --version` of the pinned toolchain: a quick check that the toolchain resolves and runs.
genrule(
    name = "lean_version",
    outs = ["lean_version.txt"],
    tools = [
        "@lean_toolchain//:bin/lean",
        "@lean_toolchain//:runtime_libs",
    ],
    cmd = "$(execpath @lean_toolchain//:bin/lean) --version > $@",
)
