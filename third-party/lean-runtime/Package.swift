// swift-tools-version:5.5
// The Lean runtime for SwiftPM consumers of TelegramCore (Telegram-Mac): the same sources and settings as BUILD
// (VENDOR.md). LeanSyncCore (submodules/TelegramCore/SyncCore/Package.swift) depends on it.

import PackageDescription

let package = Package(
    name: "LeanRuntime",
    platforms: [.macOS(.v10_13), .iOS(.v15)],
    products: [
        .library(name: "LeanRuntime", targets: ["LeanRuntime"]),
    ],
    targets: [
        .target(
            name: "LeanUV",
            path: "libuv",
            sources: ["src"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("src"),
                .define("_DARWIN_UNLIMITED_SELECT", to: "1"),
                .define("_DARWIN_USE_64_BIT_INODE", to: "1"),
                .define("_FILE_OFFSET_BITS", to: "64"),
                .define("_LARGEFILE_SOURCE"),
                .unsafeFlags(["-O3", "-DNDEBUG", "-std=gnu90", "-fvisibility=hidden", "-fno-strict-aliasing", "-w"]),
            ]
        ),
        .target(
            name: "LeanMimalloc",
            path: "mimalloc",
            sources: ["lean_static.cpp"],
            publicHeadersPath: "include",
            cxxSettings: [
                .define("MI_SHARED_LIB"),
                .define("MI_SHARED_LIB_EXPORT"),
                .define("MI_WIN_NOREDIRECT"),
                .define("MI_SECURE", to: "0"),
                .unsafeFlags(["-O3", "-DNDEBUG", "-w"]),
            ]
        ),
        .target(
            name: "LeanRuntime",
            dependencies: ["LeanUV", "LeanMimalloc"],
            path: "lean",
            exclude: ["runtime/CMakeLists.txt"],
            sources: ["runtime"],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("."),
                .headerSearchPath("../mimalloc/src"),
                .headerSearchPath("../mimalloc/include"),
                .define("LEAN_EXPORTING"),
                .define("LEAN_MULTI_THREAD"),
                .define("__CLANG__"),
                .define("MI_SHARED_LIB"),
                .define("MI_SHARED_LIB_EXPORT"),
                .define("MI_WIN_NOREDIRECT"),
                .define("MI_SECURE", to: "0"),
                .unsafeFlags(["-O3", "-DNDEBUG", "-fvisibility=hidden", "-fvisibility-inlines-hidden", "-ffp-contract=off", "-w"]),
            ],
            linkerSettings: [.linkedLibrary("c++")]
        ),
    ],
    cxxLanguageStandard: .cxx20
)
