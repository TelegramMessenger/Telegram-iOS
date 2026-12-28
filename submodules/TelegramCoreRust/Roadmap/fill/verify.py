from collections import Counter
import csv
import json
from pathlib import Path
import shutil
import sys

from freeze import base, digest, fingerprint, here, require, sparse, verify
from check_profiles import check_ranges, profiles
from controls import run, faults
from archive_current import summary
from measure import idle
from verify_current import discovery, verify_phase


def timing(events):
    times = {}
    for stamp, event in events:
        if event == "request":
            event += " 2" if "request 1" in times else " 1"
        if event.startswith("pause "):
            _, token, interval = event.split()
            require(float(interval) == 20, event)
            event = "pause"
        elif event.startswith("expired "):
            require(event == "expired " + token, event)
            event = "expired"
        require(event not in times, event)
        times[event] = stamp
    ordered = ["start failed", "request 1", "callback failed", "finished failed 1 1", "start again",
               "pause", "request 2", "callback again", "finished again 1 2"]
    require(all(times[a] <= times[b] for a, b in zip(ordered, ordered[1:])), events)
    require(times["pause"] < times["expired"] <= times["wait again"] <= times["finished again 1 2"], events)
    deadline = 20_000_000_000
    require(times["callback failed"] - times["start failed"] <= deadline, events)
    require(times["request 2"] - times["request 1"] >= deadline, events)
    require(times["callback again"] - times["request 2"] <= deadline, events)
    require(times["callback again"] - times["start again"] <= 2 * deadline, events)
    for name in ("failed", "again"):
        require(times[f"finished {name} 1 " + ("1" if name == "failed" else "2")] - times["wait " + name] <= deadline, events)


def focus(rows):
    require(set(rows) == {f"{mode}-{i}" for mode in ("poll", "signal", "round1", "round2", "round3") for i in range(5)}, "missing schedule")
    for key, row in rows.items():
        if key.startswith("round"):
            require(row["exit_rust"] == row["exit"] == 0 and row["response"], key)
            timing(row["events"])
        else:
            names = [name for _, name in row["events"]]
            require("finished failed 1 1" in names and any(name.startswith("finished again ") for name in names), key)
            require((row["exit_rust"] == 0) == (row["exit"] == 0), key)


def collect(root, dest):
    frozen = verify()
    keys = discovery(root, "linked")
    require(fingerprint(keys) == frozen["linked"], "discovery changed")
    dest.mkdir()
    timers = {"linked/" + idle}
    traps = {k for k in keys if "_traps::" in k}
    phases = {"ordinary": set(keys) - timers - traps, "traps": traps, "idle": timers}
    with (base / "outcomes.tsv").open() as stream:
        outcomes = {row["test"]: row for row in csv.DictReader(stream, delimiter="\t")}
    outcomes[sparse] = dict(batches="1", outcome="CHANNEL_PRIVATE preserves both anchors and completes once. The immediate same-entry retry waits for the real 20000 ms timer and the second exact search closes both anchors once.")
    failures = []
    measurement = {}
    with (dest / "evidence.csv").open("x", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["phase", "target", "test", "status", "rust", "line", "assertion_candidates", "batches", "requests", "suites", "trace_sha256", "outcome"])
        for phase, ids in phases.items():
            failures += verify_phase(root, phase, ids, outcomes, writer)
    for phase in (*phases, "range-traps"):
        entries = profiles(root, phase)
        record = json.loads((root / phase / "result.json").read_text())
        record.update(index_sha256=fingerprint(entries), profiles=len(entries), min_bytes=min(size for _, size, _ in entries),
                      log_sha256=digest(root / phase / "cargo.log"),
                      ranges=[r for _, _, r in entries if r["suite"] == "linked-laste_crash"])
        if phase == "ordinary":
            record["errors"] = [[name, row] for name, _, row in entries
                                if not row.get("fatal") and (row["exit"] or not row["response"])]
            failures.extend((phase, name, row["suite"], row["exit"]) for name, row in record["errors"])
            log = (root / phase / "cargo.log").read_text()
            record["details"] = [s.strip().split("/TelegramCoreRust/")[-1] for s in log.splitlines()
                                 if "error: -[" in s or "panicked at" in s or s.strip().startswith("---- ")]
            with (dest / "evidence.csv").open() as stream:
                for row in csv.DictReader(stream):
                    if row["phase"] == phase and row["status"] != "ok" and row["trace_sha256"]:
                        name = row["test"].replace("::", ".")
                        path = root / phase / "observations" / row["target"] / name
                        if row["test"].startswith("secret_out_lifecycle::"):
                            _, _, outputs = json.loads(path.read_text())
                            packet = bytes.fromhex(outputs[0]["requests"][1]["payload"])
                            record.setdefault("redacted", {})[row["test"]] = dict(
                                original_trace_sha256=digest(path), actual_wire_bytes=int.from_bytes(packet[29:32], "little"),
                                expected_wire_bytes=256)
                        else:
                            record.setdefault("partial", {})[row["test"]] = path.read_text()
        measurement[phase] = record
        if phase == "ordinary":
            events, = [r["events"] for _, _, r in entries if any("start again" in e for e in r.get("events", []))]
            record["events"] = [[int(t), name] for t, name in (line.split(" ", 1) for line in events)]
    measurement["failures"] = json.loads(json.dumps(failures).replace(str(root) + "/", ""))
    measurement["binary"] = digest(root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest/Contents/MacOS/TelegramCoreRustPackageTests")
    for mode in ("ordinary", "combined"):
        measurement[mode + "_lines"] = summary(root / (mode + ".json"))
    (dest / "measurement.json").write_text(json.dumps(measurement, indent=2) + "\n")
    shutil.copyfile(root / "focused.json", dest / "focused.json")
    shutil.copyfile(root / "combined.csv", dest / "linked-lines.csv")
    shutil.copyfile(root / "ordinary/observations/linked" / sparse.replace("::", "."), dest / "sparse.jsonl")
    executable, = [p for p in (root / "cargo/debug/deps").glob("linked-*") if p.is_file() and not p.suffix]
    controls = run(executable, dest / "sparse.jsonl")
    (dest / "controls.json").write_text(json.dumps(controls, indent=2) + "\n")
    diagnostics = {}
    for folder in sorted([*root.glob("poll-*"), *root.glob("signal-*")]):
        log = folder / "cargo.log"
        status = json.loads((folder / "result.json").read_text())["exit"]
        timeouts = log.read_text().count("Exceeded timeout of 20 seconds")
        require((status, timeouts) in ((0, 0), (101, 1)), folder)
        diagnostics[folder.name] = dict(exit=status, timeouts=timeouts, sha256=digest(log))
    (dest / "diagnostics.json").write_text(json.dumps(diagnostics, indent=2) + "\n")
    signed = {p.name: digest(p) for p in dest.iterdir()}
    (dest / "receipt.json").write_text(json.dumps(signed, indent=2, sort_keys=True) + "\n")


def check(dest):
    frozen = verify()
    signed = json.loads((dest / "receipt.json").read_text())
    require(set(signed) == {"measurement.json", "focused.json", "linked-lines.csv", "sparse.jsonl", "evidence.csv", "controls.json", "diagnostics.json"}, "receipt scope")
    for name, expected in signed.items():
        require(digest(dest / name) == expected, name)
    focused = json.loads((dest / "focused.json").read_text())
    focus(focused)
    diagnostics = json.loads((dest / "diagnostics.json").read_text())
    require(set(diagnostics) == {k for k in focused if not k.startswith("round")}, "missing diagnostic")
    for key, row in diagnostics.items():
        require(row["exit"] == focused[key]["exit_rust"] and
                (row["exit"], row["timeouts"]) in ((0, 0), (101, 1)), key)
    controls = json.loads((dest / "controls.json").read_text())
    require(set(controls) == set(faults), "missing negative control")
    for name, (exit_code, checksum) in controls.items():
        require(exit_code == (0 if name == "unchanged" else 101) and len(checksum) == 64, name)
    report = json.loads((dest / "measurement.json").read_text())
    issues = list(report["failures"]) + report["ordinary"]["errors"]
    timing(report["ordinary"]["events"])
    partial = dict(report["ordinary"].get("partial", {}))
    redacted = dict(report["ordinary"].get("redacted", {}))
    for key in ("ordinary", "range-traps"):
        check_ranges(report[key]["ranges"])
    seen = set()
    counts = Counter()
    with (dest / "evidence.csv").open() as stream:
        for row in csv.DictReader(stream):
            key = row["target"] + "/" + row["test"]
            phase = "idle" if row["test"] == idle else "traps" if "_traps::" in key else "ordinary"
            require(key not in seen and phase == row["phase"], key)
            if row["status"] != "ok" or not row["assertion_candidates"] or len(row["trace_sha256"]) != 64:
                issues.append([key, row["status"], "failed or missing evidence"])
            if row["status"] != "ok" and row["trace_sha256"]:
                import hashlib
                if row["test"] in redacted:
                    entry = redacted.pop(row["test"])
                    require(entry["original_trace_sha256"] == row["trace_sha256"] and
                            (entry["actual_wire_bytes"], entry["expected_wire_bytes"]) == (255, 256), key)
                else:
                    require(hashlib.sha256(partial.pop(row["test"]).encode()).hexdigest() == row["trace_sha256"], key)
            seen.add(key)
            if row["test"] == sparse:
                require(row["trace_sha256"] == digest(dest / "sparse.jsonl"), "fixture capture")
            if row["suites"] == "supplemental range fatal diagnostic":
                from verify_current import range_traps
                require(row["test"] in range_traps, key)
                counts[phase] += 1
            else:
                if int(row["batches"]) <= 0:
                    issues.append([key, "missing observation batch"])
                counts[phase] += int(row["requests"] if phase == "traps" else row["batches"])
    require(not redacted and not partial and fingerprint(sorted(seen)) == frozen["linked"], "incomplete linked evidence")
    counts["ordinary"] += len(report["ordinary"]["errors"])
    counts["range-traps"] = 4
    for phase, expected in counts.items():
        data = report[phase]
        require(data["profiles"] == expected and data["min_bytes"] > 0, (phase, data["profiles"], expected))
        if data["exit"]:
            issues.append([phase, "nonzero exit", data["exit"]])
    print("Reconciled", len(seen), "linked IDs and raw profile counts", dict(counts))
    print("Focused concurrent schedules verified. Diagnostic failures retained separately.")
    require(not issues, issues)


if __name__ == "__main__":
    dest = here / "record"
    if len(sys.argv) == 2:
        collect(Path(sys.argv[1]).resolve(strict=True), dest)
    check(dest)
