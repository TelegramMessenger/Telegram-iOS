// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "MTProtoRustEngine",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "MTProtoRustEngine",
            targets: ["MTProtoRustEngine", "MTProtoRustEngineMapping"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../../../../packages/SharedCore"),
    ],
    targets: [
        .binaryTarget(
            name: "MTProtoEngineFFI",
            path: "MTProtoEngineFFI.xcframework"),
        .target(
            name: "MTProtoRustEngineMapping",
            dependencies: [],
            path: "Sources/MTProtoRustEngineMapping"),
        .target(
            name: "MTProtoRustEngine",
            dependencies: [
                "MTProtoEngineFFI",
                "MTProtoRustEngineMapping",
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Sources/MTProtoRustEngine"),
        .testTarget(
            name: "MTProtoRustEngineMappingTests",
            dependencies: ["MTProtoRustEngineMapping"],
            path: "Tests/MTProtoRustEngineMappingTests"),
        .testTarget(
            name: "MTProtoRustEngineTests",
            dependencies: [
                "MTProtoRustEngine",
                "MTProtoEngineFFI",
                "MTProtoRustEngineMapping",
                .product(name: "SharedCore", package: "SharedCore"),
            ],
            path: "Tests/MTProtoRustEngineTests"),
    ]
)
