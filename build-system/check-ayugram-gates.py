"""Run the same privacy-gate XCTest cases on macOS without building Telegram.

Compiles the actual legacy SwiftSignalKit sources used by the Bazel app target,
and the production AyuGram settings/gate sources. Only the XCTest file's module
import is removed in the temporary copy so it can be linked into this host tool.
"""
from pathlib import Path
import subprocess
import tempfile

with tempfile.TemporaryDirectory(prefix="ayugram-gates-") as directory:
    work = Path(directory)
    library = work / "libSwiftSignalKit.dylib"
    signal_sources = sorted(Path("submodules/SSignalKit/SwiftSignalKit/Source").glob("*.swift"))
    subprocess.run([
        "xcrun", "swiftc", "-emit-module", "-emit-library", "-module-name", "SwiftSignalKit",
        *map(str, signal_sources), "-o", str(library),
    ], check=True)
    test_source = Path("submodules/TelegramCore/Tests/AyuGramPrivacyGateTests.swift").read_text()
    (work / "GateTests.swift").write_text(test_source.replace("@testable import TelegramCore", ""))
    tests = [
        "testBlockedRequestIsNotStartedAndResumesAfterDisabling",
        "testEnablingGhostDisposesAnActiveRequestAndUnrelatedTogglesDoNotRestartIt",
        "testEnablingPrivacyInsideSynchronousNextStillCancelsTheRequest",
    ]
    entries = ",\n".join(f'("{name}", AyuGramPrivacyGateTests.{name})' for name in tests)
    (work / "main.swift").write_text(f"import XCTest\nXCTMain([testCase([{entries}])])\n")
    binary = work / "ayuGramGateTests"
    subprocess.run([
        "xcrun", "swiftc", "-warnings-as-errors", "-I", directory, "-L", directory,
        "-lSwiftSignalKit", "-Xlinker", "-rpath", "-Xlinker", directory,
        "submodules/TelegramCore/Sources/TelegramEngine/Messages/AyuGramFeatures.swift",
        "submodules/TelegramCore/Sources/TelegramEngine/Messages/AyuGramSettingsChanges.swift",
        str(work / "GateTests.swift"), str(work / "main.swift"), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True)
