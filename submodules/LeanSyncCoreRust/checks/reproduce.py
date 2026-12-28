import csv
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit


def command(*args, cwd=audit.root, **variables):
    subprocess.run(args, check=True, cwd=cwd, env=dict(os.environ, **variables))


def script(name, *args, **variables):
    command(sys.executable, "-B", name, *args, **variables)


def prepare():
    audit.require(audit.snapshot() == json.loads(audit.register.read_text()), "Check the frozen register first")
    pinned = json.loads((audit.root / "sources.json").read_text())
    if not audit.reference.exists():
        for name in pinned:
            path = audit.reference / name
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(audit.source / name, path)
    audit.require(audit.reference.resolve() != audit.source.resolve(), "Use a private reference")
    audit.require(audit.inventory(audit.reference) == pinned, "Stale private reference")
    command("lake", "build", "SyncCore", "Model", "SchedEquiv", cwd=audit.reference)
    script("coverage.py", "--prepare-only")
    objects = sorted((audit.native / "objects").glob("SyncCore.*.c.o"))
    audit.require(len(objects) == 62, "Missing generated C modules")
    script("arc.py", audit.native / "bin", "--objects", *objects)


def measure():
    audit.require((audit.results_dir / "compiled.json").exists(), "Missing compiled sweep")
    script("coverage.py", "--report-only")
    with (audit.root / "behavior.csv").open() as stream:
        targets = {row["rust_target"] for row in csv.DictReader(stream)}
    dest = audit.native / "target/debug/deps"
    dest.mkdir(parents=True, exist_ok=True)
    deps = list((audit.work / "target/debug/deps").glob("*.d"))
    for name in sorted(targets):
        dep, = [p for p in deps if p.name.startswith(name + "-") and f"/wrappers/{name}.rs" in p.read_text()]
        binary = dep.with_suffix("")
        link = dest / binary.name
        if not link.exists():
            os.link(binary, link)
        audit.require(link.samefile(binary), f"Stale Cargo binary for {name}")
    directory = audit.work / "witness-assertions"
    directory.mkdir()
    script("verify_behavior.py", "--out", audit.native, ASSERTION_DIR=str(directory))


def main():
    for var in ("LEAN_PATH", "SYNC_CORE_CANDIDATE", "SYNC_CORE_PROBE_BIN", "LLVM_PROFILE_FILE"):
        os.environ.pop(var, None)
    for variable, name in [("TMPDIR", "tmp"), ("XDG_CACHE_HOME", "cache"), ("CLANG_MODULE_CACHE_PATH", "clang")]:
        folder = audit.work / name
        folder.mkdir(parents=True, exist_ok=True)
        os.environ[variable] = str(folder)
    os.environ.update(CARGO_NET_OFFLINE="true", LEAN_NUM_THREADS="4")
    if sys.argv[1:] == ["measure"]:
        measure()
    elif sys.argv[1:] == ["all"]:
        prepare()
        script("audit.py", "run")
        measure()
        script("checks/controls.py", "world")
        script("checks/controls.py", "evidence")
        script("audit.py", "verify")
        script("checks/guard_map.py")
        script("checks/guard_controls.py")
        script("checks/clock_controls.py")
        script("checks/branches.py", "--fresh")
        script("checks/branch_evidence_tests.py")
        script("checks/branch_controls.py")
        command("lake", "build", "SyncCoreTests", "SchedEquiv", "BindingsFixture", "ModelTests", cwd=audit.reference, LEAN_NUM_THREADS="2")
    else:
        raise SystemExit("Choose all or measure")


if __name__ == "__main__":
    main()
