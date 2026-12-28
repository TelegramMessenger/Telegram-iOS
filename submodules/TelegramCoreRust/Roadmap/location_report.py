from collections import Counter
import csv
import json
from pathlib import Path
import sys

from source_inventory import base, core
from verify_current import require

sys.path.insert(0, str(base.parent))
from coverage_report import inventory, read_lcov


def load(path, files):
    groups = {"files": {}, "unknown": {}, "generated": {}}
    read_lcov(path, groups, core / "Sources", files, [])
    return groups["files"]


def result(files, source, line):
    if not files.get(source):
        return "omitted"
    if not line:
        return "instrumented file"
    if line not in files[source]:
        return "no counter"
    return "hit" if files[source][line] else "miss"


def compare(root, parent, destination):
    mode, files = inventory(core / "Sources")
    require(mode == "git" and len(files) == 865, "unexpected Swift sources")
    ordinary = load(root / "ordinary.lcov", files)
    traps = load(root / "traps.lcov", files)
    simulator = load(parent / "ios.lcov", files)
    maps = [ordinary, traps, simulator]
    summary = json.loads((root / "combined.json").read_text())["summary"]
    counts = Counter()
    by_file = {}
    with (base / "current-gaps.csv").open() as stream:
        history = list(csv.DictReader(stream))
    for row in history:
        by_file[row["source"], int(row["current_line"] or 0)] = row
    require(len(history) == len(by_file) == 2072, "history collision")
    for source in files:
        for line in ordinary.get(source, {}).keys() | traps.get(source, {}).keys():
            if not ordinary.get(source, {}).get(line) and not traps.get(source, {}).get(line):
                by_file.setdefault((source, line), {})
    with (root / "combined.csv").open() as stream:
        packets = {row["source"]: row["packet"] for row in csv.DictReader(stream)}
    with destination.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["packet", "source", "current_line", "historical_line", "kind", "historical_disposition",
                         "ordinary_with_idle", "trap", "macos_combined", "simulator", "behavior_review"])
        for (source, line), row in sorted(by_file.items()):
            a, b, c = [result(group, source, line) for group in maps]
            combined = next(status for status in ("hit", "miss", "no counter", "instrumented file", "omitted") if status in (a, b))
            kind = row.get("kind", "new-miss")
            counts[kind, combined] += 1
            writer.writerow([packets[source], source, line or "", row.get("historical_line", ""), kind,
                             row.get("disposition", ""), a, b, combined, c, row.get("unresolved", "needs source and assertion review")])
    require(sum(v for (_, state), v in counts.items() if state == "miss") == summary["uncovered"], "line comparison")
    print("Historical coordinates", counts)


if __name__ == "__main__":
    compare(*(Path(arg) for arg in sys.argv[1:]))
