import csv
import json
from pathlib import Path
import re
import shutil
import sys

from verify_current import base, digest, require

name = "TelegramCoreRustPackageTests"
sparse = "z4_sparse::lean_core_keeps_placeholders_when_fill_closes_nothing"


def write(path, data):
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")


def simulator(parent, destination):
    log = (parent / "simulator.log").read_text()
    listed = re.findall(r"^(\S+): test$", log, re.M)
    runs = re.findall(r"^running (\d+) tests\n(.*?)^test result: ok\. (\d+) passed; 0 failed; 0 ignored;", log, re.M | re.S)
    require(len(listed) == 3 and [int(r[0]) for r in runs] == [13, 29], "simulator groups")
    require("Simulator legacy events: 92/92" in log, "simulator historical coordinates")
    seen = set(listed)
    with destination.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["phase", "test", "status"])
        for test in listed:
            writer.writerow(["discovery", test, "platform-ignored"])
        for number, (count, output, passed) in enumerate(runs, 1):
            tests = re.findall(r"^test (\S+) \.\.\. ok$", output, re.M)
            require(count == passed and len(tests) == int(count), number)
            for test in tests:
                require(test not in seen, test)
                seen.add(test)
                writer.writerow([number, test, "ok"])


def sparse_record(root):
    log = root / "ordinary/cargo.log"
    block = log.read_text().partition("---- " + sparse + " stdout ----")[2].partition("failures:")[0]
    message, = [line.split("LinkedZ4Sparse.swift:")[1] for line in block.splitlines() if "LinkedZ4Sparse.swift:" in line]
    require("Exceeded timeout of 20 seconds" in message, message)
    record = {"ordinary": {"status": "FAILED", "test": sparse, "log_sha256": digest(log),
                           "failure": "LinkedZ4Sparse.swift:" + message}}
    for phase in ("sparse-diagnostic", "sparse-checks-run", "sparse-concurrent"):
        path = root / phase
        trace, = (path / "observations").glob("*/*")
        result = json.loads((path / "result.json").read_text())
        require(result["exit"] == 0 and "1 passed; 0 failed; 0 ignored;" in (path / "cargo.log").read_text(), phase)
        record[phase] = {"result": "ok", "test": trace.name, "log_sha256": digest(path / "cargo.log"),
                         "trace": json.loads(trace.read_text())}
    return record


def summary(path):
    data = json.loads(path.read_text())
    counters = data["untrusted_counters"]
    for row in counters:
        row["source"] = row["source"].split("/submodules/")[-1]
    return {"summary": data["summary"], "omitted": data["omitted"], "untrusted_counters": counters,
            "generated_files": len(data["generated"]), "sha256": digest(path)}


def collect(root, destination):
    from finding_register import register
    from packet_report import report
    register(root, root / "evidence.csv", destination / "documents.csv")
    report(root, destination / "packets.csv")
    for ledger in ("evidence.csv", "evidence.fixtures.csv", "sweep.csv", "extra.csv", "focused.json", "state-final.json", "range-profiles.json", "rpc.csv", "request-counts.csv"):
        shutil.copyfile(root / ledger, destination / ledger)
    shutil.copyfile(root / "sensitivity/faults.csv", destination / "fixture-faults.csv")
    shutil.copyfile(root / "controls.log", destination / "controls.txt")
    for mode in ("debug", "release"):
        log = (root / (mode + "-replay") / "cargo.log").read_text()
        rows = re.findall(r"^(\S+) (\d+) passed twice\s+(\d+)/(\d+) extracted lines$", log, re.M)
        require(len(rows) == 73, mode)
        with (destination / (mode + "-summary.csv")).open("w", newline="") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(["suite", "cases", "lines_hit", "instrumented_extract_lines"])
            writer.writerows(rows)


def archive(root, parent, destination):
    from location_report import compare
    collect(root, destination)
    compare(root, parent, destination / "locations.csv")
    simulator(parent, destination / "simulator.csv")
    write(destination / "sparse.json", sparse_record(root))
    payment = root / "payment-checks"
    require(json.loads((payment / "result.json").read_text())["exit"] == 0, payment)
    payment_log = payment / "cargo.log"
    require("2 passed; 0 failed; 0 ignored;" in payment_log.read_text(), payment)
    traces = {p.name: json.loads(p.read_text()) for p in (payment / "observations/account_checks").iterdir()}
    require(len(traces) == 2, payment)
    write(destination / "payment.json", {"log_sha256": digest(payment_log), "traces": traces})
    binaries = {"linked": root / f"swiftpm/arm64-apple-macosx/debug/{name}.xctest/Contents/MacOS/{name}",
                "simulator": parent / f"ios/{name}.xctest/{name}"}
    details = {"binary_sha256": {mode: digest(path) for mode, path in binaries.items()},
               "schema_sha256": digest(base.parents[1] / "TelegramApi/swift_scheme.tl"),
               "simulator": summary(parent / "ios.json"), "phases": {}}
    for phase in ["ordinary", "idle", "traps", "range-traps", "debug", "release", "debug-replay", "release-replay",
                  "stress-1", "stress-2", "stress-3"]:
        path = root / phase
        result = json.loads((path / "result.json").read_text())
        profiles = sorted((path / "profiles").glob("*.profraw"))
        result.update(profiles=len(profiles), empty=[p.name for p in profiles if not p.stat().st_size],
                      log_sha256=digest(path / "cargo.log"))
        details["phases"][phase] = result
    for mode in ("ordinary", "combined"):
        details[mode] = summary(root / (mode + ".json"))
    details["diagnostic_only"] = any(v["exit"] or v["empty"] for v in details["phases"].values())
    write(destination / "measurement.json", details)
    shutil.copyfile(root / "combined.csv", destination / "linked-lines.csv")
    files = {p.name: digest(p) for p in destination.iterdir() if p.name != "receipt.json" and p.is_file()}
    from verify_record import tool_hashes
    write(destination / "receipt.json", {"files": files, "tools": tool_hashes()})


if __name__ == "__main__":
    archive(*(Path(arg).resolve(strict=True) for arg in sys.argv[1:]))
