import argparse
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path

from reconcile import expand
from verify_current import base, catalog_hash, digest, require
from source_inventory import tracked


def report(root, output):
    files = tracked()
    packets = defaultdict(list)
    for entry in files:
        packets[entry["packet"]].append(entry)
    require(digest(root / "catalog.csv") == catalog_hash, "source catalog")
    with (root / "catalog.csv").open() as stream:
        candidates = Counter()
        review = Counter()
        for row in csv.DictReader(stream):
            key = row["packet"]
            candidates[key] += 1
            if row["kind"] in ("public", "open"):
                review[key, "api"] += 1
            if row["kind"] in ("#if", "#elseif", "#else"):
                review[key, "platform"] += 1
            if row["kind"] == "guard_stmt" and row["obligation"] == "exit":
                review[key, "guard"] += 1
            if row["kind"] in ("return_stmt", "throw_stmt", "destructor_decl"):
                review[key, row["kind"]] += 1
    with (base / "current-gaps.csv").open() as stream:
        history = list(csv.DictReader(stream))
    with (root / "combined.csv").open() as stream:
        measured = list(csv.DictReader(stream))
    with (base / "outcomes.tsv").open() as stream:
        outcomes = list(csv.DictReader(stream, delimiter="\t"))
    with (root / "combined.json").open() as stream:
        summary = json.load(stream)["summary"]
    grouped = defaultdict(list)
    historical = defaultdict(set)
    missing = defaultdict(set)
    for row in history:
        if row["kind"] == "historical-miss":
            historical[row["packet"]].add((row["source"], int(row["current_line"])))
    expected = {(row["packet"], row["path"][8:]) for row in files if row["lane"] == "contract"}
    require(len(measured) == len(expected) and {(row["packet"], row["source"]) for row in measured} == expected, "missing source")
    for row in measured:
        key = row["packet"]
        grouped[key].append(row)
        lines = list(expand(row["missing_ranges"]))
        require(len(set(lines)) == len(lines) == int(row["remaining"] or 0), row)
        require(int(row["rust_hits"] or 0) + len(lines) == int(row["lines"] or 0), row)
        missing[key].update((row["source"], line) for line in lines)
    require(sum(len(v) for v in historical.values()) == 2063, "historical count")
    require(sum(len(v) for v in missing.values()) == summary["uncovered"], "miss count")
    require(sum(int(row["lines"] or 0) for row in measured) == summary["instrumented"], "line count")
    with output.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["packet", "lane", "files", "review_rows", "instrumented", "line_hits", "omitted",
                         "historical_misses", "still_missing", "new_missing", "reviewed_tests", "behavior", "visibility_tokens", "conditional_prompts", "guard_exits", "returns", "throws", "destructors"])
        for key, entries in sorted(packets.items()):
            names = {entry["path"] for entry in entries}
            tests = sorted(row["test"] for row in outcomes if "Sources/" + row["source"] in names)
            values = []
            if key in grouped:
                values = [sum(int(row[field] or 0) for row in grouped[key]) for field in ["lines", "rust_hits"]]
                values.extend([sum(row["status"] == "omitted" for row in grouped[key]), len(historical[key]),
                               len(historical[key] & missing[key]), len(missing[key] - historical[key])])
            writer.writerow([key, entries[0]["lane"], len(entries), candidates[key], *(values or [""] * 6),
                             " ".join(tests), "unreviewed" if not tests else "partial",
                             *(review[key, kind] for kind in ("api", "platform", "guard", "return_stmt", "throw_stmt", "destructor_decl"))])
    print(summary)
    print(len(packets), "packets,", sum(len(missing[k] - historical[k]) for k in missing), "new missing locations")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    report(args.root, args.output)
