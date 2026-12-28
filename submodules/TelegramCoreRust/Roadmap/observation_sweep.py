import argparse
import csv
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile

from measure import base, idle
from reconcile import cargo_rows

header = ["target", "test", "reference", "replay", "perturbation", "path", "failure_site", "stdout_sha256"]


def run_case(root, helper, binaries, key, status):
    target, test = key
    phase = "traps" if "_traps::" in test else "idle" if test == idle else "ordinary"
    trace = root / phase / "observations" / target / test.replace("::", ".")
    if status != "ok" or not trace.is_file():
        return [target, test, status, "no passing trace", "", "", "", ""]
    if phase == "traps":
        return [target, test, status, "different candidate trap protocol", "", "", "", ""]
    env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
    with tempfile.TemporaryDirectory(dir=root) as temp:
        cursor = Path(temp) / "cursor"
        changed = Path(temp) / "path"
        env.update(TELEGRAM_CORE_CANDIDATE=str(helper), OBSERVATION_LOG=str(trace),
                   OBSERVATION_CURSOR=str(cursor), RUST_BACKTRACE="0")
        for mutate in (False, True):
            cursor.write_text("0")
            if mutate:
                env["OBSERVATION_CHANGE"] = str(changed)
            run = subprocess.run([binaries[target], "--exact", test], env=env, text=True, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, timeout=120, cwd=base.parent)
            digest = hashlib.sha256(run.stdout.encode()).hexdigest()
            if not mutate:
                if run.returncode or f"test {test} ... ok" not in run.stdout or int(cursor.read_text()) != len(trace.read_bytes().splitlines()):
                    return [target, test, status, "diverged", "", "", "", digest]
                continue
            site = re.search(r"panicked at (tests/[^:]+:\d+:\d+):", run.stdout)
            if not changed.is_file():
                result = "not injected"
            elif run.returncode == 0 and f"test {test} ... ok" in run.stdout:
                result = "survived"
            elif (site and run.returncode == 101 and f"test {test} ... FAILED" in run.stdout
                  and "tests/common/mod.rs" not in site[1] and re.search(r"^assertion .*failed", run.stdout, re.M)):
                result = "assertion rejected"
            else:
                result = "other failure"
            return [target, test, status, "unchanged", result, changed.read_text() if changed.exists() else "",
                    site[1] if site else "", digest]


def sweep(root, destination, limit, earlier):
    deps = root / "cargo/debug/deps"
    [library] = deps.glob("libserde_json-*.rlib")
    helper = root / "observation-control"
    subprocess.run(["rustc", "--edition=2021", base / "observation_control.rs", "-L", "dependency=" + str(deps),
                    "--extern", "serde_json=" + str(library), "-o", helper], check=True)
    discovery = cargo_rows(root / "linked-list/cargo.log", True)
    listing = (root / "linked-list/cargo.log").read_text()
    binaries = {}
    for target in {key[0] for key in discovery}:
        [name] = re.findall(r"Running tests/" + target + r"\.rs \(.*?deps/(" + target + r"-[0-9a-f]+)\)", listing)
        binaries[target] = (deps / name).resolve(strict=True)
    statuses = {}
    for phase in ["ordinary", "traps", "idle"]:
        folder = root / phase
        if limit and not (folder / "result.json").exists():
            if phase != "ordinary":
                continue
        observed = cargo_rows(folder / "cargo.log", False)
        if statuses.keys() & observed.keys():
            raise ValueError("duplicate reference execution")
        statuses.update(observed)
    if not limit and statuses.keys() != discovery.keys():
        raise ValueError("incomplete reference log")
    prior = {}
    if earlier:
        with earlier.open() as file:
            reader = csv.reader(file)
            if next(reader) != header:
                raise ValueError("unexpected ledger format")
            for row in reader:
                key = tuple(row[:2])
                if key in prior or statuses.get(key) != row[2] or len(row) != len(header):
                    raise ValueError(row)
                prior[key] = row
    with destination.open("x", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(header)
        def exercise(key):
            return prior.get(key) or run_case(root, helper, binaries, key, statuses[key])
        for index, row in enumerate(map(exercise, sorted(statuses)[:limit]), 1):
            writer.writerow(row)
            if index % 100 == 0:
                stream.flush()
                print(index, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--diagnostic-limit", type=int)
    parser.add_argument("--earlier", type=Path)
    args = parser.parse_args()
    sweep(args.root.resolve(strict=True), args.output, args.diagnostic_limit, args.earlier)
