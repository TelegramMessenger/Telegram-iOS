import argparse
from collections import Counter
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess

from assertions import references
from channel_controls import controls
from check_fixtures import fixture_counts, ledger, linked_cases
from measure import base, commands, idle, stress_ids
from reconcile import cargo_rows
from source_inventory import core, tracked

catalog_hash = "5b7a57ef2511a28495679e603ca7884148d897cb0afc113ab138462967e133ea"
package = base.parent
modes = ("linked", "debug", "release")


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inputs():
    files = [p for name in ("tests", "Replay", "SwiftTests") for p in (package / name).rglob("*") if p.is_file()]
    files.extend(package / name for name in ("build.rs", "Cargo.toml", "Cargo.lock", "Package.swift", "linked.py", "run.py", "sources.json"))
    files.extend(base / name for name in ("outcomes.tsv", "story-reaction-fix.csv", "files.csv", "tasks.csv", "current-gaps.csv", "measure.py", "source_inventory.py"))
    values = {str(p.relative_to(package)): digest(p) for p in files}
    values["../TelegramCore/Package.swift"] = digest(core / "Package.swift")
    return values


def require(ok, detail):
    if not ok:
        raise ValueError(detail)


def fingerprint(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()


def discovery(root, mode):
    folder = root / (mode + "-list")
    result = json.loads((folder / "result.json").read_text())
    require(result == {"command": commands(mode) + ["--", "--list"], "exit": 0}, result)
    rows = cargo_rows(folder / "cargo.log", True)
    return sorted(target + "/" + test for target, test in rows)


def assertion_file(target, test):
    parts = test.split("::")
    source = package / "tests" / (target + ".rs")
    if target == "linked" and len(parts) > 1:
        path = package / "tests/linked" / (parts[0] + ".rs")
        if path.is_file():
            source = path
    return source


def traces(folder, target, test):
    path = folder / "observations" / target / test.replace("::", ".")
    batches = 0
    size = 0
    suites = set()
    with path.open() as stream:
        for line in stream:
            suite, requests, responses = json.loads(line)
            require(isinstance(suite, str) and suite and isinstance(requests, list) and requests and
                    isinstance(responses, list) and len(requests) == len(responses), path)
            batches += 1
            size += len(requests)
            suites.add(suite)
    require(batches, path)
    return batches, size, " ".join(sorted(suites)), digest(path)


range_traps = {
    "laste_crash::a_single_forward_refused_with_an_unindexed_expired_file_reference_traps",
    "laste_crash::an_album_refused_with_an_unindexed_expired_file_reference_traps",
}


def range_diagnostic(root, test):
    log = root / "range-traps/cargo.log"
    result = json.loads(log.with_name("result.json").read_text())
    require(result == {"command": commands("linked")[:7] + ["--test", "linked", "--", "--show-output",
                          "--test-threads=1", "laste_crash::"], "exit": 0}, result)
    require(cargo_rows(log, False).get(("linked", test)) == "ok", test)
    block = log.read_text().partition("---- " + test + " stdout ----")[2].split("---- ", 1)[0]
    require(block.count("Fatal error: Range requires lowerBound <= upperBound") == 1, test)
    return 0, 0, "supplemental range fatal diagnostic", hashlib.sha256(block.encode()).hexdigest()


def verify_phase(root, phase, expected, outcomes, writer):
    folder = root / phase
    result = json.loads((folder / "result.json").read_text())
    rows = cargo_rows(folder / "cargo.log", False)
    failures = []
    if result["exit"] != 0:
        failures.append((phase, "exit", result["exit"]))
    if phase in ("debug", "release"):
        require(result["command"] == commands(phase) + ["--", "--test-threads=2"], phase)
    if phase == "ordinary":
        require(result["command"] == commands("linked") + ["--", "--test-threads=5", "--skip", "_traps::", "--skip", idle], phase)
    if phase in ("idle", "traps"):
        filters = ["--exact", idle] if phase == "idle" else ["--test-threads=1", "_traps::"]
        require(result["command"] == commands("linked")[:7] + ["--test", "linked", "--", *filters], phase)
    if phase.startswith("stress-"):
        require(result["command"] == commands("linked")[:7] + ["--test", "linked", "--", "--test-threads=8", "--exact", *stress_ids()], phase)
    actual = {target + "/" + test for target, test in rows}
    if actual != expected:
        failures.append((phase, "IDs differ", sorted(expected ^ actual)))
    for (target, test), status in sorted(rows.items()):
        source = assertion_file(target, test)
        record = outcomes.get(test) if target == "linked" else None
        if status != "ok":
            failures.append((phase, test, status))
        try:
            evidence = range_diagnostic(root, test) if test in range_traps else traces(folder, target, test)
            if record:
                require(evidence[0] == int(record["batches"]), (test, "unexpected batch count", evidence[0]))
        except (FileNotFoundError, ValueError) as error:
            failures.append((phase, test, str(error)))
            evidence = [0, 0, "", ""]
        line, locations = references(source, test)
        if not locations:
            failures.append((phase, test, "no assertion references"))
        writer.writerow([phase, target, test, status, source.relative_to(package), line, locations, *evidence,
                         record["outcome"] if record else "unreviewed"])
    print(phase, dict(Counter(rows.values())), "expected", len(expected))
    return failures


def verify_faults(root):
    directory = root / "sensitivity"
    expected = linked_cases(root)
    require(linked_cases(root, "sensitivity") == expected, "independent capture differs")
    tests = {test for test, _ in expected.values()}
    require(cargo_rows(directory / "cargo.log", False) == {("linked", test): "ok" for test in tests}, directory)
    require(json.loads((directory / "result.json").read_text())["exit"] == 0, directory)
    with (directory / "faults.csv").open() as stream:
        rows = list(csv.DictReader(stream))
    observed = set()
    for row in rows:
        test, index = row["test"], int(row["ordinal"])
        require((test, index) not in observed, row)
        observed.add((test, index))
        require(digest(directory / "observations/linked" / test) == row["trace_sha256"], row)
        if index:
            require(expected[row["id"]] == (test, index) and row["exit"] == "101" and row["result"] == "rejected", row)
        else:
            require(not row["id"] and row["exit"] == "0" and row["result"] == "unchanged", row)
    require(observed == set(expected.values()) | {(test, 0) for test in tests}, "incomplete sensitivity controls")


def verify_sweep(root, expected):
    with (root / "sweep.csv").open() as stream:
        rows = list(csv.DictReader(stream))
    require(len(rows) == len(expected) and {r["target"] + "/" + r["test"] for r in rows} == expected, "incomplete sweep")
    for row in rows:
        if row["perturbation"] == "assertion rejected":
            require(row["reference"] == "ok" and row["replay"] == "unchanged", row)
            require(json.loads(row["path"]) and re.fullmatch(r"[0-9a-f]{64}", row["stdout_sha256"]), row)
            require(re.fullmatch(r"tests/.+\.rs:\d+:\d+", row["failure_site"]), row)
    with (root / "extra.csv").open() as stream:
        extra = list(csv.DictReader(stream))
    original = {row["test"] for row in rows if row["perturbation"] == "survived"}
    require(len(extra) == len({row["test"] for row in extra}) == 10, "incomplete supplemental checks")
    for row in extra:
        require(row["test"] in original and row["original"] == "ok" and row["mutation"] == "rejected", row)
        require(row["trace_sha256"] == digest(root / "ordinary/observations/linked" / row["test"].replace("::", ".")), row)
    counts = Counter(row["perturbation"] or row["replay"] for row in rows)
    print("Observation sensitivity", dict(counts))
    return len(rows) - counts["assertion rejected"]


def profile_failures(root):
    issues = []
    for phase in ("ordinary", "idle", "traps"):
        profiles = list((root / phase / "profiles").glob("*.profraw"))
        if not profiles:
            issues.append((phase, "no profiles"))
        for path in profiles:
            if not path.stat().st_size:
                issues.append((phase, "empty profile", path.name))
    return issues


def verify(root, output):
    files = tracked()
    subprocess.run(["python3", "-B", base / "gap_inventory.py", "--check"], check=True)
    require(digest(root / "catalog.csv") == catalog_hash, "stale or incomplete source catalog")
    freeze = json.loads((base / "freeze.json").read_text())
    pinned = {f["path"] for f in files}
    generated = {str(path.relative_to(core)): digest(path) for path in (core / "Sources").rglob("*.swift")
                 if str(path.relative_to(core)) not in pinned}
    require(freeze["generated"] == generated, "generated Swift inputs changed")
    require(freeze["inputs"] == fingerprint(inputs()), "stale source, contract or build inputs")
    with (base / "outcomes.tsv").open() as stream:
        records = list(csv.DictReader(stream, delimiter="\t"))
    outcomes = {r["test"]: r for r in records}
    require(len(outcomes) == len(records) and records, "empty or duplicate outcomes")
    for test, record in outcomes.items():
        source = core / "Sources" / record["source"]
        start, end = map(int, record["lines"].split("-"))
        require(0 < start <= end <= len(source.read_bytes().splitlines()), record)
        require(record["outcome"] and "fn " + test.split("::")[-1] + "(" in assertion_file("linked", test).read_text(), record)
    ids = {}
    for mode in modes:
        keys = discovery(root, mode)
        require(fingerprint(keys) == freeze[mode], (mode, "discovery differs"))
        ids[mode] = set(keys)
    require({"linked/" + key for key in outcomes} <= ids["linked"], "missing reviewed contract")
    timer = {"linked/" + idle}
    traps = {key for key in ids["linked"] if "_traps::" in key}
    stress = {"linked/" + key for key in stress_ids()}
    phases = {"ordinary": ids["linked"] - timer - traps, "idle": timer, "traps": traps,
              "debug": ids["debug"], "release": ids["release"], **{f"stress-{i}": stress for i in range(1, 4)}}
    failures = profile_failures(root)
    with output.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["phase", "target", "test", "status", "rust", "line", "assertion_candidates", "batches", "requests", "suites", "trace_sha256", "outcome"])
        for phase, expected in phases.items():
            failures += verify_phase(root, phase, expected, outcomes, writer)
    for mode in ("debug", "release"):
        folder = root / (mode + "-replay")
        require(json.loads((folder / "result.json").read_text())["exit"] == 0, folder)
        entries = re.findall(r"^(\S+) (\d+) passed twice", (folder / "cargo.log").read_text(), re.M)
        expected = fixture_counts(mode)
        require(len(entries) == len(expected) and {k: int(n) for k, n in entries} == expected, folder)
    ledger(root, output.with_suffix(".fixtures.csv"))
    verify_faults(root)
    sensitivity_gaps = verify_sweep(root, ids["linked"])
    if failures:
        print("Execution issues", failures)
    for test, (_, names) in controls.items():
        control = test.split("::")[1]
        for fault in ["unchanged", *names]:
            log = root / "controls" / (control + "." + fault)
            verdict = "ok" if fault == "unchanged" else "FAILED"
            require(cargo_rows(log, False) == {("linked", test): verdict}, log)
            if verdict == "FAILED":
                require("assertion `left == right` failed" in log.read_text(), log)
    with (root / "catalog.csv").open() as stream:
        catalog = list(csv.DictReader(stream))
    with (base / "current-gaps.csv").open() as stream:
        gaps = list(csv.DictReader(stream))
    scope = {key for key in ids["linked"] if key not in {"linked/" + test for test in outcomes}}
    pending = sum(bool(gap["unresolved"]) for gap in gaps)
    with (base / "witnesses.tsv").open() as stream:
        witnesses = list(csv.DictReader(stream, delimiter="\t"))
    covered = set()
    for row in witnesses:
        key = int(row["row"])
        require(1 <= key <= len(catalog) and key not in covered, row)
        obligation = catalog[key - 1]
        require(row["test"] in outcomes and row["assertion"] and row["outcome"] == obligation["obligation"], row)
        contract = outcomes[row["test"]]
        lo, hi = map(int, contract["lines"].split("-"))
        require(obligation["source"] == "Sources/" + contract["source"] and lo <= int(obligation["line"]) <= hi, row)
        source = assertion_file("linked", row["test"]).read_text()
        body = source.split("fn " + row["test"].split("::")[-1] + "(", 1)[1].split("\n}", 1)[0]
        require(row["assertion"] in body and "assert" in body, row)
        covered.add(key)
    require(not failures and len(covered) == len(catalog) and not scope and not pending and not sensitivity_gaps,
            f"{len(failures)} execution issues, {len(catalog) - len(covered)} source review rows without witnesses, {len(scope)} unreviewed linked IDs, {pending} open gap reviews, {sensitivity_gaps} unresolved sensitivity probes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    verify(args.root, args.output)
