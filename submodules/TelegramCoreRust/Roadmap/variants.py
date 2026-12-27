import argparse
import collections
import csv
import re
from pathlib import Path

case = re.compile(r"Test Case '-\[\S+\.([^ ]+) ([^\]]+)\]' (started|passed|skipped|failed)")
summary = re.compile(r"Executed (\d+) tests?, (?:with (\d+) tests? skipped and |with )?(\d+) failures?")
variants = ("default", "LeanSyncCore", "OneMachine", "SwiftIndex")


def results(lines):
    started = set()
    outcomes = {}
    totals = None
    completed = False
    for line in lines:
        for match in case.finditer(line):
            suite, method, state = match.groups()
            name = f"{suite}.{method}"
            if state == "started":
                if name in started:
                    raise ValueError(f"Duplicate test start for {name}")
                started.add(name)
            else:
                if name in outcomes or name not in started:
                    raise ValueError(f"Unexpected result for {name}")
                outcomes[name] = state
        if ("Test Suite 'All tests'" in line or "Test Suite 'Selected tests'" in line) and ("passed at" in line or "failed at" in line):
            completed = True
        if completed and (match := summary.search(line)):
            totals = tuple(int(n or 0) for n in match.groups())
    if not completed or not outcomes or started != outcomes.keys():
        raise ValueError(f"Incomplete XCTest log. Pending tests: {sorted(started - outcomes.keys())[:5]}")
    actual = (len(outcomes), *[sum(s == status for s in outcomes.values()) for status in ("skipped", "failed")])
    if actual != totals:
        raise ValueError(f"Test records {actual} differ from suite totals {totals}")
    return outcomes


def main():
    parser = argparse.ArgumentParser(description="Compare the same TelegramCore XCTest bundle in the four reference configurations.")
    for name in variants:
        parser.add_argument(name, type=Path)
    parser.add_argument("--extra", type=Path, action="append", help="Selected run of tests skipped in every standard configuration")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    runs = {}
    for name in variants:
        path = getattr(args, name)
        with path.open(errors="replace") as stream:
            runs[name] = results(stream)
        print(name, dict(collections.Counter(runs[name].values())))
    names = sorted(set().union(*runs.values()))
    rows = [[name, *(run.get(name, "absent") for run in runs.values())] for name in names]
    columns = list(variants)
    if args.extra:
        extra = {}
        for path in args.extra:
            with path.open(errors="replace") as stream:
                run = results(stream)
            if extra.keys() & run.keys():
                raise ValueError("Duplicate supplemental result")
            extra.update(run)
        if not set(extra) <= {r[0] for r in rows if set(r[1:]) == {"skipped"}}:
            raise ValueError("Supplemental selection includes a test already run")
        columns.append("supplemental")
        for row in rows:
            row.append(extra.get(row[0], ""))
    with args.output.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["test", *columns])
        writer.writerows(rows)
    print(len(rows), "discovered,", sum("passed" not in row[1:] for row in rows), "without a pass")
    if any("failed" in row[1:] or "absent" in row[1:] for row in rows):
        raise SystemExit("Inspect failed or absent tests in the matrix")


if __name__ == "__main__":
    main()
