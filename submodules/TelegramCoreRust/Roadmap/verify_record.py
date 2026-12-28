import csv
import json
from collections import Counter
from pathlib import Path

from check_fixtures import fixture_counts
from measure import base, idle, stress_ids
from verify_current import digest, fingerprint, inputs, modes, require, tracked

root = base / "current"


def read(name):
    with (root / name).open() as stream:
        return list(csv.DictReader(stream))


def tool_hashes():
    return {p.name: digest(p) for p in base.iterdir() if p.suffix in (".rs", ".py", ".swift") or
            p.name in ("witnesses.tsv", "first-failures.json", "current-stress.csv", "freeze.json")}


def verify():
    pinned = {f["path"] for f in tracked()}
    freeze = json.loads((base / "freeze.json").read_text())
    from source_inventory import core
    generated = {str(path.relative_to(core)): digest(path) for path in (core / "Sources").rglob("*.swift")
                 if str(path.relative_to(core)) not in pinned}
    require(freeze["generated"] == generated, "generated Swift inputs changed")
    require(freeze["inputs"] == fingerprint(inputs()), "current inputs differ")
    receipt = json.loads((root / "receipt.json").read_text())
    required = {"evidence.csv", "evidence.fixtures.csv", "debug-summary.csv", "release-summary.csv", "controls.txt",
                "extra.csv", "fixture-faults.csv", "packets.csv", "sweep.csv", "linked-lines.csv", "measurement.json", "simulator.csv", "sparse.json", "rpc.csv",
                "documents.csv", "locations.csv", "focused.json", "state-final.json", "request-counts.csv", "payment.json", "range-profiles.json"}
    require(receipt["tools"] == tool_hashes(), "verification tools or supplemental records changed")
    require(set(receipt["files"]) == required, "receipt inventory changed")
    for name, expected in receipt["files"].items():
        require(digest(root / name) == expected, name)
    from verify_current import range_traps
    ranges = json.loads((root / "range-profiles.json").read_text())
    require(set(ranges) == range_traps, "missing fatal diagnostics")
    for details in ranges.values():
        require(details["raw_bytes"] > 0 and details["counters"] == {"1561": 1, "1562": 1} and
                details["diagnostic"] == "Fatal error: Range requires lowerBound <= upperBound", details)
    measurement = json.loads((root / "measurement.json").read_text())
    require(measurement["schema_sha256"] == digest(base.parents[1] / "TelegramApi/swift_scheme.tl"), "API schema changed")
    simulator = read("simulator.csv")
    require(len({row["test"] for row in simulator}) == len(simulator) == 45, "simulator IDs")
    require(Counter((r["phase"], r["status"]) for r in simulator) == {
        ("discovery", "platform-ignored"): 3, ("1", "ok"): 13, ("2", "ok"): 29}, "simulator outcomes")
    rpc = read("rpc.csv")
    require(len(rpc) == len({(row["trace"], row["batch"], row["index"], row["field"]) for row in rpc}) == 1555, "RPC maps")
    require(sum(int(row["packets"]) for row in rpc) == 4523, "RPC packets")
    ids = {mode: set() for mode in modes}
    stress = {f"stress-{i}": set() for i in range(1, 4)}
    evidence = read("evidence.csv")
    failed = []
    for row in evidence:
        phase = row["phase"]
        key = row["target"] + "/" + row["test"]
        if phase in stress:
            seen = stress[phase]
        elif phase in ("idle", "traps", "ordinary"):
            seen = ids["linked"]
            expected = "idle" if row["test"] == idle else "traps" if "_traps::" in key else "ordinary"
            require(phase == expected, key)
        else:
            seen = ids[phase]
        require(key not in seen, (phase, key))
        seen.add(key)
        if row["status"] != "ok" or not row["assertion_candidates"] or len(row["trace_sha256"]) != 64:
            failed.append((phase, key))
    for mode in modes:
        require(freeze[mode] == fingerprint(sorted(ids[mode])), mode)
        print(mode, len(ids[mode]), "discovered")
    for phase, seen in stress.items():
        require(seen == {"linked/" + name for name in stress_ids()}, phase)
    for mode in ("debug", "release"):
        rows = read(mode + "-summary.csv")
        expected = fixture_counts(mode)
        require(len(rows) == len(expected) and {r["suite"]: int(r["cases"]) for r in rows} == expected, mode)
    faults = read("fixture-faults.csv")
    expected = {(r["linked_replay"], r["ordinal"], r["id"]) for r in read("evidence.fixtures.csv") if r["linked_replay"]}
    expected |= {(test, "0", "") for test, _, _ in expected}
    require(len(faults) == len(expected) and {(r["test"], r["ordinal"], r["id"]) for r in faults} == expected, "fixture IDs")
    for row in faults:
        require((row["result"], row["exit"]) == (("unchanged", "0") if row["ordinal"] == "0" else ("rejected", "101")), row)
    locations = read("locations.csv")
    require(len({(r["source"], r["current_line"]) for r in locations}) == len(locations), "duplicate locations")
    require(sum(row["kind"] != "new-miss" for row in locations) == 2072, "missing historical coordinates")
    require(sum(row["macos_combined"] == "miss" for row in locations) == measurement["combined"]["summary"]["uncovered"], "incomplete misses")
    extra = json.loads((root / "focused.json").read_text())
    state = json.loads((root / "state-final.json").read_text())
    require(len(extra) == 3 and all(row["exit"] == 0 and row["trace"] for row in extra.values()), "focused checks")
    require("3 passed; 0 failed; 0 ignored;" in state["rust"], "state probes")
    points = set()
    for item in [*extra.values(), state["reporter"], state["clear"], state["delete"]]:
        for line, count in item["counters"].items():
            require(0 < count < 1 << 63, (item["source"], line))
            points.add((item["source"], line))
    require(points == {(r["source"], r["current_line"]) for r in locations if r["kind"] == "new-miss"}, "new miss diagnostics")
    print("separate diagnostics", len(points), "new locations")
    packets = read("packets.csv")
    require(len(packets) == len({r["packet"] for r in packets}) == 521, "packet count")
    probes = read("sweep.csv")
    require(len(probes) == len(ids["linked"]) and {r["target"] + "/" + r["test"] for r in probes} == ids["linked"], "sweep IDs")
    executed = {r["test"]: r for r in evidence if r["phase"] == "ordinary" and r["target"] == "linked"}
    reviewed = read("documents.csv")
    require(len({r["row"] for r in reviewed}) == 291, "document inventory")
    links = [r for r in reviewed if r["test"]]
    require(len(links) == 9 and {int(r["line"]) for r in links} == set(range(9, 15)), "confirmed findings")
    for row in links:
        test = executed[row["test"]]
        require(test["status"] == "ok" and row["trace_sha256"] == test["trace_sha256"] and
                set(row["assertions"].split()) <= set(test["assertion_candidates"].split()), row)
    counts = read("request-counts.csv")
    survivors = {r["test"].replace("::", ".") for r in probes if r["perturbation"] == "survived"}
    require(len(counts) == len({(r["trace"], r["ordinal"]) for r in counts}) == 59, "request scenarios")
    require(len({r["trace"] for r in counts}) == 48 and all(r["trace"] in survivors for r in counts), "request controls")
    require(sum(int(r["methods"]) for r in counts) == 517, "extra request challenges")
    print("execution failures", failed)
    print("sensitivity", dict(Counter(r["perturbation"] or r["replay"] for r in probes)))
    print("packet reviews", dict(Counter(r["behavior"] for r in packets)))
    print("diagnostic-only measurement", measurement["diagnostic_only"])
    require(not failed and not measurement["diagnostic_only"], "failed, ignored or missing evidence")
    require(all(r["behavior"] == "reviewed" for r in packets) and all(r["perturbation"] == "assertion rejected" for r in probes),
            "Behavioral sign-off blocked by open packet reviews and sensitivity checks")


if __name__ == "__main__":
    verify()
