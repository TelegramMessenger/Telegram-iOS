from collections import Counter
import csv
import json
from pathlib import Path
import sys

from snapshot import base, here, verify, require, digest, fingerprint
from focus import schedules
from contention import names
from sensitivity import faults
from reconcile import cargo_rows
from measure import idle
from verify_current import discovery, verify_phase
from archive_current import summary
from check_profiles import profiles, check_ranges

record = here / "record"


def write(path, data):
    path.write_text(json.dumps(data, sort_keys=True, indent=2) + "\n")


def inventory():
    for i in range(1, 4):
        for label, name in schedules.items():
            yield f"{label}-{i}", label, name
    for group in names():
        for case, label in group.items():
            yield case, label, schedules[label]
    for i in range(1, 4):
        for label in ("hold_discard", "hold_both"):
            for j in range(3):
                yield f"{label}-{i}-{j}", label, "call::" + label


def capture(root):
    verify()
    rows = {}
    for case, label, name in inventory():
        folder = root / case
        log = folder / "cargo.log"
        result = json.loads((folder / "result.json").read_text())
        require(result["command"][1:] == ["--exact", name], case)
        statuses = cargo_rows(log, False)
        require(set(statuses) == {("linked", name)}, case)
        status = statuses[("linked", name)]
        require((status, result["exit"]) in {("ok", 0), ("FAILED", 101)}, case)
        entry = dict(label=label, name=name, status=status, exit=result["exit"], log_sha256=digest(log))
        indexes = sorted((folder / "profile-index").glob("*.json"))
        require(indexes, case)
        entry["exchanges"] = []
        for index in indexes:
            item = json.loads(index.read_text())
            raw, = (folder / "profiles").glob(index.stem + "-*.profraw")
            entry["exchanges"].append(dict(exit=item["exit"], response=item["response"], raw_bytes=raw.stat().st_size))
        if result["exit"]:
            text = log.read_text()
            entry["terminal_timeout"] = "Exceeded timeout of 20 seconds" in text
            for line in text.splitlines():
                if "CALL_ISOLATION " in line:
                    entry["failed_events"] = json.loads(line.partition("CALL_ISOLATION ")[2])
        binary = "probe" if label.startswith("hold_") else "probes"
        trace = folder / "observations" / binary / name.replace("::", ".")
        if trace.exists():
            entry["trace_sha256"] = digest(trace)
            entries = [json.loads(line) for line in trace.read_text().splitlines()]
            entry["batches"] = len(entries)
            entry["samples"] = sum(len(inputs) for _, inputs, _ in entries)
            for suite, inputs, outputs in entries:
                require(len(inputs) == len(outputs) and inputs, case)
                if suite == "linked-r7_folders":
                    entry.setdefault("folders", []).extend(outputs)
                if suite == "linked-calls_confirming":
                    timelines = []
                    for out in outputs:
                        timeline = out.get("callEvents", [])
                        timelines.append(dict(
                            requests={m: len(v) for m, v in out["payloads"].items()},
                            publications=[[e[2], *e[4]] for e in timeline if e[3] == "watch.enter"],
                            append_order=[timeline[e[4][1]][4][1] for e in timeline if e[3] == "watch.append"],
                        ))
                    entry["calls"] = timelines
                if suite == "linked-secret_out_lifecycle" and label in ("tl", "width"):
                    entry["sizes"] = []
                    for item, wire in zip(inputs, outputs):
                        data = bytes.fromhex(wire)
                        size = data[28] if data[28] < 254 else int.from_bytes(data[29:32], "little")
                        entry["sizes"].append([len(item["serializePublic"]), size, len(data)])
        rows[case] = entry
    record.mkdir(exist_ok=True)
    write(record / "focused.json", rows)
    write(record / "controls.json", json.loads((root / "controls.json").read_text()))
    return rows


def check_focus(rows, controls):
    expected = {case: (label, test) for case, label, test in inventory()}
    require(set(rows) == set(expected), "missing or extra focused schedule")
    require(set(controls) == set(faults), "control families")
    for label, changes in faults.items():
        require(controls[label] == {"unchanged": 0, **{key: 101 for key in changes}}, label)
    for key, entry in rows.items():
        label = entry["label"]
        require(expected[key] == (label, entry["name"]), key)
        require(len(entry["log_sha256"]) == 64 and entry["exchanges"], key)
        require((entry["status"], entry["exit"]) in {("ok", 0), ("FAILED", 101)}, key)
        if entry["status"] == "FAILED":
            if entry.get("terminal_timeout"):
                events = entry["failed_events"]
                require(events[-1][3] == "action.failed", key)
            continue
        require(entry["batches"] == len(entry["exchanges"]) and len(entry["trace_sha256"]) == 64, key)
        require(all(e["response"] and not e["exit"] and e["raw_bytes"] for e in entry["exchanges"]), key)
        if label in ("folders", "queued", "cleaned"):
            require([v["core"] for v in entry["folders"]] == ([False, True] if label == "folders" else [True]), key)
            for v in entry["folders"]:
                require(v["before"] == ["foreign"] and v["pullQueued"] and v["foreignCleaned"] and
                        v["foreignLeft"] == 0 and v["pulls"] == 1 and v["foreignPresentAtFirstPull"] is False
                        and v["completedInTime"], key)
        if label == "width":
            require(entry["sizes"] == [[256, n, 284 if n == 253 else 288] for n in
                                      (256, 256, 256, 255, 256, 254, 256, 253)], key)
        if label == "tl":
            require(entry["sizes"] == [[n, n, 284 if n == 253 else 288] for n in
                                      (253, 253, 254, 254, 255, 255, 256, 256)], key)
        if entry["name"].startswith("call::"):
            require(len(entry["calls"]) == (6 if label == "fresh" else 1), key)
            methods = Counter()
            for c in entry["calls"]:
                methods.update(c["requests"])
                if label != "original":
                    require(c["append_order"] and c["append_order"] == [r[2] for r in c["publications"]], key)
            require(methods == {"phone.confirmCall": 6, "phone.discardCall": 4}, key)
    print("Focused", dict(Counter(r["status"] for r in rows.values())), "negative controls", sum(map(len, faults.values())))
    return [k for k, v in rows.items() if v["status"] != "ok"]


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve(strict=True)
    rows = capture(root)
    failed = check_focus(rows, json.loads((record / "controls.json").read_text()))
    require(not failed, failed)
