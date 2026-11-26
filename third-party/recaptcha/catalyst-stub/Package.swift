// swift-tools-version:5.9
// Mac Catalyst stand-in for the Google RecaptchaEnterprise SDK. See README.md.
// Never add this package to an iOS or visionOS build.
import PackageDescription

let package = Package(
    name: "RecaptchaEnterpriseCatalystStub",
    platforms: [.macCatalyst(.v15)],
    products: [
        .library(name: "RecaptchaEnterprise", targets: ["RecaptchaEnterprise"]),
    ],
    targets: [
        .target(name: "RecaptchaEnterprise", path: "Sources/RecaptchaEnterprise"),
    ]
)
