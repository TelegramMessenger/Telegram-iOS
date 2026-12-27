// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "TelegramCoreRust",
    platforms: [.macOS(.v10_13), .iOS(.v15)],
    dependencies: [
        .package(path: "../TelegramCore"),
        .package(path: "../Postbox")
    ],
    targets: [
        .testTarget(
            name: "TelegramCoreRustTests",
            dependencies: ["TelegramCore", "Postbox"],
            path: "SwiftTests/TelegramCoreRustTests",
            resources: [.copy("Fixtures")]
        )
    ]
)
