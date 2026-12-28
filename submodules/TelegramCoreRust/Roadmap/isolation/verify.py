from collections import Counter
import csv
import json
from pathlib import Path
import shutil
import sys

from snapshot import base, here, verify, require, digest, fingerprint
from evidence import record, check_focus, write
from measure import idle
from verify_current import discovery, verify_phase, range_traps
from archive_current import summary
from check_profiles import profiles, check_ranges

phases = ("ordinary", "traps", "idle")
files = {"focused.json", "controls.json", "measurement.json", "execution.csv", "linked-lines.csv"}
cases = {
    "calls_confirming::a_call_that_cannot_be_confirmed_is_abandoned":
        (1, "Require confirming before dropping or termination and exact six confirmation and four discard requests."),
    "r7_folders::foreign_entry_in_the_folder_log_is_dropped_before_the_pull":
        (2, "A foreign entry must disappear before one pull within 25 seconds on both paths."),
    "secret_out_lifecycle::creating_a_secret_chat_sends_the_public_value_of_the_stored_secret":
        (1, "Require stored state, peer and operation effects plus both exact serialized requests."),
}


def load(path):
    return json.loads(path.read_text())


def collect(root):
    frozen = verify()
    keys = discovery(root, "linked")
    require(fingerprint(keys) == frozen["linked"], "unexpected linked discovery")
    timers = {"linked/" + idle}
    traps = {k for k in keys if "_traps::" in k}
    partitions = {"ordinary": set(keys) - timers - traps, "traps": traps, "idle": timers}
    with (base / "outcomes.tsv").open() as stream:
        outcomes = {r["test"]: r for r in csv.DictReader(stream, delimiter="\t")}
    outcomes.update({name: dict(batches=n, outcome=desc) for name, (n, desc) in cases.items()})
    failures = []
    with (record / "execution.csv").open("x", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["phase", "target", "test", "status", "rust", "line", "assertion_candidates", "batches",
                         "requests", "suites", "trace_sha256", "outcome"])
        for phase, ids in partitions.items():
            failures.extend(verify_phase(root, phase, ids, outcomes, writer))
    report = {"failures": json.loads(json.dumps(failures).replace(str(root) + "/", ""))}
    for phase in (*phases, "range-traps"):
        entries = profiles(root, phase)
        data = load(root / phase / "result.json")
        data.update(profiles=len(entries), min_bytes=min(size for _, size, _ in entries), index_sha256=fingerprint(entries),
                    log_sha256=digest(root / phase / "cargo.log"), ranges=[r for _, _, r in entries if r["suite"] == "linked-laste_crash"])
        if phase == "ordinary":
            data["errors"] = [[r["suite"], r["exit"], r["response"]] for _, _, r in entries
                              if not r.get("fatal") and (r["exit"] or not r["response"])]
            log = (root / phase / "cargo.log").read_text()
            data["locations"] = [s.split("panicked at ")[-1].split("/TelegramCoreRust/")[-1].split(" : ")[0]
                                 for s in log.splitlines() if "panicked at " in s or "error: -[" in s]
            trace = root / phase / "observations/linked/r7_folders.foreign_entry_in_the_folder_log_is_dropped_before_the_pull"
            if trace.exists():
                data["folder"] = [json.loads(line)[2][0] for line in trace.read_text().splitlines()]
            ads = root / phase / "observations/linked/messages_ads.an_empty_or_failed_answer_leaves_the_cached_ads_published"
            if ads.exists():
                result = json.loads(ads.read_text())[2][0]
                data["ads"] = {
                    "counts": {label: [len(row[1]) for row in values] for label, values in result["states"].items()},
                    "requests": len(result["requests"]["messages.getSponsoredMessages"]),
                }
        report[phase] = data
    report["binary_sha256"] = digest(root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest/Contents/MacOS/TelegramCoreRustPackageTests")
    for mode in ("ordinary", "combined"):
        report[mode + "_lines"] = summary(root / (mode + ".json"))
    write(record / "measurement.json", report)
    shutil.copyfile(root / "combined.csv", record / "linked-lines.csv")
    write(record / "receipt.json", {
        "files": {name: digest(record / name) for name in sorted(files)},
        "sources": {str(p.relative_to(here)): digest(p) for p in here.rglob("*")
                    if p.suffix in (".py", ".rs") or p.name in ("snapshot.json", "probe.sha256")},
    })


def validate(dest):
    frozen = verify()
    receipt = load(dest / "receipt.json")
    require(set(receipt["files"]) == files, "wrong receipt scope")
    for name, checksum in receipt["files"].items():
        require(digest(dest / name) == checksum, name)
    require(receipt["sources"] == {str(p.relative_to(here)): digest(p) for p in here.rglob("*")
                                   if p.suffix in (".py", ".rs") or p.name in ("snapshot.json", "probe.sha256")}, "stale verifier or fixture")
    failed = check_focus(load(dest / "focused.json"), load(dest / "controls.json"))
    measurement = load(dest / "measurement.json")
    failed += measurement["failures"] + measurement["ordinary"]["errors"]
    for phase in ("ordinary", "range-traps"):
        check_ranges(measurement[phase]["ranges"])
    seen, counts = set(), Counter()
    with (dest / "execution.csv").open() as stream:
        for row in csv.DictReader(stream):
            key = row["target"] + "/" + row["test"]
            phase = "idle" if row["test"] == idle else "traps" if "_traps::" in key else "ordinary"
            require(row["phase"] == phase and key not in seen, key)
            seen.add(key)
            if row["status"] != "ok" or not row["assertion_candidates"] or len(row["trace_sha256"]) != 64:
                failed.append(key)
            if row["test"] in range_traps:
                counts[phase] += 1
            else:
                if int(row["batches"]) == 0:
                    failed.append([key, "missing observations"])
                counts[phase] += int(row["requests"] if phase == "traps" else row["batches"])
    require(fingerprint(sorted(seen)) == frozen["linked"], "changed discovery")
    counts["ordinary"] += len(measurement["ordinary"]["errors"])
    counts["range-traps"] = 4
    for phase in (*phases, "range-traps"):
        m = measurement[phase]
        require(counts[phase] == m["profiles"] and m["min_bytes"] > 0, (phase, counts[phase], m["profiles"]))
        if m["exit"]:
            failed.append([phase, m["exit"]])
    print("Reconciled", len(seen), "linked IDs and profiles", dict(counts))
    require(not failed, failed)


if __name__ == "__main__":
    if len(sys.argv) == 2:
        collect(Path(sys.argv[1]).resolve(strict=True))
    validate(record)
