// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "WalletContext",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(
            name: "WalletContext",
            targets: ["WalletContext"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../../../../packages/SharedCore"),
        .package(name: "WalletBackupCrypto", path: "../WalletBackupCrypto"),
        .package(name: "WalletEngine", path: "../../../../packages/WalletEngine"),
    ],
    targets: [
        .target(
            name: "WalletContext",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "WalletBackupCrypto", package: "WalletBackupCrypto", condition: nil),
                .product(name: "WalletEngineFFI", package: "WalletEngine", condition: nil),
            ],
            path: "Sources"),
    ]
)
