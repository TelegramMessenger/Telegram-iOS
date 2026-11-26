load("@rules_cc//cc:cc_library.bzl", "cc_library")

# Abseil as Chromium vendors it for WebRTC M159 (chromium/src/third_party@63d42f6e6a, abseil-cpp d9b93ccc; the tree is
# Chromium's abseil-cpp without its Bazel files and Windows symbol lists). WebRTC's own sources only: no tests, test
# helpers, benchmarks, mocks, flags or log library, no Windows or other-platform files.
absl_exclude = [
    "absl/flags/**",
    "absl/log/**",
    "absl/**/*_test.cc",
    "absl/**/*_test_common.cc",
    "absl/**/*_test_helpers.cc",
    "absl/**/*_testing.cc",
    "absl/**/*_benchmark.cc",
    "absl/**/*_benchmarks.cc",
    "absl/**/*benchmark*.cc",
    "absl/**/test_*.cc",
    "absl/**/*test_util*.cc",
    "absl/**/*mock*.cc",
    "absl/**/*_fuzz*.cc",
    "absl/**/*gentables*.cc",
    "absl/**/print_hash_of.cc",
    "absl/**/chi_square.cc",
    "absl/**/distribution_test_util.cc",
    "absl/**/stack_consumption.cc",
    "absl/**/exception_safety_testing.cc",
    "absl/**/pow10_helper.cc",
    "absl/**/*_win*.cc",
    "absl/**/*win32*.cc",
    "absl/**/*_emscripten*.cc",
    "absl/**/testing/**",
    "absl/**/*_test_inst*.cc",
    "absl/**/*_test_common.cc",
    "absl/**/status_matchers.cc",
]

absl_headers = glob(["absl/**/*.h"], exclude = ["absl/flags/**"])

absl_inc_files = glob(["absl/**/*.inc"])

absl_sources = glob(["absl/**/*.cc"], exclude = absl_exclude)

cc_library(
    name = "absl",
    hdrs = absl_headers + absl_inc_files,
    srcs = absl_sources,
    cxxopts = [
        "-std=c++20",
    ],
    deps = [
    ],
    copts = [
        "-Ithird-party/webrtc/absl",
        "-DABSL_ALLOCATOR_NOTHROW=1",
    # NDEBUG exactly where WebRTC defines it (everywhere but the app's debug build): absl's hash tables run their
    # debug checks when NDEBUG is not defined (SwisstableDebugEnabled), and out-of-line table code built in debug mode
    # beside inline code built without it corrupts a table (the first insert into WebRtcVoiceEngine's send channel set).
    ] + select({
        "//third-party/webrtc:debug_build": [],
        "//conditions:default": ["-DNDEBUG"],
    }),
    visibility = ["//visibility:public"],
)
