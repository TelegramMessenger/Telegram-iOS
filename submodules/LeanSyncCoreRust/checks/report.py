import argparse
import csv
import io
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit


def rows(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def module_report(data, traces, compiled, isolated):
    definitions = rows(compiled)
    witnesses = rows(isolated)
    names = {key for key, value in data["declarations"].items() if value.startswith("def ")}
    seen = {row["module"] + ":" + row["lean_line"] for row in definitions}
    audit.require(seen == names and len(definitions) == len(names), "Missing or duplicate Lean definition")
    audit.require(sorted(r["module"] for r in witnesses) == sorted(data["open"]), "Missing module profile")
    output = io.StringIO()
    writer = csv.writer(output, lineterminator="\n")
    writer.writerow(["module", "definitions", "rust_test", "executed_assertion_sites", "non_initializer_hits",
                     "open_scope"])
    for row in witnesses:
        module = row["module"]
        test, gap = data["open"][module]
        audit.require(test == row["rust_target"] + "::" + row["test_identifier"], module)
        audit.require(int(row["non_initializer_functions"]) > 0 and row["example"], module)
        count = sum(d["module"] == module for d in definitions)
        sites = " ".join(sorted(traces[test]))
        writer.writerow([module, count, test, sites, row["non_initializer_functions"], gap])
    return output.getvalue()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    data = audit.snapshot()
    audit.require(data == json.loads(audit.register.read_text()), "Stale register")
    report = json.loads(audit.evidence.read_text())
    audit.validate(data, report)
    with (audit.root / "outcomes.tsv").open() as stream:
        outcomes = list(csv.DictReader(stream, delimiter="\t"))
    for row in outcomes:
        audit.require(report["traces"].get(row["rust test"]), str(row))
    generated = ["coverage.csv", "source-definitions.csv", "witnesses.csv"]
    if args.record:
        for file in generated:
            (audit.root / file).write_bytes((audit.native / file).read_bytes())
    content = module_report(data, report["traces"], audit.root / "source-definitions.csv", audit.root / "witnesses.csv")
    path = audit.root / "module-evidence.csv"
    if args.record:
        path.write_text(content)
    audit.require(path.read_text() == content, "Module evidence drift")
    summary = rows(audit.root / "coverage.csv")
    audit.require(sorted(r["module"] for r in summary) == sorted(data["open"]), "Generated module drift")
    print(len(summary), "module witnesses,", len(outcomes), "bounded outcomes")
    for metric in ["functions", "lines", "branches", "regions"]:
        print(metric, *(sum(int(r[metric + "_" + key]) for r in summary) for key in ("hit", "total")))


if __name__ == "__main__":
    main()
