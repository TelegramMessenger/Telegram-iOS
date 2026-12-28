from pathlib import Path
import json
import os
import subprocess
import sys

from measure import base, finish, launch
from verify_current import digest, require


def check(root, destination):
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "location-checks"
    subprocess.run(["rustc", "--edition=2021", "--test", base / "location_checks.rs",
                    "-L", "dependency=" + str(deps), "--extern", "serde_json=" + str(library),
                    "-o", binary], env=dict(os.environ, CARGO_MANIFEST_DIR=str(base.parent)), check=True)
    bundle = root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest/Contents/MacOS/TelegramCoreRustPackageTests"
    cases = [
        ("web::missing_suggestion_peer_preserves_the_first_reply_for_a_valid_peer", "TelegramEngine/Messages/BotWebView.swift", [1279]),
        ("calls::resetting_links_keeps_the_context_alive_through_a_second_server_update", "TelegramEngine/Calls/GroupCalls.swift", [2690,2692,2693,2694]),
        ("feed::a_failed_write_preserves_a_later_multi_selection_and_order", "TelegramEngine/Feed/FeedInterests.swift", [71]),
    ]
    record = {}
    for test, location, lines in cases:
        phase = "focused-" + test.split("::")[0]
        path = root / phase
        code = finish(launch(root, phase, [str(binary), "--exact", test]))
        result = {"exit": code, "source": location, "log_sha256": digest(path / "cargo.log")}
        record[test] = result
        if code:
            continue
        trace, = (path / "observations/location_checks").iterdir()
        result["trace"] = json.loads(trace.read_text())
        profile, = (path / "profiles").glob("*.profraw")
        data = path / "profile.profdata"
        subprocess.run(["xcrun", "llvm-profdata", "merge", "--failure-mode=any", "-sparse", profile, "-o", data], check=True)
        lcov = subprocess.check_output(["xcrun", "llvm-cov", "export", "-format=lcov", "-instr-profile=" + str(data),
                                        bundle, base.parents[1] / "TelegramCore/Sources" / location], text=True)
        counts = {}
        for row in lcov.splitlines():
            if row.startswith("DA:"):
                line, count, *_ = row[3:].split(",")
                if int(line) in lines:
                    counts[int(line)] = int(count)
        require(set(counts) == set(lines), location)
        result["counters"] = counts
    destination.write_text(json.dumps(record, indent=2) + "\n")
    return int(any(r["exit"] for r in record.values()))


if __name__ == "__main__":
    sys.exit(check(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2])))
