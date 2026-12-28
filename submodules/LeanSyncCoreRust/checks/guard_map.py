import argparse
from collections import Counter
import csv
import io
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit

directory = audit.root / "checks/guards"
evidence = audit.root / "guard-evidence.tsv"
summary = audit.root / "guard-counts.tsv"


def statements(data):
    files = {}
    result = {}
    for key, start in data["guards"].items():
        path, number = key.rsplit(":", 1)
        if path not in files:
            files[path] = (audit.source / path).read_text().splitlines()
        lines = files[path]
        i = int(number)
        audit.require(lines[i - 1] == start and start.startswith("#guard"), key)
        expr = [start]
        for line in lines[i:]:
            if not line.startswith((" ", "\t")) or not line.strip():
                break
            expr.append(line.strip())
        result[key] = " ".join(expr)
    audit.require(len(result) == 1830 and len(files) == 42, "Source guard inventory drift")
    return result


def mappings(data):
    rows = {}
    for path in sorted(directory.glob("*.tsv")):
        for index, line in enumerate(path.read_text().splitlines(), 1):
            columns = line.split("\t")
            ref = f"{path.relative_to(audit.root)}:{index}"
            audit.require(len(columns) == 5 and all(c.strip() for c in columns), ref)
            name, number, test, fixture, outcome = columns
            key = f"{name}:{number}"
            audit.require(key in data["guards"] and key not in rows, f"Unknown or duplicate guard {key}")
            audit.require(test in data["tests"] and test.startswith("guard_"), f"Unregistered test {test}")
            audit.require(outcome.strip().lower() not in {"true", "ok", "passed", "success", "guard"},
                          f"Missing independent outcome {key}")
            rows[key] = (ref, test, fixture, outcome)
    return rows


def reached(traces, test, fragment):
    target = test.split("::")[0]
    path = f"tests/{target}.rs"
    source = (audit.root / path).read_text().splitlines()
    count = 0
    for location, hits in traces.get(test, {}).items():
        file, line, column = location.rsplit(":", 2)
        if file != path:
            continue
        start = int(line) - 1
        call = source[start][int(column) - 1:] + " " + " ".join(source[start + 1:start + 3])
        if fragment in " ".join(call.split()).split(";", 1)[0]:
            count += hits
    return count


def check_batches(rows, traces):
    batches = {
        "guard_slots::reads_sessions": ("frames.len(), 62", 300),
        "guard_slots::refs_sessions": ("frames.len(), 62", 300),
        "guard_lists::chat_sessions": ("rows.len(), 62", 300),
        "guard_lists::topic_sessions": ("rows.len(), 62", 300),
        "guard_world::source_world_seeds_cover_every_move_and_converge_within_the_bound":
            ("kind == 13", 18000),
        "guard_world::source_counter_seeds_preserve_invariants_and_report_exact_keys":
            ("quiet,", 300),
        "guard_out::out_sessions": ("rows.len(), 202", 300),
        "guard_sync::moves_taken": ("events.len(), steps", 1),
        "guard_sync::initial_runs": ("events.len(), steps", 20),
        "guard_sync::fresh_and_overtake": ("events.len(), steps", 15),
        "guard_sync::history_runs": ("events.len(), steps", 5),
        "guard_historyextra::seeded_history_sessions_from_unopened_views": ("boundaries, steps + 1", 60),
        "guard_historyextra::seeded_history_sessions_from_all_open_views": ("boundaries, steps + 1", 30),
        "guard_historyextra::seeded_history_sessions_from_filled_chats": ("boundaries, steps + 1", 30),
        "guard_historyextra::seeded_history_sessions_from_empty_channel": ("boundaries, steps + 1", 60),
        "guard_rank::priority_world_seeded_routing": ('array(&observed["frames"]).len(), 200', 40),
        "guard_rank::refresh_world_seeded_sessions": ("frames.len(), steps", 400),
        "guard_rank::refresh_world_seeded_stall_sessions": ("frames.len(), steps", 130),
    }
    tests = {test for _, test, _, _ in rows.values()}
    for test in tests:
        if test.startswith("guard_equiv::"):
            batches[test] = ("map.agrees(&row[3], &row[4])", 4000)
    for test, (marker, expected) in batches.items():
        audit.require(test in tests, f"Missing seeded guard mapping for {test}")
        actual = reached(traces, test, marker)
        audit.require(actual == expected, f"{test} checked {actual} expected {expected} at {marker}")


def generate(data, traces):
    guards = statements(data)
    rows = mappings(data)
    expected = Counter(test for _, test, fixture, _ in rows.values()
                       if test.startswith(("guard_index::", "guard_steps::")) or fixture.startswith("Case::new(")
                       or test.startswith("guard_one::") and fixture.startswith("case("))
    for test, total in expected.items():
        target = test.split("::")[0]
        marker = "matches, expected_count," if target == "guard_steps" else "matches, 1,"
        calls = reached(traces, test, marker)
        audit.require(calls >= total, f"Only {calls} registered case checks in {test}, expected at least {total}")
    check_batches(rows, traces)
    output = io.StringIO()
    table = csv.writer(output, delimiter="\t", lineterminator="\n")
    table.writerow(["source", "line", "guard", "status", "mapping", "rust_test", "input_or_fixture",
                    "expected", "executed_test_sites_and_counts"])
    totals = Counter()
    mapped = Counter()
    for key in sorted(guards, key=lambda k: (k.split(":")[0], int(k.split(":")[1]))):
        path, number = key.rsplit(":", 1)
        totals[path] += 1
        if key not in rows:
            table.writerow([path, number, guards[key], "unmapped", "", "", "", "", ""])
            continue
        ref, test, fixture, outcome = rows[key]
        target = test.split("::")[0]
        sites = {loc: count for loc, count in traces.get(test, {}).items()
                 if loc.startswith(f"tests/{target}.rs:") and count > 0}
        audit.require(sites, f"No executed local assertion for {key}")
        if target == "guard_sync":
            common = {loc: count for loc, count in traces[test].items()
                      if loc.startswith("tests/common/sync_checks.rs:") and count > 0}
            if test != "guard_sync::moves_taken":
                audit.require(common, f"Missing sync invariant checks in {test}")
            sites.update(common)
        mapped[path] += 1
        table.writerow([path, number, guards[key], "mapped", ref, test, fixture, outcome,
                        " ".join(f"{loc}={n}" for loc, n in sorted(sites.items()))])
    counts = io.StringIO()
    writer = csv.writer(counts, delimiter="\t", lineterminator="\n")
    writer.writerow(["source", "guards", "mapped", "unmapped"])
    for name in sorted(totals):
        writer.writerow([name, totals[name], mapped[name], totals[name] - mapped[name]])
    return output.getvalue(), counts.getvalue(), len(guards) - len(rows)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args()
    data = audit.snapshot()
    audit.require(json.loads(audit.register.read_text()) == data, "Stale register")
    report = json.loads(audit.evidence.read_text())
    audit.validate(data, report)
    table, counts, missing = generate(data, report["traces"])
    for path, text in [(evidence, table), (summary, counts)]:
        if args.record:
            path.write_text(text)
        audit.require(path.read_text() == text, f"Missing, stale or changed evidence in {path.name}")
    print(len(data["guards"]) - missing, "mapped guards,", missing, "unmapped")
    if args.strict:
        audit.require(not missing, f"{missing} source guards lack independent Rust evidence")


if __name__ == "__main__":
    main()
