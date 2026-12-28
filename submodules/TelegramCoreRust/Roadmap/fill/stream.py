import json
from pathlib import Path
import subprocess
import sys

from freeze import verify, base, require


def completed(folder):
    files = {}
    for path in (folder / "profiles").glob("*.profraw"):
        key = path.name.rsplit("-", 1)[0]
        require(key not in files, ("duplicate", key))
        files[key] = path
    entries = {p.stem for p in (folder / "profile-index").glob("*.json")}
    return files, entries


def merge(paths, destination):
    require(paths and all(p.stat().st_size for p in paths), ("empty or missing", destination))
    listing = destination.with_suffix(".list")
    listing.write_text("".join(str(p) + "\n" for p in paths))
    subprocess.run(["xcrun", "llvm-profdata", "merge", "-sparse", "--num-threads=4", "--failure-mode=any",
                    "--input-files=" + str(listing), "-o", destination], check=True)


def export(root, process):
    binary = root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest/Contents/MacOS/TelegramCoreRustPackageTests"
    stage = root / "shards"
    stage.mkdir()
    seen = set()
    shards = []
    while process.poll() is None:
        paths, keys = completed(root / "ordinary")
        ready = sorted(paths.keys() & keys - seen)
        if len(ready) >= 300:
            batch = ready[:300]
            output = stage / f"{len(shards)}.profdata"
            merge([paths[key] for key in batch], output)
            seen.update(batch)
            shards.append(output)
            print("merged", len(seen), flush=True)
        else:
            try:
                process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                pass
    for name, phases in [("ordinary", ("ordinary", "idle")), ("traps", ("traps",))]:
        sources = []
        for phase in phases:
            directory = root / phase
            require((directory / "result.json").is_file(), phase)
            paths, keys = completed(directory)
            require(paths and keys == paths.keys(), (phase, keys ^ paths.keys()))
            if phase == "ordinary":
                require(seen <= keys, "missing merged file")
                sources.extend(shards)
            sources.extend(paths[k] for k in sorted(keys) if phase != "ordinary" or k not in seen)
        data = root / (name + ".profdata")
        merge(sources, data)
        with (root / (name + ".lcov")).open("w") as stream:
            subprocess.run(["xcrun", "llvm-cov", "export", "-format=lcov", "-skip-expansions",
                            "-instr-profile=" + str(data), binary], stdout=stream, check=True)
    for mode in ("ordinary", "combined"):
        paths = [root / "ordinary.lcov"]
        if mode == "combined":
            paths.append(root / "traps.lcov")
        report = root / (mode + ".json")
        subprocess.run([sys.executable, "-B", base.parent / "coverage_report.py", "--output", report, *paths], check=True)
        subprocess.run([sys.executable, "-B", base / "gaps.py", "--rust-only", report, root / (mode + ".csv")], check=True)
    require(process.returncode == 0, "linked tests failed")


if __name__ == "__main__":
    verify()
    root = Path(sys.argv[1]).resolve(strict=True)
    process = subprocess.Popen([sys.executable, "-B", base / "measure.py", root, "linked"])
    try:
        export(root, process)
    finally:
        process.wait()
