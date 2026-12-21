load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Call video's sharpening and upscaling rules, and Apple's upscaler session. Foundation, CoreGraphics, Metal,
# CoreVideo and VideoToolbox only, so all of it runs on the Mac.
swift_library(
    name = "CallVideoFilter",
    module_name = "CallVideoFilter",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test; the shader tests run on the Mac's GPU, the upscaler's on its VideoToolbox.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Calls/CallVideoFilter:CallVideoFilterTests`.
swift_test(
    name = "CallVideoFilterTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":CallVideoFilter",
    ],
    # The shaders are compiled from source on the Mac's GPU; the frame feeds the comparison sheet.
    data = [
        "//submodules/TelegramUI/Components/Calls/CallScreen:CallVideoFilterMetalSources",
        "Tests/Resources/call-frame.jpg",
    ],
)
