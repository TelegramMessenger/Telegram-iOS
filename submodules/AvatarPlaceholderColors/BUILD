load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "AvatarPlaceholderColors",
    module_name = "AvatarPlaceholderColors",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramCore:TelegramCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# For the tests of the extensions that draw placeholders: which gradient a rendered placeholder has.
swift_library(
    name = "AvatarPlaceholderColorsTestSupport",
    module_name = "AvatarPlaceholderColorsTestSupport",
    testonly = True,
    srcs = glob([
        "TestSupport/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":AvatarPlaceholderColors",
    ],
    visibility = [
        "//visibility:public",
    ],
)
