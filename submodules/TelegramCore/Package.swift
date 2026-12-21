// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "TelegramCore",
    platforms: [.macOS(.v10_13)],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "TelegramCore",
            targets: ["TelegramCore"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
        .package(name: "FlatBuffers", path: "./FlatBuffers"),
        .package(name: "FlatSerialization", path: "./FlatSerialization"),
        .package(name: "Postbox", path: "../Postbox"),
        .package(name: "SSignalKit", path: "../SSignalKit"),
        .package(name: "NetworkPrimitives", path: "../MTProtoRustEngine/Primitives"),
        .package(name: "WebProxyTransport", path: "../WebProxyTransport"),
        .package(name: "TelegramApi", path: "../TelegramApi"),
        .package(name: "CryptoUtils", path: "../CryptoUtils"),
        .package(name: "NetworkLogging", path: "../NetworkLogging"),
        .package(name: "Reachability", path: "../Reachability"),
        .package(name: "DarwinDirStat", path: "../Utils/DarwinDirStat"),
        .package(name: "EncryptionProvider", path: "../EncryptionProvider"),
        .package(name: "Emoji", path: "../Emoji"),
        .package(name: "MediaPreuploadRegistry", path: "../MediaPreuploadRegistry"),
        .package(name: "SimBindRules", path: "../SimBindRules"),
        // The Lean sync core: run SyncCore/generate-swiftpm.sh first (its sources are generated).
        .package(name: "LeanSyncCore", path: "./SyncCore"),
    ],
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(
            name: "TelegramCore",
            dependencies: [.product(name: "Postbox", package: "Postbox", condition: nil),
                            .product(name: "SwiftSignalKit", package: "SSignalKit", condition: nil),
                            .product(name: "NetworkPrimitives", package: "NetworkPrimitives", condition: nil),
                           .product(name: "WebProxyTransport", package: "WebProxyTransport", condition: nil),
                           .product(name: "TelegramApi", package: "TelegramApi", condition: nil),
                           .product(name: "CryptoUtils", package: "CryptoUtils", condition: nil),
                           .product(name: "NetworkLogging", package: "NetworkLogging", condition: nil),
                           .product(name: "DarwinDirStat", package: "DarwinDirStat", condition: nil),
                           .product(name: "Reachability", package: "Reachability", condition: nil),
                           .product(name: "Emoji", package: "Emoji", condition: nil),
                           .product(name: "FlatBuffers", package: "FlatBuffers", condition: nil),
                           .product(name: "FlatSerialization", package: "FlatSerialization", condition: nil),
                           .product(name: "EncryptionProvider", package: "EncryptionProvider", condition: nil),
                           .product(name: "MediaPreuploadRegistry", package: "MediaPreuploadRegistry", condition: nil),
                           .product(name: "SimBindRules", package: "SimBindRules", condition: nil),
                           .product(name: "LeanSyncCoreC", package: "LeanSyncCore", condition: nil)],
            path: "Sources",
            swiftSettings: [
                .unsafeFlags(["-warnings-as-errors"]),
                .define("TELEGRAM_NEWS_FEED_API"),
                .define("TELEGRAM_BOT_PROFILE_WIDGET_API"),
                .define("TELEGRAM_AGENT_API"),
                .define("TELEGRAM_PAGE_BLOCK_GROUP_API"),
            ]),
        .testTarget(
            name: "TelegramCoreTests",
            dependencies: ["TelegramCore"],
            path: "Tests",
            swiftSettings: [
                .define("TELEGRAM_NEWS_FEED_API"),
                .define("TELEGRAM_BOT_PROFILE_WIDGET_API"),
                .define("TELEGRAM_AGENT_API"),
                .define("TELEGRAM_PAGE_BLOCK_GROUP_API"),
            ]
        ),
    ]
)
