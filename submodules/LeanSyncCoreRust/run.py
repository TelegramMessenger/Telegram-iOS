import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

root = Path(__file__).resolve().parent
source = root.parent / "TelegramCore/SyncCore"
work = root / ".build"
targets = ["SyncCore", "SyncCoreTests", "ModelTests", "SchedEquiv", "Proofs", "BindingsFixture"]


def inventory(folder):
    generated = {folder / ".swiftpm-work/gen" / name for name in ("SyncCoreExport.lean", "SyncIndexExport.lean")}
    files = sorted(p for p in folder.rglob("*.lean") if ".lake" not in p.parts and p not in generated)
    for name in ("lean-toolchain", "Host/lean_sync_core_host.c", "Host/lean_sync_core_host.h"):
        if (folder / name).is_file():
            files.append(folder / name)
    return {str(p.relative_to(folder)): hashlib.sha256(p.read_bytes()).hexdigest() for p in files}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--reference", type=Path, help="Private copy for Lake builds")
    parser.add_argument("--full", action="store_true", help="Also check model tests, scheduler equivalence and proofs")
    parser.add_argument("--release", action="store_true")
    args = parser.parse_args()
    reference = args.reference.resolve() if args.reference else work / "reference"
    if reference == source.resolve():
        parser.error("Use a separate build copy to preserve the source checkout")
    if not os.environ.get("SYNC_CORE_CANDIDATE"):
        expected = json.loads((root / "sources.json").read_text())
        if inventory(source) != expected:
            parser.error("SyncCore sources differ from the pinned reference")
        if not reference.exists():
            for name in expected:
                path = reference / name
                path.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source / name, path)
        if inventory(reference) != expected:
            parser.error("Build copy differs from the pinned reference")
        for key, name in [("TMPDIR", "tmp"), ("XDG_CACHE_HOME", "cache")]:
            path = work / name
            path.mkdir(parents=True, exist_ok=True)
            os.environ[key] = str(path)
        version = (reference / "lean-toolchain").read_text().strip().split(":v")[-1]
        if f"version {version}," not in subprocess.check_output(["lean", "--version"], cwd=reference, text=True):
            parser.error("Use Lean " + version)
        os.environ.pop("LEAN_PATH", None)
        os.environ.pop("SYNC_CORE_PROBE_BIN", None)
        subprocess.run(["lake", "build", *(targets if args.full else ["SyncCore", "Model", "SchedEquiv"])], cwd=reference, check=True)
        os.environ["LEAN_PATH"] = str(reference / ".lake/build/lib/lean")
    subprocess.run(["cargo", "test", "--locked", *(["--release"] if args.release else [])], cwd=root, check=True)


if __name__ == "__main__":
    main()
