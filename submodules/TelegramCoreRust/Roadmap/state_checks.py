import json
import os
from pathlib import Path
import subprocess
import sys

from measure import base, offline


def build(root):
    swift = root / "swiftpm"
    build_root = root / "state-probe"
    build_root.mkdir()
    config = json.loads((swift / "debug/description.json").read_text())
    target, = [v for v in config["swiftCommands"].values() if v["moduleName"] == "TelegramCoreRustTests"]
    obj = build_root / "StateObservations.o"
    args = [s for s in target["otherArguments"] if s not in ("-incremental", "-enable-batch-mode", "-parseable-output", "-serialize-diagnostics")]
    prefix = ["sandbox-exec", "-p", offline]
    subprocess.run([*prefix, target["executable"], "-module-name", "StateProbe", "-I", target["importPath"],
                    *args, "-c", base / "StateObservations.swift", "-o", obj], check=True)
    link, = [json.loads(row.split("args: ")[1]) for row in (swift / "debug.yaml").read_text().splitlines()
             if "args: [" in row and "TelegramCoreRustPackageTests.xctest/Contents/MacOS" in row and "swiftc" in row]
    bundle = build_root / "StateProbe.xctest"
    executable = bundle / "Contents/MacOS/StateProbe"
    executable.parent.mkdir(parents=True, exist_ok=True)
    link[link.index("-o") + 1] = str(executable)
    subprocess.run([*prefix, *link, obj], check=True)
    return bundle



def check(root, bundle, destination):
    work = bundle.parent
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    rust = work / "state-checks"
    subprocess.run(["rustc", "--edition=2021", "--test", base / "state_checks.rs",
                    "-L", "dependency=" + str(deps), "--extern", "serde_json=" + str(library),
                    "-o", rust], check=True)
    env = {k:v for k,v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
    env["STATE_OBSERVATIONS"] = str(work)
    env["STATE_XCTEST"] = subprocess.check_output(["xcrun","--find","xctest"],text=True).strip()
    with (work / "rust.log").open("x") as log:
        subprocess.run(["sandbox-exec", "-p", offline, rust, "--test-threads=1"], env=env,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120)
    from verify_current import digest, require
    binary = bundle / "Contents/MacOS/StateProbe"
    record = {"binary_sha256": digest(binary), "rust": (work/"rust.log").read_text()}
    for key in ["delete","clear","reporter"]:
        folder = work / key
        data = folder / "profile.profdata"
        subprocess.run(["xcrun", "llvm-profdata", "merge", "--failure-mode=any", "-sparse", folder / "profile.profraw", "-o", data], check=True)
        source, lines = ("Network/SimBindReporter.swift", [186]) if key == "reporter" else ("State/ManagedAutoremoveMessageOperations.swift", [118,119,120])
        lcov = subprocess.check_output(["xcrun", "llvm-cov", "export", "-format=lcov", "-instr-profile=" + str(data),
                                        binary, base.parents[1] / "TelegramCore/Sources" / source], text=True)
        hits = {}
        for row in lcov.splitlines():
            if row.startswith("DA:"):
                line, count, *_ = row[3:].split(",")
                if int(line) in lines:
                    hits[int(line)] = int(count)
        require(set(hits) == set(lines), source)
        record[key] = {"input":json.loads((folder/"input.json").read_text()), "observed":json.loads((folder/"observed.json").read_text()),
                       "source":source, "counters":hits, "log_sha256":digest(folder/"xctest.log")}
    destination.write_text(json.dumps(record,indent=2)+"\n")


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve(strict=True)
    check(root, build(root), Path(sys.argv[2]))
