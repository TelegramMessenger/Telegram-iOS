load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@rules_rust//rust:defs.bzl", "rust_static_library")

# tinylid (https://github.com/dkaraush/tinylid, the submodule in ./tinylid): spoken language identification, used by
# the composer's dictation (submodules/TelegramUI/Components/Chat/ChatInputDictationEngine). See CLAUDE.md.
#
# The flags follow third-party/tinyasr/BUILD, which explains them: pinned -Copt-level=3 (rules_rust would otherwise
# follow the debug compilation mode), NO -Clto (all Rust archives share one std), -Cpanic=abort, and the `std` feature
# so the crate doesn't compile its own allocator and panic runtime.
_TINYLID_FLAGS = [
    "-Copt-level=3",
    "-Ccodegen-units=1",
    "-Cpanic=abort",
]

rust_static_library(
    name = "tinylid_archive",
    crate_name = "tinylid",
    crate_root = "tinylid/src/lib.rs",
    srcs = glob(["tinylid/src/**/*.rs"]),
    crate_features = [
        "std",
        "c-api",
    ],
    edition = "2024",
    rustc_flags = _TINYLID_FLAGS,
    version = "0.1.0",
)

objc_library(
    name = "TinyLID",
    module_name = "TinyLID",
    enable_modules = True,
    hdrs = ["tinylid/include/tinylid.h"],
    deps = [":tinylid_archive"],
    visibility = ["//visibility:public"],
)

# For the engine's host tests only: no build embeds it; the app downloads the server's copy. Gzipped since dc720ee, as
# the server serves it; the tests unzip it with the engine's own `Gunzip` (`TestResources.tinylidModelURL`).
filegroup(
    name = "model",
    srcs = ["tinylid/tinylid.bin.gz"],
    visibility = ["//visibility:public"],
)
