import argparse
from pathlib import Path
import subprocess
import sys

base = Path(__file__).resolve().parent


def export(root, diagnostic=False):
    bundle = root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest"
    binary = bundle / "Contents/MacOS/TelegramCoreRustPackageTests"
    for name, phases in [("ordinary", ("ordinary", "idle")), ("traps", ("traps",))]:
        paths = []
        for phase in phases:
            folder = root / phase
            if not (folder / "result.json").is_file():
                raise ValueError("incomplete phase " + phase)
            profiles = sorted((folder / "profiles").glob("*.profraw"))
            empty = [p for p in profiles if not p.stat().st_size]
            if empty and diagnostic:
                print("DIAGNOSTIC ONLY", phase, "zero-byte profiles", len(empty), flush=True)
                (root / (phase + ".empty")).write_text("".join(p.name + "\n" for p in empty))
                profiles = sorted(set(profiles) - set(empty))
            if not profiles or (empty and not diagnostic):
                raise ValueError("missing profile in " + phase)
            paths.extend(profiles)
        listing = root / (name + ".list")
        listing.write_text("".join(str(p) + "\n" for p in paths))
        data = root / (name + ".profdata")
        subprocess.run(["xcrun", "llvm-profdata", "merge", "-sparse", "--num-threads=4", "--failure-mode=any",
                        "--input-files=" + str(listing), "-o", data], check=True)
        with (root / (name + ".lcov")).open("w") as stream:
            subprocess.run(["xcrun", "llvm-cov", "export", "-format=lcov", "-skip-expansions",
                            "-instr-profile=" + str(data), binary], stdout=stream, check=True)
    for name in ("ordinary", "combined"):
        profiles = [root / "ordinary.lcov"]
        if name == "combined":
            profiles.append(root / "traps.lcov")
        report = root / (name + ".json")
        subprocess.run([sys.executable, "-B", base.parent / "coverage_report.py", "--output", report, *profiles], check=True)
        subprocess.run([sys.executable, "-B", base / "gaps.py", "--rust-only", report, root / (name + ".csv")], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("--diagnostic", action="store_true")
    args = parser.parse_args()
    export(args.root.resolve(strict=True), args.diagnostic)
