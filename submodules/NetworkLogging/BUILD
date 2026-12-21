
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "NetworkLogging",
    enable_modules = True,
    module_name = "NetworkLogging",
    srcs = glob([
        "Sources/*.m",
    ]),
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    includes = [
        "PublicHeaders",
    ],
    deps = [
        "//submodules/MTProtoRustEngine/Primitives:NetworkPrimitives",
    ],
    sdk_frameworks = [
      "Foundation",
    ],
    visibility = [
        "//visibility:public",
    ],
)
