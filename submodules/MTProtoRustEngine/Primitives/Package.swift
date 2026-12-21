// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "NetworkPrimitives",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "NetworkPrimitives",
            targets: ["NetworkPrimitives"]),
    ],
    dependencies: [
        .package(name: "EncryptionProvider", path: "../../EncryptionProvider")
    ],
    targets: [
        .target(
            name: "NetworkPrimitives",
            dependencies: [.product(name: "EncryptionProvider", package: "EncryptionProvider", condition: nil)],
            path: ".",
            exclude: ["BUILD", "Tests"],
            publicHeadersPath: "PublicHeaders",
            cSettings: [
                .headerSearchPath("PublicHeaders"),
            ]),
        .testTarget(
            name: "NetworkPrimitivesTests",
            dependencies: ["NetworkPrimitives"],
            path: "Tests",
            cSettings: [
                .headerSearchPath("../Sources"),
            ]),
    ]
)
