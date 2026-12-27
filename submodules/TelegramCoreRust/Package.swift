// swift-tools-version:5.7
import PackageDescription
import Foundation

let package = Package(
    name: "TelegramCoreRust",
    platforms: [.macOS(.v10_13), .iOS(.v15)],
    dependencies: [
        .package(path: "../TelegramCore"),
        .package(path: "../Postbox"),
        .package(path: "../EncryptionProvider"),
        .package(name: "SSignalKit", path: "../SSignalKit"),
        .package(name: "NetworkPrimitives", path: "../MTProtoRustEngine/Primitives")
    ],
    targets: [
        .testTarget(
            name: "TelegramCoreRustTests",
            dependencies: [
                "TelegramCore", "Postbox", "EncryptionProvider",
                .product(name: "SwiftSignalKit", package: "SSignalKit"),
                .product(name: "NetworkPrimitives", package: "NetworkPrimitives")
            ],
            path: "SwiftTests/TelegramCoreRustTests",
            resources: [.copy("Fixtures")],
            swiftSettings: ProcessInfo.processInfo.environment["TELEGRAM_CORE_BRIDGE"] == "1" ? [.define("RUST_REFERENCE")] : []
        )
    ]
)
