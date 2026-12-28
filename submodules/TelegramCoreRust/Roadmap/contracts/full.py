from collections import Counter
import csv
import json
from pathlib import Path
import sys

from snapshot import base, here, historical_ids, verify_historical
from archive_current import summary
from check_profiles import check_ranges, profiles
from measure import commands, idle
from reconcile import cargo_rows
from verify_current import digest, discovery, fingerprint, range_traps, require, traces


def previous_failures():
    prior = {}
    for path in ("current/evidence.csv", "fill/record/evidence.csv", "isolation/record/execution.csv"):
        with (base / path).open() as stream:
            prior[path] = sorted(row["target"] + "/" + row["test"] for row in csv.DictReader(stream)
                                 if row["phase"] in ("ordinary", "idle", "traps") and row["status"] != "ok")
    return prior


def partitions(keys):
    timer = {"linked/" + idle}
    traps = {name for name in keys if "_traps::" in name}
    return {"ordinary": set(keys) - traps - timer, "traps": traps, "idle": timer}


def collect_phase(root, phase, expected):
    folder = root / phase
    data = json.loads((folder / "result.json").read_text())
    cargo = commands("linked")
    single = cargo[:7] + ["--test", "linked", "--"]
    require(data["command"] == {
        "ordinary": cargo + ["--", "--test-threads=5", "--skip", "_traps::", "--skip", idle],
        "traps": single + ["--test-threads=1", "_traps::"],
        "idle": single + ["--exact", idle],
    }[phase], phase)
    rows = cargo_rows(folder / "cargo.log", False)
    outcomes = {target + "/" + test: status for (target, test), status in rows.items()}
    require(outcomes.keys() == expected, sorted(outcomes.keys() ^ expected))
    failures = {key: value for key, value in outcomes.items() if value != "ok"}
    launches = Counter()
    evidence = {}
    missing = []
    for (target, test), status in rows.items():
        key = target + "/" + test
        if test in range_traps:
            launches["linked-laste_crash"] += 1
            continue
        path = folder / "observations" / target / test.replace("::", ".")
        if not path.exists():
            missing.append(key)
            continue
        evidence[key] = traces(folder, target, test)
        for line in path.read_text().splitlines():
            suite, inputs, outputs = json.loads(line)
            launches[suite] += len(inputs) if phase == "traps" else 1
    entries = profiles(root, phase)
    actual = Counter(row["suite"] for _, _, row in entries)
    errors = Counter(row["suite"] for _, _, row in entries if phase != "traps" and not row.get("fatal")
                     and (row["exit"] or not row["response"]))
    return dict(exit=data["exit"], log=digest(folder / "cargo.log"), outcomes=fingerprint(outcomes),
                passed=sum(status == "ok" for status in outcomes.values()), failures=failures,
                traces=len(evidence), trace_digest=fingerprint(evidence), absent=sorted(missing),
                profiles=len(entries), min_bytes=min(size for _, size, _ in entries),
                profile_index=fingerprint(entries), expected_from_traces_and_aborts=sum(launches.values()),
                adapter_errors=errors, extra=dict(actual - launches - errors), missing=dict((launches + errors) - actual),
                ranges=[row for _, _, row in entries if row["suite"] == "linked-laste_crash"])


def check_merge(root, mode):
    phases = ("ordinary", "idle") if mode == "ordinary" else ("traps",)
    expected = Counter(path for phase in phases for path in (root / phase / "profiles").glob("*.profraw"))
    actual = Counter()
    for path in map(Path, (root / (mode + ".list")).read_text().splitlines()):
        if path.suffix == ".profdata":
            actual.update(map(Path, path.with_suffix(".list").read_text().splitlines()))
        else:
            actual[path] += 1
    require(expected and actual == expected, ("merge mismatch", mode))
    return sum(actual.values())


def collect(root):
    pins = verify_historical()
    keys = discovery(root, "linked")
    require(fingerprint(keys) == pins["linked"], "discovery changed")
    binary = root / "swiftpm/debug/TelegramCoreRustPackageTests.xctest/Contents/MacOS/TelegramCoreRustPackageTests"
    bundle = digest(binary)
    require(bundle == (root / "bundle.sha256").read_text().split()[0], "bundle changed")
    runs = {phase: collect_phase(root, phase, ids) for phase, ids in partitions(keys).items()}
    lines = {}
    for mode in ("ordinary", "combined"):
        report = summary(root / (mode + ".json"))
        counters = report.pop("untrusted_counters")
        report["untrusted"] = dict(Counter(row["source"] for row in counters))
        lines[mode] = report
    return dict(bundle=bundle, inputs=pins["inputs"], discovery=pins["linked"], runs=runs,
                gaps=digest(root / "combined.csv"),
                prior=previous_failures(), lines=lines, merged={mode: check_merge(root, mode) for mode in ("ordinary", "traps")})


def check(record):
    pins = verify_historical()
    keys = sorted(historical_ids() + pins["added"])
    require(record["inputs"] == pins["inputs"] and record["discovery"] == pins["linked"], "different inputs")
    require(record["prior"] == previous_failures(), "different historical failures")
    require(len(keys) == len(set(keys)) == 4427, "linked inventory changed")
    require(record["gaps"] == digest(here / "full-lines.csv"), "gap ledger changed")
    runs = record["runs"]
    check_ranges(runs["ordinary"]["ranges"])
    require(record["merged"] == {"ordinary": runs["ordinary"]["profiles"] + runs["idle"]["profiles"],
                                  "traps": runs["traps"]["profiles"]}, "different merge totals")
    failures = []
    for phase, ids in partitions(keys).items():
        run = record["runs"][phase]
        outcomes = dict.fromkeys(ids, "ok")
        outcomes.update(run["failures"])
        require(set(outcomes) == ids and fingerprint(outcomes) == run["outcomes"], phase)
        require(len(ids) - len(run["failures"]) == run["passed"], phase)
        require(run["traces"] + len(run["absent"]) + (len(range_traps) if phase == "ordinary" else 0) == len(ids), phase)
        require(run["profiles"] == run["expected_from_traces_and_aborts"] + sum(run["adapter_errors"].values())
                + sum(run["extra"].values()) - sum(run["missing"].values()) and run["min_bytes"] > 0, phase)
        if run["exit"] or run["failures"] or run["absent"] or run["adapter_errors"] or run["extra"] or run["missing"]:
            failures.append(phase)
        print(phase, run["passed"], "/", len(ids), "profiles", run["profiles"], run["failures"])
    return int(bool(failures))


if __name__ == "__main__":
    destination = here / "full.json"
    if len(sys.argv) == 2:
        record = collect(Path(sys.argv[1]).resolve(strict=True))
        with destination.open("x") as stream:
            json.dump(record, stream, sort_keys=True, indent=2)
            stream.write("\n")
    sys.exit(check(json.loads(destination.read_text())))
