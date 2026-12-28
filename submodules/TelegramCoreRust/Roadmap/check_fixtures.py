from collections import defaultdict
import json
from pathlib import Path

package = Path(__file__).resolve().parents[1]


def records(mode):
    ids = set()
    for root in (package / "SwiftTests/TelegramCoreRustTests/Fixtures", package / "Replay"):
        for path in sorted(root.glob("*/cases.jsonl")):
            names = ["cases", "failures", "release" if mode == "release" else "debug-traps"]
            for name in names:
                source = path.with_name(name + ".jsonl")
                if not source.exists():
                    continue
                for line in source.read_text().splitlines():
                    row = json.loads(line)
                    if row["id"] in ids or not row["id"].startswith(path.parent.name + "."):
                        raise ValueError(row["id"])
                    ids.add(row["id"])
                    yield path.parent.name, name, row


def fixture_counts(mode):
    totals = defaultdict(int)
    for suite, _, _ in records(mode):
        totals[suite] += 1
    return dict(totals)


def verify_corpus(root, mode):
    path = root / mode / "observations/corpus/replay_every_fixture_against_the_selected_core"
    wanted = defaultdict(list)
    for suite, kind, row in records(mode):
        if kind in ("cases", "release") and (package / "SwiftTests/TelegramCoreRustTests/Fixtures" / suite).is_dir():
            wanted[suite].append(row)
    with path.open() as stream:
        for line in stream:
            suite, inputs, observations = json.loads(line)
            rows = wanted.pop(suite)
            if len(inputs) != len(rows) or len(observations) != len(rows):
                raise ValueError((mode, suite))
            for row, given, actual in zip(rows, inputs, observations):
                for key, value in [("input", given), ("expected", actual)]:
                    if json.dumps(value, sort_keys=True) != json.dumps(row[key], sort_keys=True):
                        raise ValueError((mode, row["id"], key))
    if wanted:
        raise ValueError((mode, sorted(wanted)))


def linked_cases(root, phase="ordinary"):
    import re
    cases = defaultdict(list)
    for suite, kind, row in records("debug"):
        if kind == "cases":
            cases[suite].append(row)
    declarations = re.findall(r'linked_suite!\(\s*(\w+),\s*"([^"]+)",\s*(\d+)', (package / "tests/linked.rs").read_text())
    if len(declarations) != 59:
        raise ValueError(len(declarations))
    seen = {}
    for test, suite, count in declarations:
        file = root / phase / "observations/linked" / test
        [(name, inputs, results)] = [json.loads(line) for line in file.read_text().splitlines()]
        if name != suite or len(inputs) != int(count) or len(results) != int(count):
            raise ValueError(file)
        source = iter(cases[suite])
        for number, (request, result) in enumerate(zip(inputs, results), 1):
            row = next((row for row in source if json.dumps(request, sort_keys=True) == json.dumps(row["input"], sort_keys=True)), None)
            if row is None or json.dumps(result, sort_keys=True) != json.dumps(row["expected"], sort_keys=True):
                raise ValueError((file, number, row))
            if row["id"] in seen:
                raise ValueError(row["id"])
            seen[row["id"]] = (test, number)
    return seen


def ledger(root, output):
    import csv
    import hashlib
    from reconcile import cargo_rows
    for mode in ["debug", "release"]:
        verify_corpus(root, mode)
        results = cargo_rows(root / mode / "cargo.log", False)
        if results.get(("corpus", "replay_every_fixture_against_the_selected_core")) != "ok":
            raise ValueError(mode)
    results = cargo_rows(root / "ordinary/cargo.log", False)
    linked = linked_cases(root)
    coverage = defaultdict(list)
    inventory = {}
    for mode in ["debug", "release"]:
        for suite, kind, row in records(mode):
            key = row["id"]
            if key in inventory and inventory[key] != (suite, kind, row):
                raise ValueError(key)
            inventory[key] = suite, kind, row
            if kind in ("cases", "release") and (package / "SwiftTests/TelegramCoreRustTests/Fixtures" / suite).is_dir():
                coverage[key].append(mode)
    with output.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["id", "record", "sha256", "rust_corpus", "linked_replay", "ordinal"])
        for key, (suite, kind, row) in sorted(inventory.items()):
            test, index = linked.get(key, ("", ""))
            if test and results.get(("linked", test)) != "ok":
                raise ValueError(test)
            sha = hashlib.sha256(json.dumps(row, sort_keys=True).encode()).hexdigest()
            writer.writerow([key, kind, sha, " ".join(coverage[key]), test, index])
    print(len(inventory), "distinct fixture IDs,", len(linked), "linked matches,", len(coverage), "standalone Rust corpus matches")
