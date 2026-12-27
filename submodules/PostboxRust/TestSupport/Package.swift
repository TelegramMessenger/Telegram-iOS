// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "PostboxProbe", platforms: [.macOS(.v12)], dependencies: [
    .package(path: "../../Postbox"),
    .package(path: "../../SSignalKit")
], targets: [.executableTarget(name: "PostboxProbe", dependencies: [
    .product(name: "Postbox", package: "Postbox"),
    .product(name: "SwiftSignalKit", package: "SSignalKit")
], path: "adapter")])
