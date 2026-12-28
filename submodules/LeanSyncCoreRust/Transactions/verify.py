import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
root = here.parent
work = root / ".build"
core = root.parent / "TelegramCore"
postbox = root.parent / "Postbox"
support = root.parent / "PostboxRust/TestSupport"
evidence = here / "receipts.json"
records = here / "observations.jsonl"
register = here / "register.json"
binary = work / "linked/debug/PostboxProbe"
faults = {"commit": "a_gap_requires", "order": "disjoint_thread_closes", "reopen": "same_id_conflicts",
          "rehole": "confirmation_deletes", "ghost": "received_tail_deletion"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(files):
    h = hashlib.sha256()
    for f in sorted(files):
        h.update(os.path.relpath(f, root).encode() + b"\0")
        h.update(hashlib.sha256(f.read_bytes()).digest())
    return h.hexdigest()


def snapshot():
    with (root / "behavior.csv").open() as source:
        scopes = {r["module"][9:-5]: r["unverified_scope"] for r in csv.DictReader(source)
                  if r["module"].startswith(("SyncCore/Index/", "SyncCore/Writes/"))}
    cases = {}
    for line in (here / "scopes.tsv").read_text().splitlines():
        name, modules = line.split("\t")
        require(name not in cases and modules, name)
        cases[name] = modules.split()
    tests = [f.stem + "::" + name for f in (here / "tests").glob("*.rs")
             for name in re.findall(r"#\[test\]\s+fn (\w+)\(", f.read_text())]
    require(sorted(cases) == sorted(tests), "Unregistered transaction test")
    require(len(scopes) == 12 and set(scopes) == {s for ids in cases.values() for s in ids}, "Missing scope")
    sources = [root / "behavior.csv", support / "Package.swift", support / "adapter/Index.swift",
               support / "adapter/main.swift", core / "Package.swift", postbox / "Package.swift",
               core / "SyncCore/Package.swift"]
    for directory in [core / "Sources", postbox / "Sources", core / "SyncCore/SyncCore",
                      core / "SyncCore/SwiftPMGenerated"]:
        sources.extend(f for f in directory.rglob("*") if f.suffix in {".swift", ".lean", ".h", ".c"})
    harness = [f for pattern in ("*.py", "Cargo.*", "tests/**/*.rs", "adapter/*.swift", "scopes.tsv")
               for f in here.glob(pattern)]
    return dict(scopes=scopes, cases=cases, sources=digest(sources), harness=digest(harness))


def check_codegen():
    ir = work / "reference/.lake/build/ir"
    files = list((ir / "SyncCore").rglob("*.c"))
    require(len(files) == 62, "Prepare the pinned Lake reference with checks/reproduce.py first")
    for f in files:
        target = core / "SyncCore/SwiftPMGenerated/src" / ".".join(f.relative_to(ir).parts)
        converted = f.read_text().replace("lp_SyncCore_", "l_").replace(
            "initialize_SyncCore_SyncCore_", "initialize_SyncCore_").replace(
            "initialize_Init(", "lean_sync_core_stdlib_init(")
        require(converted == target.read_text(), str(target))
    for f in [core / "Sources/State/Core/SwiftPMGenerated/SyncCoreBindings.swift",
              postbox / "Sources/SwiftPMGenerated/SyncIndexBindings.swift"]:
        require(f.read_bytes() == (work / "coverage/bin/arc-build" / f.name).read_bytes(), str(f))


def save(path, data):
    path.write_text(json.dumps(data, sort_keys=True, indent=1) + "\n")


def review(data, report, observations):
    require(set(observations) == set(data["cases"]), "Missing test observations")
    require(report["register"] == digest([register]), "Stale receipts")
    require(set(report["cases"]) == set(data["cases"]), "Missing test receipts")
    require(report["controls"] == faults, "Missing negative control")
    totals = dict(stores=0, reopens=0, transactions=0, rules=0)
    for name, row in report["cases"].items():
        require(row == summarize(observations[name], name), "Incorrect receipt for " + name)
        require(row["result"] == "ok" and re.fullmatch("[0-9a-f]{64}", row["trace"]), name)
        require(row["stores"] > 0 and row["transactions"] >= row["stores"] + row["reopens"]
                and row["rules"] > 0 and row["reopens"] > 0, name)
        for k in totals:
            totals[k] += row[k]
    print(len(data["cases"]), "tests,", len(data["scopes"]), "scopes,", len(faults), "controls,", totals)


def summarize(observations, path):
    stores = {}
    traces = []
    actions = rules = 0
    for record in observations:
        store = record["store"]
        require(record["mode"] == ("reopen" if store in stores else "create"), path)
        require(store == stores.setdefault(store, len(stores)), path)
        require(len(record["groups"]) == len(record["observations"]) > 0, path)
        for i, obj in enumerate(record["observations"]):
            require(set(obj) == {"reads", "rules", "events"}, path)
            require(obj["events"] == [[i, e] for e in ["begin", "end", "first", "second", "result"]], path)
            actions += 1
            rules += len(obj["rules"])
        traces.append(record)
    trace = hashlib.sha256(json.dumps(traces, sort_keys=True).encode()).hexdigest()
    return dict(result="ok", stores=len(stores), reopens=len(traces)-len(stores),
                transactions=actions, rules=rules, trace=trace)


def run(data):
    check_codegen()
    env = dict(os.environ, CARGO_TARGET_DIR=str(work / "transactions"), TMPDIR=str(work / "tmp"),
               CLANG_MODULE_CACHE_PATH=str(work / "clang"), SWIFTPM_MODULECACHE_OVERRIDE=str(work / "clang"),
               XDG_CACHE_HOME=str(work / "cache"), TRANSACTION_PROBE=str(binary), CARGO_NET_OFFLINE="true")
    env.pop("TRANSACTION_RECEIPTS", None)
    subprocess.run([sys.executable, "-B", here / "build.py"], check=True, env=env)
    with (work / "txfull.log").open("w") as log:
        subprocess.run(["swift", "build", "--package-path", work / "Core", "--scratch-path", work / "linked",
                        "--cache-path", work / "cache", "--disable-automatic-resolution", "--disable-sandbox",
                        "--build-system", "native", "-j", "6", "-Xswiftc", "-enable-testing"],
                       check=True, env=env, stdout=log, stderr=subprocess.STDOUT)
    cargo = ["cargo", "test", "--manifest-path", here / "Cargo.toml", "--locked", "--offline"]
    cases = {}
    observations = {}
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        directory = Path(tmp)
        with (work / "tx-diagnostics.log").open("w") as log:
            for target in sorted({name.split("::")[0] for name in data["cases"]}):
                result = subprocess.run([*cargo, "--test", target, "--", "--test-threads=2"],
                                        env=dict(env, TRANSACTION_RECEIPTS=tmp), stdout=subprocess.PIPE,
                                        text=True, stderr=log)
                print(result.stdout, flush=True)
                result.check_returncode()
                ids = [key for key in data["cases"] if key.startswith(target + "::")]
                passed = re.findall(r"^test (\w+) \.\.\. ok$", result.stdout, re.M)
                require(sorted(target + "::" + name for name in passed) == sorted(ids), target)
                require(f"{len(ids)} passed; 0 failed; 0 ignored; 0 measured; 0 filtered out" in result.stdout, target)
                for key in ids:
                    path = directory / (key.split("::")[1] + ".jsonl")
                    stores = {}
                    observations[key] = []
                    for line in path.read_text().splitlines():
                        record = json.loads(line)
                        record["store"] = stores.setdefault(record["store"], len(stores))
                        observations[key].append(record)
                    cases[key] = summarize(observations[key], path)
                    path.unlink()
        require(not list(directory.iterdir()), "Unexpected receipts")
        wrapper = directory / "control"
        wrapper.write_text("#!" + sys.executable + "\n" + (here / "control.py").read_text())
        wrapper.chmod(0o700)
        for fault, prefix in faults.items():
            name, = [k.split("::")[1] for k in cases if k.startswith("writes_fill::" + prefix)]
            result = subprocess.run([*cargo, "--test", "writes_fill", "--", "--exact", name],
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                    env=dict(env, TRANSACTION_PROBE=str(wrapper), REAL_PROBE=str(binary), FAULT=fault))
            (work / ("tx-" + fault + ".log")).write_text(result.stdout)
            site = "common/mod" if fault == "commit" else "writes_fill"
            require(result.returncode == 101 and "injected " + fault in result.stdout
                    and "assertion \x60left == right\x60 failed" in result.stdout
                    and f"panicked at tests/{site}.rs:" in result.stdout
                    and f"test {name} ... FAILED" in result.stdout, fault)
    require(data == snapshot(), "Changed inputs")
    return dict(register=digest([register]), cases=cases, controls=faults), observations


parser = argparse.ArgumentParser()
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--freeze", action="store_true")
mode.add_argument("--record", action="store_true")
mode.add_argument("--run", action="store_true")
args = parser.parse_args()
data = snapshot()
if args.freeze:
    save(register, data)
else:
    require(data == json.loads(register.read_text()), "Changed transaction register")
    if args.record or args.run:
        report, observations = run(data)
        review(data, report, observations)
        text = "".join(json.dumps([key, observations[key]], separators=(",", ":"), sort_keys=True) + "\n"
                       for key in sorted(observations))
        if args.record:
            save(evidence, report)
            records.write_text(text)
        else:
            require(text == records.read_text(), "Different Postbox observations")
            require(report == json.loads(evidence.read_text()), "Different transaction receipts")
    else:
        lines = records.read_text().splitlines()
        observations = dict(map(json.loads, lines))
        require(len(lines) == len(observations), "Duplicate observations")
        review(data, json.loads(evidence.read_text()), observations)
