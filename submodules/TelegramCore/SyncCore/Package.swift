// swift-tools-version:5.5
// The Lean sync core for SwiftPM consumers of TelegramCore (Telegram-Mac). Its sources are generated: run
// generate-swiftpm.sh first (SwiftPMGenerated/ is gitignored; Bazel generates its own copy on every build).

import PackageDescription

let package = Package(
    name: "LeanSyncCore",
    platforms: [.macOS(.v10_13), .iOS(.v15)],
    products: [
        .library(name: "LeanSyncCoreC", targets: ["LeanSyncCoreC"]),
    ],
    dependencies: [
        .package(name: "LeanRuntime", path: "../../../third-party/lean-runtime"),
    ],
    targets: [
        .target(
            name: "LeanSyncCoreC",
            dependencies: [.product(name: "LeanRuntime", package: "LeanRuntime")],
            path: "SwiftPMGenerated",
            sources: ["src"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .unsafeFlags(["-O3", "-DNDEBUG", "-fstack-clash-protection", "-ffp-contract=off", "-w"]),
            ]
        ),
    ]
)
