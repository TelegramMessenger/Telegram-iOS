// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PostboxRust",
    platforms: [.macOS(.v12)],
    dependencies: [.package(path: "../Postbox")],
    targets: [
        .testTarget(
            name: "PostboxRustTests",
            dependencies: [.product(name: "Postbox", package: "Postbox")],
            path: "SwiftTests"
        )
    ]
)
