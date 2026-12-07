"""Run the production privacy-gate XCTest cases on macOS without building Telegram.

The temporary SwiftPM package compiles the actual legacy SwiftSignalKit sources
used by the Bazel app target, plus the actual AyuGram settings and gate sources.
XCTest discovery runs the unchanged test file against that isolated core subset.
"""
from pathlib import Path
import shutil
import subprocess
import tempfile

with tempfile.TemporaryDirectory(prefix="ayugram-gates-") as directory:
    work = Path(directory)
    shutil.copytree("submodules/SSignalKit/SwiftSignalKit/Source", work / "SignalKit")
    (work / "Core").mkdir()
    for name in ["AyuGramFeatures.swift", "AyuGramSettingsChanges.swift"]:
        shutil.copyfile(Path("submodules/TelegramCore/Sources/TelegramEngine/Messages") / name, work / "Core" / name)
    (work / "Tests").mkdir()
    shutil.copyfile("submodules/TelegramCore/Tests/AyuGramPrivacyGateTests.swift", work / "Tests/GateTests.swift")
    (work / "Package.swift").write_text('''// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "AyuGramGateChecks",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SwiftSignalKit", path: "SignalKit"),
        .target(name: "TelegramCore", dependencies: ["SwiftSignalKit"], path: "Core"),
        .testTarget(name: "AyuGramGateTests", dependencies: ["TelegramCore", "SwiftSignalKit"], path: "Tests")
    ]
)
''')
    subprocess.run(["xcrun", "swift", "test", "--package-path", directory], check=True)
