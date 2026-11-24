load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")
load(
    "@build_bazel_rules_apple//apple:resources.bzl",
    "apple_resource_bundle",
    "apple_resource_group",
)
load("//build-system/bazel-utils:plist_fragment.bzl",
    "plist_fragment",
)

filegroup(
    name = "CameraMetalResources",
    srcs = glob([
        "MetalResources/**/*.*",
    ]),
    visibility = ["//visibility:public"],
)

plist_fragment(
    name = "CameraBundleInfoPlist",
    extension = "plist",
    template =
    """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.Camera</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleName</key>
    <string>Camera</string>
    """
)

apple_resource_bundle(
    name = "CameraBundle",
    infoplists = [
        ":CameraBundleInfoPlist",
    ],
    resources = [
        ":CameraMetalResources",
    ],
    visibility = ["//visibility:public"],
)

swift_library(
    name = "Camera",
    module_name = "Camera",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Utils/DeviceModel",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "CameraTests",
    srcs = [
        "Sources/CameraAudioWriterFormat.swift",
        "Sources/CameraCaptureMode.swift",
        "Sources/CameraCaptureModeChange.swift",
        "Sources/CameraVideoOrientation.swift",
        "Tests/CameraAudioWriterFormatTests.swift",
        "Tests/CameraCaptureModeTests.swift",
        "Tests/CameraCaptureModeChangeTests.swift",
        "Tests/CameraVideoOrientationTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
)
