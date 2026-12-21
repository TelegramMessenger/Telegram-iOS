
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "NetworkPrimitives",
    enable_modules = True,
    module_name = "NetworkPrimitives",
    srcs = glob([
        "Sources/**/*.m",
        "Sources/**/*.h",
    ]),
    copts = [
        "-Werror",
    ],
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    includes = [
        "PublicHeaders",
    ],
    deps = [
        "//submodules/EncryptionProvider:EncryptionProvider",
    ],
    sdk_frameworks = [
        "Foundation",
        "Security",
        "SystemConfiguration",
        "CFNetwork",
    ],
    sdk_dylibs = [
        "libz",
    ],
    visibility = [
        "//visibility:public",
    ],
)

load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

objc_library(
    name = "NetworkPrimitivesPrivateHeaders",
    testonly = True,
    hdrs = glob([
        "Sources/**/*.h",
    ]),
    includes = [
        "Sources",
    ],
    deps = [
        ":NetworkPrimitives",
    ],
)

objc_library(
    name = "NetworkPrimitivesTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.m",
        "Tests/**/*.h",
    ]),
    deps = [
        ":NetworkPrimitives",
        ":NetworkPrimitivesPrivateHeaders",
    ],
    sdk_frameworks = [
        "XCTest",
    ],
)

ios_test_runner(
    name = "NetworkPrimitivesTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "NetworkPrimitivesTests",
    tags = ["exclusive"],
    minimum_os_version = "15.0",
    runner = ":NetworkPrimitivesTestRunner",
    deps = [
        ":NetworkPrimitivesTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
