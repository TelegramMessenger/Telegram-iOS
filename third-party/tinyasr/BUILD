load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@rules_rust//rust:defs.bzl", "rust_static_library", "rust_test")

# tinyasr (https://github.com/dkaraush/tinyasr, the submodule in ./tinyasr): on-device streaming speech recognition,
# used by the composer's dictation (submodules/TelegramUI/Components/Chat/ChatInputDictationEngine). See CLAUDE.md.
#
# Pinned, not inherited. rules_rust follows Bazel's compilation mode, so under --configuration=debug_* the recognizer
# would otherwise compile at -Copt-level=0 and fall far behind real time.
#
# NO -Clto, deliberately (the crate's own Cargo profile asks for thin LTO, which is for cargo builds). Every
# rust_static_library in the app embeds the same std object members, and ld64 pulls an archive member only to resolve
# a still-undefined symbol, so the app links ONE std shared by all the Rust archives. LTO would internalize std into
# this archive's objects and duplicate it.
#
# -Cpanic=abort: a panic cannot unwind across `extern "C"` anyway. Consequence to know: a tinyasr bug is an app crash.
#
# The `std` feature is required, not only for speed: without it the crate compiles its own `#[global_allocator]`,
# `#[panic_handler]` and `rust_eh_personality`, which would collide with tinylid's and the other archives'. With `std`
# it also detects `dotprod` at runtime, so no target-feature flag is needed and older chips take the f32 path.
_TINYASR_FLAGS = [
    "-Copt-level=3",
    "-Ccodegen-units=1",
    "-Cpanic=abort",
]

# Our patches to tinyasr (`patches/`, see its README), applied in this order to a copy of the submodule's sources: the
# submodule stays at its pin, and each patch can go upstream as it is.
_PATCHES = [
    "patches/0001-host-encoder.patch",
    "patches/0002-file-speed.patch",
    "patches/0003-file-output.patch",
    "patches/0004-profile.patch",
    "patches/0005-speech-ahead.patch",
    "patches/0006-head-state.patch",
    "patches/0007-capped-search-beside.patch",
]

# Files the patches add (relative to the crate root), which the copy doesn't have before them.
_PATCH_NEW_FILES = [
    "src/host.rs",
    "src/prof.rs",
]

_TINYASR_SRCS = glob(["tinyasr/src/**/*.rs"])

# The patched crate's Rust sources, as the genrule writes them.
_PATCHED_RS = ["patched/" + f[len("tinyasr/"):] for f in _TINYASR_SRCS] + ["patched/" + f for f in _PATCH_NEW_FILES if f.endswith(".rs")]

# A copy of the submodule's sources and header under `patched/`, with the patches applied (`patch -F0`: a patch whose
# context no longer matches fails the build instead of landing somewhere else), as `third-party/libvpx` does.
genrule(
    name = "tinyasr_patched",
    srcs = _TINYASR_SRCS + ["tinyasr/include/tinyasr.h"] + _PATCHES,
    outs = _PATCHED_RS + ["patched/include/tinyasr.h"] + ["patched/" + f for f in _PATCH_NEW_FILES if not f.endswith(".rs")],
    cmd_bash = "\n".join([
        "set -e",
        "OUT=$(RULEDIR)/patched",
        "rm -rf \"$$OUT\" && mkdir -p \"$$OUT/src\" \"$$OUT/include\"",
        "for f in $(SRCS); do",
        "  case \"$$f\" in",
        "    *.patch) ;;",
        "    */tinyasr/src/*) r=\"$${f#*/tinyasr/src/}\"; mkdir -p \"$$OUT/src/$$(dirname \"$$r\")\"; cp \"$$f\" \"$$OUT/src/$$r\" ;;",
        "    */tinyasr/include/*) cp \"$$f\" \"$$OUT/include/\" ;;",
        "  esac",
        "done",
    ] + ["patch -p1 -s -F0 -d \"$$OUT\" < $(location {})".format(p) for p in _PATCHES]),
)

# The archive the app links: tinyasr's C API (`tinyasr/include/tinyasr.h`, patched), one copy of tinyasr and of std.
rust_static_library(
    name = "tinyasr_archive",
    crate_name = "tinyasr",
    crate_root = "patched/src/lib.rs",
    srcs = _PATCHED_RS,
    crate_features = [
        "std",
        "c-api",
    ],
    edition = "2024",
    rustc_flags = _TINYASR_FLAGS,
    version = "0.1.0",
)

objc_library(
    name = "TinyASR",
    module_name = "TinyASR",
    enable_modules = True,
    hdrs = [
        "patched/include/tinyasr.h",
    ],
    deps = [":tinyasr_archive"],
    visibility = ["//visibility:public"],
)

# The models the crate's own tests read, unzipped: `TINYASR_TEST_VAD`, `TINYASR_TEST_ASR`.
genrule(
    name = "test_vad",
    srcs = ["tinyasr/models/silero_vad.onnx.gz"],
    outs = ["test-models/silero_vad.onnx"],
    cmd_bash = "gunzip -c $< > $@",
)

genrule(
    name = "test_asr",
    srcs = ["tinyasr/models/en-ru-uk.tzf.gz"],
    outs = ["test-models/en-ru-uk.tzf"],
    cmd_bash = "gunzip -c $< > $@",
)

# The crate's own unit tests (`#[cfg(test)]`), patched, on the host:
# `./build-input/bazel-9.2.0-darwin-arm64 test //third-party/tinyasr:tinyasr_unit_tests`. Without -Cpanic=abort (the
# test harness catches panics). `TINYASR_TEST_SPEECH`: a minute of real speech with pauses (the dictation engine's
# talk clip) for the VAD's batched-pass test; synthetic audio never reaches a speech state.
rust_test(
    name = "tinyasr_unit_tests",
    crate_name = "tinyasr",
    crate_root = "patched/src/lib.rs",
    srcs = _PATCHED_RS,
    crate_features = [
        "std",
    ],
    data = [
        ":test_asr",
        ":test_vad",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:Tests/Clips/en-talk.wav",
    ],
    edition = "2024",
    env = {
        "TINYASR_TEST_ASR": "$(rootpath :test_asr)",
        "TINYASR_TEST_SPEECH": "$(rootpath //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:Tests/Clips/en-talk.wav)",
        "TINYASR_TEST_VAD": "$(rootpath :test_vad)",
    },
    rustc_flags = ["-Copt-level=3"],
)

# The recognizer packs and the voice activity model every pack needs, gzipped: the same files the server lists
# (messages.getTranscriptionModels). For the engine's host tests only: no build embeds them; the app downloads them.
filegroup(
    name = "models",
    srcs = [
        "tinyasr/models/ar.tzf.gz",
        "tinyasr/models/bg-sr-hr-bs-sl-mk.tzf.gz",
        "tinyasr/models/en-es-it-pt.tzf.gz",
        "tinyasr/models/en-fa.tzf.gz",
        "tinyasr/models/en-km.tzf.gz",
        "tinyasr/models/en-ru-uk.tzf.gz",
        "tinyasr/models/fr-de.tzf.gz",
        "tinyasr/models/he.tzf.gz",
        "tinyasr/models/hi-mr-ur.tzf.gz",
        "tinyasr/models/id-ms.tzf.gz",
        "tinyasr/models/ja.tzf.gz",
        "tinyasr/models/kk-ky.tzf.gz",
        "tinyasr/models/ko.tzf.gz",
        "tinyasr/models/nl-sv-no-da-is-af.tzf.gz",
        "tinyasr/models/pl-cs-sk.tzf.gz",
        "tinyasr/models/silero_vad.onnx.gz",
        "tinyasr/models/tinylid.bin.gz",
        "tinyasr/models/tr-az.tzf.gz",
        "tinyasr/models/uz.tzf.gz",
        "tinyasr/models/vi.tzf.gz",
        "tinyasr/models/zh.tzf.gz",
    ],
    visibility = ["//visibility:public"],
)
