import csv
import json
from pathlib import Path

base = Path(__file__).resolve().parent
lean = base.parents[1] / "LeanSyncCoreRust"


def rows(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def totals(records, inventory, key, hits, lines, denominator):
    if len(records) != len(inventory) or {row[key] for row in records} != inventory:
        raise ValueError(f"{key} inventory changed or contains duplicate rows")
    covered = total = omitted = 0
    for row in records:
        if key == "source" and row["status"] == "omitted":
            if row[hits] or row[lines] or row["remaining"]:
                raise ValueError(row[key])
            omitted += 1
            continue
        count, size = int(row[hits]), int(row[lines])
        if not 0 <= count <= size or size <= 0:
            raise ValueError(row[key])
        if key == "source" and int(row["remaining"]) != size - count:
            raise ValueError(row[key])
        covered += count
        total += size
    if total != denominator:
        raise ValueError(f"{key} denominator changed from {denominator} to {total}")
    return covered, total, omitted


def main():
    swift = {r["path"].removeprefix("Sources/") for r in rows(base / "files.csv")
             if r["lane"] == "contract"}
    modules = {p for p in json.loads((lean / "sources.json").read_text())
               if p.startswith("SyncCore/") and p.endswith(".lean") and "Tests" not in Path(p).parts}
    s, st, omitted = totals(rows(base / "rust-gaps.csv"), swift, "source", "rust_hits", "lines", 203597)
    l, lt, _ = totals(rows(lean / "coverage.csv"), modules, "module", "lines_hit", "lines_total", 227927)
    for label, hits, count in [("Overall progress", s + l, st + lt),
                               ("TelegramCore", s, st), ("Lean generated C", l, lt)]:
        print(f"{label}: {hits / count:.2%} ({hits:,}/{count:,})")
    print(f"Uninstrumented Swift files: {omitted}")


if __name__ == "__main__":
    main()
