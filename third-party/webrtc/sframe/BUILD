load("@rules_cc//cc:cc_library.bzl", "cc_library")

# Cisco's SFrame library (github.com/cisco/sframe at 6a37f061f4eda0c6594c91ecf99b5ff498c8c124, the revision WebRTC
# M159's DEPS pins), which WebRTC's modules/sframe use; configured as Chromium's third_party/sframe/BUILD.gn does
# (BoringSSL crypto, namespace.h naming the namespace `sframe`). Only the library sources are vendored.
cc_library(
    name = "sframe",
    srcs = [
        "third_party/sframe/src/src/crypto.cpp",
        "third_party/sframe/src/src/crypto.h",
        "third_party/sframe/src/src/crypto_boringssl.cpp",
        "third_party/sframe/src/src/header.cpp",
        "third_party/sframe/src/src/header.h",
        "third_party/sframe/src/src/result.cpp",
        "third_party/sframe/src/src/sframe.cpp",
    ],
    hdrs = [
        "third_party/sframe/namespace.h",
        "third_party/sframe/src/include/sframe/map.h",
        "third_party/sframe/src/include/sframe/result.h",
        "third_party/sframe/src/include/sframe/sframe.h",
        "third_party/sframe/src/include/sframe/span.h",
        "third_party/sframe/src/include/sframe/vector.h",
    ],
    # WebRTC includes "third_party/sframe/src/include/sframe/sframe.h"; the library includes <sframe/...> and
    # <namespace.h>.
    includes = [
        ".",
        "third_party/sframe",
        "third_party/sframe/src/include",
    ],
    copts = [
        "-DBORINGSSL",
        "-std=c++20",
        "-w",
    ],
    deps = [
        "//third-party/boringssl:crypto",
    ],
    visibility = ["//visibility:public"],
)
