import argparse
import concurrent.futures
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

from run import inventory, root, source, work

register = root / "contracts.json"
reference = work / "reference"
native = work / "coverage"
evidence = root / "assertions.json"
results_dir = work / "audit"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def snapshot():
    pinned = json.loads((root / "sources.json").read_text())
    require(inventory(source) == pinned, "Stale production sources")
    lake = (source / "lakefile.lean").read_text().split("lean_lib SyncCore where")[1].split("]", 1)[0]
    modules = sorted(name.replace(".", "/") + ".lean" for name in re.findall(r"`(SyncCore[.\w]+)", lake))
    with (root / "behavior.csv").open() as stream:
        rows = list(csv.DictReader(stream))
    require(len(modules) == 62 and sorted(row["module"] for row in rows) == modules, "Module drift")
    declarations = {}
    guards = {}
    for name in sorted(pinned):
        if name not in modules and "/Tests/" not in name:
            continue
        for i, line in enumerate((source / name).read_text().splitlines(), 1):
            key = f"{name}:{i}"
            if name in modules and re.match(r"^(def|instance|opaque|inductive|structure) ", line):
                declarations[key] = line
            if re.match(r"^#guard\b", line):
                guards[key] = line
    require(sum(s.startswith("def ") for s in declarations.values()) == 702, "Definition drift")
    tests = {}
    for path in sorted((root / "tests").glob("*.rs")):
        for match in re.finditer(r"^#\[test\]\s+fn (\w+)\(", path.read_text(), re.M):
            tests[path.stem + "::" + match[1]] = path.read_text().count("\n", 0, match.start()) + 1
    risks = {}
    for row in rows:
        test = row["rust_target"] + "::" + row["test_identifier"]
        require(test in tests and row["unverified_scope"], row["module"])
        risks[row["module"]] = [test, row["unverified_scope"]]
    inputs = [p for pattern in ("*.py", "*.rs", "*.swift", "*.c", "Cargo.*", "sources.json", "behavior.csv", "outcomes.tsv",
                                "../Postbox/Sources/ProvedIndexRules.swift",
                                "checks/branch-*.tsv", "checks/guards/*.tsv", "checks/*.py", "Probes/*.lean", "tests/**/*.rs", "tests/**/*.jsonl",
                                "../TelegramCore/Sources/State/Core/LeanSyncCore.swift",
                                "../TelegramCoreRust/tests/common/spans.rs",
                                "../TelegramCoreRust/SwiftTests/TelegramCoreRustTests/Fixtures/sequence/cases.jsonl")
              for p in root.glob(pattern)]
    with (root / "outcomes.tsv").open() as stream:
        outcomes = list(csv.DictReader(stream, delimiter="\t"))
    domains = {Path(name).parts[1].split(".")[0] for name in modules}
    require({row["domain"] for row in outcomes} == domains, "Missing risk domain")
    require(len(set(row["rust test"] for row in outcomes)) == len(outcomes), "Duplicate outcome")
    for row in outcomes:
        require(row["rust test"] in tests and all(row.values()), str(row))
    return {"inputs": {str(p.relative_to(root)): digest(p) for p in sorted(inputs)},
            "declarations": declarations, "guards": guards, "open": risks, "tests": tests}


def save(path, value):
    path.write_text(json.dumps(value, indent=1, sort_keys=True) + "\n")


def binaries():
    wrappers = work / "wrappers"
    wrappers.mkdir(exist_ok=True)
    env = dict(os.environ, TRACE_WRAPPERS=str(wrappers), RUSTC_WORKSPACE_WRAPPER=str(root / "trace_compiler.py"),
               CARGO_TARGET_DIR=str(work / "target"))
    output = subprocess.check_output(["cargo", "test", "--offline", "--locked", "--no-run", "-j4",
                                      "--message-format=json-render-diagnostics"], cwd=root, env=env, text=True)
    return {item["target"]["name"]: item["executable"] for item in map(json.loads, output.splitlines())
            if item["reason"] == "compiler-artifact" and item.get("executable")}


def run_target(args):
    mode, target, binary, expected = args
    out = results_dir / mode / target
    out.mkdir(parents=True)
    env = dict(os.environ, ASSERTION_DIR=str(out), LEAN_PATH=str(reference / ".lake/build/lib/lean"))
    env.pop("SYNC_CORE_CANDIDATE", None)
    env.pop("SYNC_CORE_PROBE_BIN", None)
    if mode == "compiled" or target in ("host", "arc"):
        env.update(SYNC_CORE_PROBE_BIN=str(native / "bin"), LLVM_PROFILE_FILE=str((native / "profiles" if mode == "compiled" else work / "tmp") / "%p.profraw"))
    result = subprocess.run([binary, "--test-threads=2"], cwd=root, env=env, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    (out.parent / (target + ".log")).write_text(result.stdout)
    passed = re.findall(r"^test (\S+) \.\.\. ok$", result.stdout, re.M)
    require(result.returncode == 0 and sorted(passed) == sorted(expected)
            and f"{len(expected)} passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;" in result.stdout,
            f"Test failure or ID mismatch: {target}")
    require(sorted(p.name for p in out.iterdir()) == sorted(expected), f"Missing assertion trace: {target}")
    traces = {}
    for name in expected:
        rows = (out / name).read_text().splitlines()
        traces[target + "::" + name] = {p: int(n) for p, n in (line.split("\t") for line in rows)}
    return traces


def sweep(mode, data, programs):
    require(inventory(reference) == json.loads((root / "sources.json").read_text()), "Stale Lake copy")
    if mode == "compiled":
        require(not list((native / "profiles").glob("*.profraw")), "Use fresh profiles")
    for path in [*sorted((root / "Probes").glob("*.lean")), root / "Host.c", root / "Arc.swift"]:
        binary = native / "bin" / path.stem
        require(os.access(binary, os.X_OK) and binary.stat().st_mtime_ns >= path.stat().st_mtime_ns,
                f"Missing or stale native binary: {binary}")
    by_target = {}
    for test in data["tests"]:
        target, name = test.split("::")
        by_target.setdefault(target, []).append(name)
    require(programs.keys() == by_target.keys() and by_target, "Missing test target")
    results = {}
    errors = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        jobs = [pool.submit(run_target, (mode, t, programs[t], names)) for t, names in by_target.items()]
        for job in concurrent.futures.as_completed(jobs):
            try:
                results.update(job.result())
            except Exception as err:
                errors.append(str(err))
                print(err, flush=True)
    require(not errors, str(errors))
    require(snapshot() == data, "Sources changed during sweep")
    save(results_dir / (mode + ".json"), {"register": digest(register), "traces": results})


def validate(data, report):
    require(report.get("modes") == ["compiled", "interpreter"], "Both modes required")
    for mode in report["modes"]:
        require(report[mode] == hashlib.sha256(json.dumps(report["traces"], sort_keys=True).encode()).hexdigest(),
                f"Damaged {mode} evidence")
    require(report["register"] == digest(register), "Evidence predates frozen inputs")
    traces = report["traces"]
    require(traces.keys() == data["tests"].keys(), "Missing or extra test IDs")
    for test, counts in traces.items():
        require(counts and all(type(n) is int and n > 0 for n in counts.values()), test)
        for location in counts:
            path, line, column = location.rsplit(":", 2)
            text = (root / path).read_text().splitlines()[int(line)-1]
            require(int(column) > 0 and text[int(column)-1:].startswith(("assert!", "assert_eq!", "assert_ne!")),
                    f"Invalid assertion site {location}")
    print(len(traces), "test IDs,", sum(sum(c.values()) for c in traces.values()), "successful assertions per sweep")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["freeze", "run", "compare", "verify", "strict"])
    action = parser.parse_args().action
    data = snapshot()
    if action == "freeze":
        save(register, data)
        return
    require(data == json.loads(register.read_text()), "Frozen register differs from checkout")
    modes = ["compiled", "interpreter"]
    if action == "run":
        results_dir.mkdir()
        programs = binaries()
        for mode in modes:
            print("Running", mode, flush=True)
            sweep(mode, data, programs)
    if action in ("run", "compare"):
        runs = [json.loads((results_dir / (mode + ".json")).read_text()) for mode in modes]
        require(runs[0] == runs[1], "Sweep mismatch")
        report = {**runs[0], "modes": modes}
        for mode, run in zip(modes, runs):
            report[mode] = hashlib.sha256(json.dumps(run["traces"], sort_keys=True).encode()).hexdigest()
        validate(data, report)
        save(evidence, report)
        return
    report = json.loads(evidence.read_text())
    validate(data, report)
    if action == "strict":
        require(not data["open"], f'{len(data["open"])} module scopes still open')


if __name__ == "__main__":
    main()
