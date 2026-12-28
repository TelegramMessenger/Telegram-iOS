import argparse
from collections import Counter
import csv
import hashlib
import re
from pathlib import Path

base = Path(__file__).resolve().parent


def rows(path):
    with path.open(newline="") as stream:
        yield from csv.DictReader(stream)


def expand(ranges):
    for span in ranges.split():
        bounds = list(map(int, span.split("-")))
        if not 1 <= len(bounds) <= 2 or not 0 < bounds[0] <= bounds[-1]:
            raise ValueError(span)
        yield from range(bounds[0], bounds[-1] + 1)


def check_simulator(lcov, catalog):
    wanted = {key for key, (_, kind) in catalog.items() if kind == "legacy-events"}
    hit = set()
    source = None
    with lcov.open() as stream:
        for line in stream:
            if line.startswith("SF:"):
                source = line.rstrip().partition("/TelegramCore/Sources/")[2]
            elif line.startswith("DA:") and source:
                number, count, *_ = line[3:].split(",")
                key = source, int(number)
                if key in wanted and 0 < int(count) < 1 << 63:
                    hit.add(key)
            elif line.startswith("end_of_record"):
                source = None
    print(f"Simulator legacy events: {len(hit)}/{len(wanted)}")
    if wanted - hit:
        raise ValueError(sorted(wanted - hit))


def cargo_rows(path, listing):
    target = "linked"
    found = {}
    for line in path.read_text().splitlines():
        if match := re.match(r"\s*Running tests/(\w+)\.rs", line):
            target = match[1]
        if listing:
            match = re.fullmatch(r"(\S+): (test)", line)
        else:
            match = re.fullmatch(r"test (\S+) \.\.\. (ok|FAILED|ignored.*)", line)
        if match:
            key = target, match[1]
            if key in found:
                raise ValueError((path, key))
            found[key] = match[2]
    if not found:
        raise ValueError(f"No test records in {path}")
    return found


def execution(discovery, logs):
    discovered = cargo_rows(discovery, True)
    passed = set()
    failed = []
    for log in logs:
        outcomes = cargo_rows(log, False)
        print(log.name, dict(Counter(outcomes.values())))
        for key, result in outcomes.items():
            if key not in discovered:
                raise ValueError((log, key))
            if result == "ok":
                if key in passed:
                    raise ValueError(("duplicate execution", log, key))
                passed.add(key)
            else:
                failed.append((log.name, key, result))
                print(log.name, key, result)
    print(f"Distinct passes: {len(passed)}/{len(discovered)}")
    if failed:
        raise ValueError(failed)
    if discovered.keys() - passed:
        raise ValueError(sorted(discovered.keys() - passed))


def reconcile(profile, discovery, simulator):
    inventory = {}
    for row in rows(base / "files.csv"):
        if row["lane"] != "contract":
            continue
        source = base.parents[1] / "TelegramCore" / row["path"]
        data = source.read_bytes()
        if hashlib.sha256(data).hexdigest() != row["sha256"]:
            raise ValueError(source)
        inventory[row["path"].removeprefix("Sources/")] = (row["packet"], len(data.splitlines()))
    catalog = {}
    tests = set()
    for name in ["unreachable.csv", "review.csv"]:
        for row in rows(base / name):
            path = row["path"]
            if "test" in row:
                tests.add(row["test"])
                numbers = list(expand(row["ranges"]))
            else:
                numbers = list(range(int(row["first"]), int(row["last"]) + 1))
                if len(numbers) != int(row["lines"]):
                    raise ValueError(row)
            for line in numbers:
                if (path, line) in catalog or not 0 < line <= inventory[path][1]:
                    raise ValueError((path, line))
                catalog[path, line] = name, row["category"]
    if simulator:
        check_simulator(simulator, catalog)
    if discovery:
        ids = {line.removesuffix(": test") for line in discovery.read_text().splitlines() if line.endswith(": test")}
        if tests - ids:
            raise ValueError(sorted(tests - ids))
    seen, missing, omitted = set(), set(), []
    hits = total = 0
    for row in rows(profile):
        path = row["source"]
        packet, length = inventory[path]
        if path in seen or row["packet"] != packet:
            raise ValueError(row)
        seen.add(path)
        if row["status"] == "omitted":
            if any(row[key] for key in ["lines", "rust_hits", "remaining", "missing_ranges"]):
                raise ValueError(row)
            omitted.append(path)
            continue
        size, covered = int(row["lines"]), int(row["rust_hits"])
        numbers = list(expand(row["missing_ranges"]))
        if not 0 < size <= length or not 0 <= covered <= size or max(numbers, default=0) > length:
            raise ValueError(row)
        if len(set(numbers)) != len(numbers) or len(numbers) != size - covered or len(numbers) != int(row["remaining"]):
            raise ValueError(row)
        missing.update((path, line) for line in numbers)
        hits += covered
        total += size
    if seen != set(inventory) or total != 203597:
        raise ValueError("Review inventory or denominator change")
    print(f"{hits}/{total}, {len(missing)} misses, {len(omitted)} without counters")
    for path in omitted:
        print("omitted", path)
    for name in ["unreachable.csv", "review.csv"]:
        keys = {key for key, value in catalog.items() if value[0] == name}
        print(name, len(keys & missing), "overlap,", len(keys - missing), "outside")
        print(sorted(Counter(catalog[key][1] for key in keys & missing).items()))
    for path, line in sorted(missing - catalog.keys()):
        print("unclassified", path, line)
    if missing - catalog.keys():
        raise SystemExit(1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("profile", type=Path, nargs="?", default=base / "rust-gaps.csv")
    parser.add_argument("--discovery", type=Path)
    parser.add_argument("--simulator-lcov", type=Path)
    parser.add_argument("--execution", nargs="+", type=Path)
    args = parser.parse_args()
    if args.execution:
        if not args.discovery:
            parser.error("--execution requires --discovery")
        execution(args.discovery, args.execution)
    reconcile(args.profile, args.discovery, args.simulator_lcov)
