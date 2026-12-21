// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "SimBindRules",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "SimBindRules", targets: ["SimBindRules"])
    ],
    dependencies: [
    ],
    targets: [
        .target(
            name: "SimBindRules",
            dependencies: [
            ],
            path: "Sources"
        )
    ]
)
