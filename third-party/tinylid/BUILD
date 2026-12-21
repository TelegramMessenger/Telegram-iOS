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

# Our patches to tinylid (`patches/`, see its README), applied in this order to a copy of the submodule's sources: the
# submodule stays at its pin, and each patch can go upstream as it is (as third-party/tinyasr does).
_PATCHES = [
    "patches/0001-host-classifier.patch",
]

_TINYLID_SRCS = glob(["tinylid/src/**/*.rs"])

# The patched crate's Rust sources, as the genrule writes them.
_PATCHED_RS = ["patched/" + f[len("tinylid/"):] for f in _TINYLID_SRCS]

# A copy of the submodule's sources and header under `patched/`, with the patches applied (`patch -F0`: a patch whose
# context no longer matches fails the build instead of landing somewhere else).
genrule(
    name = "tinylid_patched",
    srcs = _TINYLID_SRCS + ["tinylid/include/tinylid.h"] + _PATCHES,
    outs = _PATCHED_RS + ["patched/include/tinylid.h"],
    cmd_bash = "\n".join([
        "set -e",
        "OUT=$(RULEDIR)/patched",
        "rm -rf \"$$OUT\" && mkdir -p \"$$OUT/src\" \"$$OUT/include\"",
        "for f in $(SRCS); do",
        "  case \"$$f\" in",
        "    *.patch) ;;",
        "    */tinylid/src/*) r=\"$${f#*/tinylid/src/}\"; mkdir -p \"$$OUT/src/$$(dirname \"$$r\")\"; cp \"$$f\" \"$$OUT/src/$$r\" ;;",
        "    */tinylid/include/*) cp \"$$f\" \"$$OUT/include/\" ;;",
        "  esac",
        "done",
    ] + ["patch -p1 -s -F0 -d \"$$OUT\" < $(location {})".format(p) for p in _PATCHES]),
)

rust_static_library(
    name = "tinylid_archive",
    crate_name = "tinylid",
    crate_root = "patched/src/lib.rs",
    srcs = _PATCHED_RS,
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
    hdrs = ["patched/include/tinylid.h"],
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
