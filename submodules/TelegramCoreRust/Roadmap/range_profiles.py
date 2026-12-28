import json
import os
from pathlib import Path
import subprocess
import sys

from measure import base, commands, offline
from reconcile import cargo_rows
from verify_current import digest, range_traps, require


def measure(root, output):
    bundle = (root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest").resolve(strict=True)
    binary = bundle / "Contents/MacOS/TelegramCoreRustPackageTests"
    work = root / "range-continuous"
    work.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
    env.update(CARGO_TARGET_DIR=str(root / "cargo"), CARGO_NET_OFFLINE="true", TELEGRAM_CORE_LINKED_BUNDLE=str(bundle))
    summary = {}
    for test in sorted(range_traps):
        path = work / test.split("::")[1]
        path.mkdir()
        log = path / "cargo.log"
        env["LLVM_PROFILE_FILE"] = str(path / "ref-%c%p.profraw")
        cmd = commands("linked")[:7] + ["--test", "linked", "--", "--show-output", "--exact", test]
        with log.open("w") as stream:
            subprocess.run(["sandbox-exec", "-p", offline, *cmd], env=env, cwd=base.parent,
                           stdout=stream, stderr=subprocess.STDOUT, check=True)
        require(cargo_rows(log, False) == {("linked", test): "ok"}, test)
        require(log.read_text().count("Fatal error: Range requires lowerBound <= upperBound") == 1, test)
        profile, = path.glob("*.profraw")
        require(profile.stat().st_size, test)
        data = path / "single.profdata"
        subprocess.run(["xcrun", "llvm-profdata", "merge", "--failure-mode=any", "-sparse", profile, "-o", data], check=True)
        source = base.parents[1] / "TelegramCore/Sources/State/PendingMessageManager.swift"
        lcov = subprocess.check_output(["xcrun", "llvm-cov", "export", "-format=lcov", "-instr-profile=" + str(data),
                                        binary, source], text=True)
        hits = {str(i): 0 for i in (1561, 1562)}
        for line in lcov.splitlines():
            if line.startswith("DA:"):
                number, value, *_ = line[3:].split(",")
                if number in hits:
                    hits[number] = int(value)
        summary[test] = {"log_sha256": digest(log), "raw_bytes": profile.stat().st_size, "raw_sha256": digest(profile),
                         "location": "State/PendingMessageManager.swift", "counters": hits, "exit": 0,
                         "diagnostic": "Fatal error: Range requires lowerBound <= upperBound"}
    output.write_text(json.dumps(summary, indent=2) + "\n")
    require(all(0 < count < 1 << 63 for row in summary.values() for count in row["counters"].values()), summary)


if __name__ == "__main__":
    measure(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]))
