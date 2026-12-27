import argparse
import json
import posixpath
import subprocess
import sys
from pathlib import Path


def inventory(root):
    if not root.is_dir():
        raise ValueError(f"Missing Sources directory: {root}")
    try:
        git = subprocess.run(["git", "-C", root, "ls-files", "-z", "--", "*.swift"],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except FileNotFoundError:
        git = None
    if git and git.returncode == 0 and git.stdout:
        return "git", set(git.stdout.decode().rstrip("\0").split("\0"))
    files = {p.relative_to(root).as_posix() for p in root.rglob("*.swift") if p.is_file()}
    if not files:
        raise ValueError(f"No Swift sources in {root}")
    return "export", files


def classify(raw, root, files):
    path = posixpath.normpath(raw.replace("\\", "/"))
    parts = path.split("/")
    if "bazel-out" in parts or "bazel-bin" in parts or "SwiftPMGenerated" in parts:
        return "generated", path
    if "/TelegramCore/Sources/" in "/" + path:
        relative = ("/" + path).rsplit("/TelegramCore/Sources/", 1)[1]
    elif path.startswith(root.as_posix() + "/"):
        relative = path[len(root.as_posix()) + 1:]
    else:
        relative = path.removeprefix("Sources/")
    if relative in files:
        return "files", relative
    return "unknown", path


def read_lcov(path, groups, root, files, anomalies):
    lines = None
    records = 0
    with path.open() as stream:
        for index, row in enumerate(stream, 1):
            row = row.rstrip("\r\n")
            if row.startswith("SF:"):
                if lines is not None or not row[3:]:
                    raise ValueError(f"{path}:{index}: invalid SF record")
                group, source = classify(row[3:], root, files)
                lines = groups[group].setdefault(source, {})
                records += 1
            elif row.startswith("DA:"):
                try:
                    number, count, *_ = row[3:].split(",")
                    number, count = int(number), int(count)
                    if lines is None or number < 1 or count < 0:
                        raise ValueError
                except ValueError as error:
                    raise ValueError(f"{path}:{index}: invalid DA record") from error
                if count >= 1 << 63:
                    anomalies.append({"profile": path.name, "source": source, "line": number, "counter": str(count)})
                    count = 0
                lines[number] = lines.get(number, False) or count > 0
            elif row == "end_of_record":
                lines = None
    if lines is not None or not records:
        raise ValueError(f"{path}: incomplete or empty LCOV input")


def describe(lines):
    ranges = []
    for number in sorted(n for n, hit in lines.items() if not hit):
        if ranges and number == ranges[-1][1] + 1:
            ranges[-1][1] = number
        else:
            ranges.append([number, number])
    return {"instrumented": len(lines), "covered": sum(lines.values()), "uncovered_ranges": ranges}


def report(paths, root):
    mode, sources = inventory(root)
    generated = {name for name in sources if "SwiftPMGenerated" in name.split("/")}
    sources -= generated
    groups = {"files": {}, "generated": {}, "unknown": {}}
    anomalies = []
    for path in paths:
        read_lcov(path, groups, root, sources, anomalies)
    files = groups["files"]
    measured = {name for name, lines in files.items() if lines}
    total = sum(len(lines) for lines in files.values())
    covered = sum(sum(lines.values()) for lines in files.values())
    return {
        "inventory": mode,
        "untrusted_counters": anomalies,
        "summary": {
            "source_files": len(sources),
            "instrumented_files": len(measured),
            "instrumented": total,
            "covered": covered,
            "uncovered": total - covered,
            "coverage_percent": round(100 * covered / total, 4) if total else None,
        },
        "omitted": sorted(sources - measured),
        "generated_inventory": sorted(generated),
        **{key: {name: describe(lines) for name, lines in sorted(group.items())}
           for key, group in groups.items()},
    }


def main():
    parser = argparse.ArgumentParser(description="Union LLVM LCOV runs for one TelegramCore revision. Uncovered ranges are inclusive.")
    parser.add_argument("lcov", type=Path, nargs="+")
    parser.add_argument("--sources", type=Path, default=Path(__file__).resolve().parents[1] / "TelegramCore/Sources")
    parser.add_argument("--output", type=Path, help="JSON destination (default stdout)")
    args = parser.parse_args()
    try:
        result = report(args.lcov, args.sources.resolve())
        if args.output:
            args.output.write_text(json.dumps(result, indent=2) + "\n")
            print(json.dumps(result["summary"]))
        else:
            json.dump(result, sys.stdout, indent=2)
            print()
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
