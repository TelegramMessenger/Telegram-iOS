import argparse
import csv
import hashlib
import json
from pathlib import Path

base = Path(__file__).resolve().parent


def intervals(ranges):
    return " ".join(str(a) if a == b else f"{a}-{b}" for a, b in ranges)


def rows(reference, combined):
    with (base / "files.csv").open() as stream:
        inventory = {r["path"].removeprefix("Sources/"): r for r in csv.DictReader(stream)
                     if r["lane"] == "contract"}
    for report in (reference, combined):
        if (set(report["files"]) | set(report["omitted"])) != set(inventory):
            raise ValueError("Coverage and roadmap inventories differ")
    for name, item in inventory.items():
        source = base.parents[1] / "TelegramCore" / item["path"]
        if hashlib.sha256(source.read_bytes()).hexdigest() != item["sha256"]:
            raise ValueError("Source revision changed: " + name)
        before = reference["files"].get(name, {})
        merged = combined["files"].get(name, {})
        total = merged.get("instrumented", 0)
        if not total:
            yield [item["packet"], name, "omitted", "", "", "", "", ""]
            continue
        original = before.get("covered", 0)
        covered = merged["covered"]
        if original > covered or before.get("instrumented", 0) > total:
            raise ValueError("Expected a union for " + name)
        status = "no hits" if not covered else "partial" if covered < total else "all lines"
        yield [item["packet"], name, status, total, original, covered - original, total - covered,
               intervals(merged["uncovered_ranges"])]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("baseline", type=Path, nargs="?")
    parser.add_argument("--rust-only", action="store_true")
    parser.add_argument("union", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.rust_only == (args.baseline is not None):
        parser.error("Provide a baseline or --rust-only")
    profile = json.loads(args.union.read_text())
    if args.rust_only:
        reference = {"files": {}, "omitted": list(profile["files"]) + list(profile["omitted"])}
    else:
        reference = json.loads(args.baseline.read_text())
    data = list(rows(reference, profile))
    with args.output.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        if args.rust_only:
            writer.writerow(["packet", "source", "status", "lines", "rust_hits", "remaining", "missing_ranges"])
            writer.writerows(row[:4] + row[5:] for row in data)
        else:
            writer.writerow(["packet", "source", "status", "lines", "baseline_hits", "new_hits", "remaining", "missing_ranges"])
            writer.writerows(data)


if __name__ == "__main__":
    main()
