load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")
load("@rules_shell//shell:sh_test.bzl", "sh_test")

# The Lean 4 runtime the sync core runs on (VENDOR.md: sources, versions, local changes). Built optimized in
# every configuration, as Lean's own release build is: the core's objects live in it.

exports_files(["runtime_lean_exports.txt"])

cc_library(
    name = "libuv",
    srcs = glob([
        "libuv/src/*.c",
        "libuv/src/*.h",
        "libuv/src/unix/*.c",
        "libuv/src/unix/*.h",
    ]),
    hdrs = glob(["libuv/include/**/*.h"]),
    includes = ["libuv/include"],
    copts = [
        "-O3",
        "-DNDEBUG",
        "-std=gnu90",
        "-fvisibility=hidden",
        "-fno-strict-aliasing",
        "-w",
        "-D_DARWIN_UNLIMITED_SELECT=1",
        "-D_DARWIN_USE_64_BIT_INODE=1",
        "-D_FILE_OFFSET_BITS=64",
        "-D_LARGEFILE_SOURCE",
        "-Ithird-party/lean-runtime/libuv/src",
    ],
)

cc_library(
    name = "mimalloc",
    # static.c includes the rest of the allocator's sources; they are inputs, not compiled on their own.
    srcs = ["mimalloc/lean_static.cpp"],
    additional_compiler_inputs = glob([
        "mimalloc/src/**/*.c",
        "mimalloc/src/**/*.h",
        "mimalloc/include/**/*.h",
    ]),
    copts = [
        "-std=c++20",
        "-DMI_SHARED_LIB",
        "-DMI_SHARED_LIB_EXPORT",
        "-O3",
        "-DNDEBUG",
        "-DMI_WIN_NOREDIRECT",
        "-DMI_SECURE=0",
        "-w",
        "-Ithird-party/lean-runtime/mimalloc/include",
    ],
)

cc_library(
    name = "lean_runtime",
    srcs = glob([
        "lean/runtime/**/*.cpp",
        "lean/runtime/**/*.h",
        "lean/util/*.h",
    ]) + ["lean/githash.h"],
    additional_compiler_inputs = glob([
        "mimalloc/src/**/*.c",
        "mimalloc/src/**/*.h",
        "mimalloc/include/**/*.h",
    ]),
    hdrs = glob(["lean/include/lean/*.h"]),
    includes = ["lean/include"],
    # Without LEAN_MULTI_THREAD, lthread runs its function inline and start-up never returns from uv_run. It is a
    # define (not a copt) so that every C file compiled against lean.h sees the same configuration.
    defines = ["LEAN_MULTI_THREAD"],
    copts = [
        "-std=c++20",
        "-O3",
        "-DNDEBUG",
        "-DLEAN_EXPORTING",
        "-D__CLANG__",
        "-DMI_SHARED_LIB",
        "-DMI_SHARED_LIB_EXPORT",
        "-DMI_WIN_NOREDIRECT",
        "-DMI_SECURE=0",
        "-fvisibility=hidden",
        "-fvisibility-inlines-hidden",
        "-ffp-contract=off",
        "-w",
        "-Ithird-party/lean-runtime/lean",
        "-Ithird-party/lean-runtime/mimalloc/src",
        "-Ithird-party/lean-runtime/mimalloc/include",
    ],
    deps = [
        ":libuv",
        ":mimalloc",
    ],
    visibility = ["//visibility:public"],
)

genrule(
    name = "stdlib_stubs",
    srcs = ["runtime_lean_exports.txt"],
    outs = ["tests/stdlib_stubs.c"],
    tools = ["tests/make_stdlib_stubs.py"],
    cmd = "python3 $(location tests/make_stdlib_stubs.py) $(location runtime_lean_exports.txt) $@",
    testonly = True,
)

cc_test(
    name = "LeanRuntimeInitTests",
    srcs = [
        "tests/runtime_init_test.c",
        ":stdlib_stubs",
    ],
    deps = [":lean_runtime"],
)

sh_test(
    name = "RuntimeLeanExportsTest",
    srcs = ["tests/check_runtime_exports.sh"],
    args = [
        "$(rootpath tests/check_runtime_exports.py)",
        "$(rootpath runtime_lean_exports.txt)",
        "$(rootpaths :lean_runtime)",
        "$(rootpaths :libuv)",
        "$(rootpaths :mimalloc)",
    ],
    data = [
        "runtime_lean_exports.txt",
        "tests/check_runtime_exports.py",
        ":lean_runtime",
        ":libuv",
        ":mimalloc",
    ],
)
