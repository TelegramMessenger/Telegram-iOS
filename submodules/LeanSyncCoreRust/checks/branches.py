import argparse
import collections
import csv
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit
from audit import require

baseline = audit.root / "checks/branch-baseline.tsv"
geometry = audit.root / "checks/branch-geometry.tsv"
evidence = audit.root / "branch-evidence.tsv"
ir = audit.reference / ".lake/build/ir"


def table(path, sep="\t"):
    with path.open() as f:
        return list(csv.DictReader(f, delimiter=sep))


def key(row):
    return row["module"], int(row["line"]), int(row["column"]), row["missing"]


def native_map(modules, profile):
    library = audit.native / ("libSyncCore.dylib" if sys.platform == "darwin" else "libSyncCore.so")
    names = {ir / Path(module).with_suffix(".c"): module for module in modules}
    exe = ["xcrun", "--no-cache", "llvm-cov"] if sys.platform == "darwin" else ["llvm-cov"]
    output = subprocess.check_output([*exe, "export", library, "-instr-profile", profile, "-skip-expansions", *sorted(names)])
    report, = json.loads(output)["data"]
    results = {}
    descriptions = {}
    for file in report["files"]:
        path = Path(file["filename"])
        module = names[path]
        require(module not in descriptions, module)
        lines = path.read_text().splitlines()
        pairs = []
        for line, column, end_line, end_column, yes, no, *_ in file["branches"]:
            pairs.append((line, column, end_line, end_column))
            for side, count in (("true", yes), ("false", no)):
                idx = (module, line, column, side)
                require(idx not in results and type(count) == int and count >= 0, str(idx))
                results[idx] = count, lines[line - 1].strip()
        shape = hashlib.sha256(json.dumps(sorted(pairs)).encode()).hexdigest()
        descriptions[module] = [module, audit.digest(path), shape, str(len(pairs) * 2)]
    require(descriptions.keys() == set(modules) and len(results) == report["totals"]["branches"]["count"] == 15814, "LLVM geometry differs")
    require(sum(bool(v[0]) for v in results.values()) == report["totals"]["branches"]["covered"], "LLVM hit count differs")
    return descriptions, results


def validate(data, rows, structure, current, totals, observed=None):
    require(len(rows) == len({key(r) for r in rows}) == 945, "Missing or duplicate baseline outcomes")
    require(len(structure) == len(totals) == 62 and {r["module"] for r in totals} == set(structure) == set(data["open"]), "Module drift")
    require(len(current) == len(rows), "Incomplete branch evidence")
    before = collections.Counter()
    gained = collections.Counter()
    for row, outcome in zip(rows, current):
        idx = key(row)
        module, line, column, side = idx
        require(side in ("true", "false") and line > 0 and column > 0, str(idx))
        require(row["kind"] and row["evidence"] and row["condition"] and row["symbol"], str(idx))
        if row["owner_line"]:
            require(module + ":" + row["owner_line"] in data["declarations"], str(idx))
        require(list(idx) == [outcome["module"], int(outcome["line"]), int(outcome["column"]), outcome["missing"]], str(idx))
        require(outcome["status"] == ("observed" if row["isolated_test"] else "open"), str(idx))
        if row["isolated_test"]:
            require(row["isolated_test"] in data["tests"], str(idx))
        before[module] += 1
        gained[module] += outcome["status"] == "observed"
        if observed is not None:
            count, condition = observed[idx]
            require(condition == row["condition"] and bool(count) == (outcome["status"] == "observed"), str(idx))
    if observed is not None:
        require({k for k, v in observed.items() if not v[0]} == {key(r) for r in current if r["status"] == "open"}, "Unregistered misses or regressions")
    for row in totals:
        m = row["module"]
        n = int(row["branches_total"])
        require(int(structure[m]["outcomes"]) == n and n - before[m] + gained[m] == int(row["branches_hit"]), m)
    require(sum(int(r["branches_total"]) for r in totals) == 15814, "Changed denominator")
    print(sum(gained.values()), "newly observed,", len(rows) - sum(gained.values()), "still open, of 945 original misses")
    print(collections.Counter(r["kind"] for r, c in zip(rows, current) if c["status"] == "open"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--fresh", action="store_true")
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    data = audit.snapshot()
    require(data == json.loads(audit.register.read_text()), "Stale inputs")
    report = json.loads(audit.evidence.read_text())
    audit.validate(data, report)
    outcomes = table(audit.root / "checks/branch-cases.tsv")
    defs = {(d["module"], d["definition"], d["lean_line"]) for d in table(audit.root / "source-definitions.csv", ",")}
    require({r["rust_test"] for r in outcomes} == {t for t in data["tests"] if t.startswith("branch_")}, "Unmapped branch test")
    for case in outcomes:
        require(all(case.values()) and (case["module"], case["definition"], case["lean_line"]) in defs, str(case))
        require(any(path.startswith("tests/" + case["rust_test"].split("::")[0] + ".rs:") for path in
                    report["traces"][case["rust_test"]]), str(case))
    rows = table(baseline)
    structure = {r["module"]: r for r in table(geometry)}
    totals = table(audit.root / "coverage.csv", ",")
    observed = None
    if args.fresh or args.record:
        compiled = json.loads((audit.results_dir / "compiled.json").read_text())
        require(compiled == json.loads((audit.results_dir / "interpreter.json").read_text())
                == {k: report[k] for k in ("traces", "register")}, "Mismatched sweeps")
        desc, observed = native_map(data["open"], audit.native / "generated.profdata")
        require(desc == {k: list(v.values()) for k, v in structure.items()}, "Stale generated C or branch coordinates")
        current = [{"module": r["module"], "line": r["line"], "column": r["column"], "missing": r["missing"],
                    "status": "observed" if observed[key(r)][0] else "open"} for r in rows]
    else:
        current = table(evidence)
    validate(data, rows, structure, current, totals, observed)
    output = io.StringIO()
    writer = csv.DictWriter(output, fieldnames=["module", "line", "column", "missing", "status"], delimiter="\t", lineterminator="\n")
    writer.writeheader()
    writer.writerows(current)
    if args.record:
        evidence.write_text(output.getvalue())
    require(evidence.read_text() == output.getvalue(), "Stale branch evidence")


if __name__ == "__main__":
    main()
