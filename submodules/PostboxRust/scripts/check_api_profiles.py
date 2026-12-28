import csv
import json
import hashlib
import os
import re
import subprocess
import sys
import tempfile
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

folder, probe = (Path(s).resolve() for s in sys.argv[1:])
root = Path(__file__).resolve().parents[2] / "Postbox"
by_case = defaultdict(list)
with open("resources/api_evidence.csv") as stream:
    for row in csv.DictReader(stream):
        if row["rust_case"]:
            by_case[row["rust_case"]].append(row)
ids = defaultdict(set)
checksums = {}
with open("resources/corpus.csv") as stream:
    for row in csv.DictReader(stream):
        checksums[row["test"]] = row["sha256"]
        for case in row["cases"].split("|"):
            ids[case].add(row["test"])
inputs = defaultdict(list)
for profile in folder.glob("*.profraw"):
    marker = folder / (profile.name.split("-")[0] + ".completed")
    content = marker.read_text()
    if content.startswith('"'):
        case = json.loads(content.rsplit(":", 1)[0])
        if len(ids[case]) == 1:
            inputs[next(iter(ids[case]))].append(profile)


def isolated(case, temp):
    directory = Path(temp)
    env = dict(os.environ, POSTBOX_PROFILES=temp, POSTBOX_EXPORT=temp, POSTBOX_SWIFT=str(probe.resolve()),
               POSTBOX_BACKEND="swift", CARGO_NET_OFFLINE="true")
    subprocess.run(["cargo", "test", "--locked", "--test", "conformance", "--", "--exact",
                    case.replace(".", "::")], env=env, check=True, stdout=sys.stderr)
    trace = (directory / f"{case}.jsonl").read_bytes()
    profiles = list(directory.glob("*.profraw"))
    completed = {p.stem for p in directory.glob("*.completed")}
    if (hashlib.sha256(trace).hexdigest() != checksums[case] or not profiles or
            len(profiles) != len(completed) or {p.name.split("-")[0] for p in profiles} != completed):
        sys.exit(f"Incomplete or stale isolated profiles for {case}")
    return profiles


def counter_for(row, counters):
    path = (root / row["file"]).resolve()
    if (path, row["line"]) in counters:
        return "executed" if counters[path, row["line"]] else "zero"
    lines = path.read_text().splitlines()
    start = int(row["line"]) - 1
    brace = next((i for i in range(start, len(lines)) if "{" in lines[i]), None)
    if brace is None:
        return "no declaration counter"
    entries = [brace]
    if lines[brace + 1].strip() in ("get {", "didSet {"):
        entries.append(brace + 1)
        for i in range(brace + 2, len(lines)):
            if lines[i].startswith(" " * (len(lines[start]) - len(lines[start].lstrip())) + "}"):
                break
            if lines[i].strip() == "set {":
                entries.append(i)
                break
    hits = [counters[path, str(i + 1)] for i in entries if (path, str(i + 1)) in counters]
    if not hits:
        return "no declaration counter"
    return "body executed" if any(hits) else "zero"


def inspect(case):
    rows = by_case[case]
    paths = sorted({(root / r["file"]).resolve() for r in rows})
    with tempfile.TemporaryDirectory(dir=folder) as temp:
        raw = inputs[case]
        if not raw:
            if not any(case in group and len(group) > 1 for group in ids.values()):
                sys.exit(f"Missing profile for {case}")
            raw = isolated(case, temp)
        profile = Path(temp) / "case.profdata"
        subprocess.run(["xcrun", "llvm-profdata", "merge", "-sparse", *raw, "-o", profile], check=True)
        report = subprocess.check_output(["xcrun", "llvm-cov", "show", probe, "-instr-profile", profile,
            "-show-instantiations=false", "-show-line-counts", "-use-color=false", *paths], text=True)
    counters = {}
    path = paths[0] if len(paths) == 1 else None
    for line in report.splitlines():
        if line.startswith("/") and line.endswith(".swift:"):
            path = Path(line[:-1]).resolve()
        elif match := re.match(r"^\s*(\d+)\|\s*([^| ]+)\|", line):
            number, value = match.groups()
            key = path, number
            counters[key] = counters.get(key, False) or value != "0"
    return [(r, counter_for(r, counters)) for r in rows]


with ThreadPoolExecutor(max_workers=3) as pool:
    results = [pair for group in pool.map(inspect, sorted(by_case)) for pair in group]
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(["file", "line", "symbol", "rust_case", "declaration_counter"])
for row, outcome in results:
    writer.writerow([row[k] for k in ("file", "line", "symbol", "rust_case")] + [outcome])
if any(outcome not in ("executed", "body executed") for row, outcome in results):
    sys.exit("Review declarations whose named cases lack execution evidence.")
