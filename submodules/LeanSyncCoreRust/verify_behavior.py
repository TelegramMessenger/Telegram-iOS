import argparse
import csv
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser(description="Recheck the Rust test identifiers in behavior.csv against fresh, isolated native profiles")
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    out = args.out.resolve()
    darwin = sys.platform == "darwin"
    if darwin:
        tools = Path(subprocess.check_output(["xcrun", "--find", "llvm-cov"], text=True).strip()).parent
        os.environ["PATH"] = str(tools) + os.pathsep + os.environ["PATH"]
    library = out / ("libSyncCore.dylib" if darwin else "libSyncCore.so")
    rows = list(csv.DictReader((ROOT / "behavior.csv").open()))
    files = json.loads((out / "generated.json").read_text())["files"]
    expected = {str(Path("SyncCore", name).with_suffix(".lean")) for name in files}
    if len(rows) != len(expected) or {r["module"] for r in rows} != expected:
        parser.error("Behavior inventory differs from measured production modules")
    report = subprocess.check_output(["llvm-cov", "export", library, "-instr-profile", out / "generated.profdata",
                                      "-skip-expansions"])
    functions = json.loads(report)["data"][0]["functions"]
    names = {name: set() for name in expected}
    for function in functions:
        source = function["filenames"][0]
        if "/ir/SyncCore/" not in source:
            continue
        module = str(Path(source.rsplit("/ir/", 1)[1]).with_suffix(".lean"))
        name = function["name"]
        if module in names and not name.split(":")[-1].startswith(("initialize_", "_init_")):
            names[module].add(name)
    binaries = out / "target/debug/deps"
    env = dict(os.environ, SYNC_CORE_PROBE_BIN=str(out / "bin"))
    env.pop("SYNC_CORE_CANDIDATE", None)
    with (out / "witnesses.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["module", "rust_target", "test_identifier", "non_initializer_functions", "example"])
        for row in rows:
            module, target, test = (row[k] for k in ("module", "rust_target", "test_identifier"))
            executable, = [p for p in binaries.glob(target + "-*") if p.is_file() and os.access(p, os.X_OK)]
            with tempfile.TemporaryDirectory(dir=out) as scratch:
                profile = Path(scratch) / "test.profdata"
                env["LLVM_PROFILE_FILE"] = str(Path(scratch) / "%p.profraw")
                result = subprocess.check_output([executable, "--exact", test], env=env, cwd=ROOT, text=True)
                if "1 passed; 0 failed; 0 ignored;" not in result:
                    parser.error(f"Test did not execute: {target}::{test}")
                subprocess.run(["llvm-profdata", "merge", "-sparse", *Path(scratch).glob("*.profraw"), "-o", profile], check=True)
                export = subprocess.check_output(["llvm-profdata", "show", "--all-functions", "--counts", "--text", profile], text=True)
                hits = []
                for record in export.strip().split("\n\n"):
                    lines = record.splitlines()
                    if lines[0] in names[module] and int(lines[lines.index("# Counter Values:") + 1]) > 0:
                        hits.append(lines[0])
                hits.sort()
                writer.writerow([module, target, test, len(hits), hits[0] if hits else ""])
                if not hits:
                    parser.error(f"{module}: no non-initializer hit for {target}::{test}")
    print(f"Executed {len(rows)} isolated Rust tests")


if __name__ == "__main__":
    main()
