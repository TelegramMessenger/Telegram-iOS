import argparse
import csv
import hashlib
import json
import os
import signal
import subprocess
from pathlib import Path

base = Path(__file__).resolve().parent
fixtures = base / "SwiftTests/TelegramCoreRustTests/Fixtures"
work = Path(os.environ.get("TELEGRAM_CORE_REPLAY_ROOT", base / ".build/replay")).resolve()
tools = Path("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin")
driver = """
while let line = readLine() {
    let input = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
    let result = run(input)
    let bytes = try JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed, .sortedKeys])
    print(String(decoding: bytes, as: UTF8.self))
}
"""
flags = ["-DTELEGRAM_" + key + "_API" for key in ["NEWS_FEED", "BOT_PROFILE_WIDGET", "AGENT", "PAGE_BLOCK_GROUP"]]


def canonical(value):
    return json.dumps(value, sort_keys=True, allow_nan=False, ensure_ascii=False)


def unique_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate JSON key")
    return result


def verify(rows, output):
    if len(output) != len(rows):
        raise ValueError("Incorrect response count")
    for row, line in zip(rows, output):
        actual = json.loads(line, object_pairs_hook=unique_object)
        if canonical(actual) != canonical(row["expected"]):
            raise ValueError(f'{row["id"]} expected {row["expected"]!r}, got {actual!r}')


def execute(args, **kwargs):
    return subprocess.run(args, text=True, stdout=subprocess.PIPE, check=True, **kwargs).stdout


def verify_failure(cmd, directory, row, candidate, origins):
    payload = canonical(row["input"]) + "\n"
    result = subprocess.run(cmd, input=payload, text=True, cwd=directory, timeout=15,
                            capture_output=True, env=dict(os.environ, LLVM_PROFILE_FILE=str(directory / "failure.profraw")))
    if candidate:
        result.check_returncode()
        failure = row["expected"]["failure"]
        verify([dict(row, expected={"failure": failure, "id": row["id"]})], result.stdout.splitlines())
        return
    expected = row["expected"]
    if expected == {"failure": "integerConversion"}:
        if (result.returncode not in (-signal.SIGTRAP, -signal.SIGILL) or result.stdout
                or "Fatal error: Not enough bits to represent the passed value" not in result.stderr):
            raise ValueError(f'Unexpected conversion failure for {row["id"]}: {result.returncode} {result.stderr[:240]}')
        return
    if expected["failure"] in ("assertion", "precondition"):
        index = origins.index((expected["source"], expected["line"])) + 1
        if (result.returncode not in (-signal.SIGTRAP, -signal.SIGILL) or result.stdout
                or f"main.swift:{index}: " not in result.stderr
                or not any(reason in result.stderr for reason in ("Fatal error", "Assertion failed"))):
            raise ValueError(f'Unexpected trap for {row["id"]}: {result.returncode} {result.stderr[:240]}')
        return
    if (row["expected"] != {"failure": "nonFiniteJSONNumber"}
            or result.returncode != -signal.SIGABRT or result.stdout
            or "NSInvalidArgumentException" not in result.stderr
            or "Invalid number value (infinite) in JSON write" not in result.stderr):
        raise ValueError(f'Unexpected termination for {row["id"]}: {result.returncode} {result.stderr[:240]}')


def compile_suite(suite, source, directory, hashes, release):
    suite = base / "Replay" / suite.name
    pieces = ["import Foundation"]
    origins = [None]
    for extract in json.loads((suite / "source.json").read_text()):
        if isinstance(extract, str):
            lines = extract.splitlines()
            pieces.extend(lines)
            origins.extend([None] * len(lines))
            continue
        path, start, end = extract
        data = (source / path).read_bytes()
        if hashlib.sha256(data).hexdigest() != hashes["Sources/" + path]:
            raise ValueError("Pin mismatch " + path)
        lines = data.decode().splitlines(keepends=True)
        if not 1 <= start <= end <= len(lines):
            raise ValueError(path)
        pieces.extend(line.rstrip("\r\n") for line in lines[start - 1:end])
        origins.extend((path, n) for n in range(start, end+1))
    main = directory / "main.swift"
    shared = fixtures.parent / ("Replay_" + suite.name.replace("-", "_") + ".swift")
    adapter = (suite / "adapter.swift").read_text()
    if shared.is_file():
        adapter += "\n" + shared.read_text()
    contents = "\n".join(pieces) + "\n" + adapter + driver
    digest = hashlib.sha256((contents + str(release) + str(flags) + str((tools / "swiftc").stat().st_mtime_ns) + Path(__file__).read_text()).encode()).hexdigest()
    stamp = directory / "fingerprint"
    binary = directory / "probe"
    if binary.is_file() and stamp.exists() and stamp.read_text() == digest:
        return binary, origins
    stamp.unlink(missing_ok=True)
    main.write_text(contents)
    execute([tools / "swiftc", "-D", "STANDALONE_REPLAY", "-swift-version", "5", "-O" if release else "-Onone", *flags, "-module-cache-path", work / "cache",
             "-profile-generate", "-profile-coverage-mapping", main, "-o", binary])
    stamp.write_text(digest)
    return binary, origins


def coverage(directory, binary, origins):
    profile = directory / "merged.profdata"
    execute([tools / "llvm-profdata", "merge", "-sparse", directory / "run.profraw", "-o", profile])
    data = execute([tools / "llvm-cov", "show", binary, "-instr-profile", profile, directory / "main.swift"])
    result = {}
    for line in data.splitlines():
        parts = line.split("|", 2)
        if len(parts) != 3 or not parts[0].strip().isdigit() or not parts[1].strip():
            continue
        index = int(parts[0]) - 1
        if 0 <= index < len(origins) and origins[index]:
            key = origins[index]
            result[key] = result.get(key, False) or parts[1].strip() != "0"
    if not result:
        raise ValueError("No instrumented production lines")
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("suites", nargs="*")
    parser.add_argument("--source", type=Path, default=base.parent / "TelegramCore/Sources")
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--prepare", action="store_true")
    args = parser.parse_args()
    if args.prepare and (args.candidate or len(args.suites) != 1):
        parser.error("--prepare requires one Swift suite")
    mode = "release" if args.release else "debug"
    for key, name in [("HOME", "home"), ("TMPDIR", "tmp"), ("CLANG_MODULE_CACHE_PATH", "cache")]:
        path = work / name
        path.mkdir(parents=True, exist_ok=True)
        os.environ[key] = str(path)
    os.environ["SDKROOT"] = "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    hashes = json.loads((base / "sources.json").read_text())
    seen = set()
    covered = {}
    results = []
    failed = []
    shared = {p.name: p for p in fixtures.iterdir() if p.is_dir()}
    adapters = {p.name: p for p in (base / "Replay").iterdir() if p.is_dir()}
    standalone = {name: path for name, path in adapters.items() if (path / "cases.jsonl").is_file()}
    if shared.keys() & standalone.keys() or shared.keys() | standalone.keys() != adapters.keys():
        raise ValueError("Adapters and fixture directories differ")
    suites = sorted([*shared.values(), *standalone.values()], key=lambda path: path.name)
    if set(args.suites) - adapters.keys() or not suites:
        raise ValueError("Unknown or empty suite selection")
    for suite in suites:
        if args.suites and suite.name not in args.suites:
            continue
        directory = work / "build" / mode / suite.name
        directory.mkdir(parents=True, exist_ok=True)
        rows = [json.loads(line, object_pairs_hook=unique_object) for line in (suite / "cases.jsonl").read_text().splitlines()]
        extra = suite / "release.jsonl"
        if args.release and extra.exists():
            rows.extend(json.loads(line, object_pairs_hook=unique_object) for line in extra.read_text().splitlines())
        if not rows:
            raise ValueError(suite)
        failure_path = suite / "failures.jsonl"
        isolated = [json.loads(line, object_pairs_hook=unique_object) for line in failure_path.read_text().splitlines()] if failure_path.exists() else []
        traps = suite / "debug-traps.jsonl"
        if not args.release and traps.exists():
            isolated.extend(json.loads(line, object_pairs_hook=unique_object) for line in traps.read_text().splitlines())
        for row in rows + isolated:
            if not row["id"].startswith(suite.name + ".") or row["id"] in seen or set(row) != {"id","input","expected"}:
                raise ValueError(row["id"])
            seen.add(row["id"])
        payload = "".join(canonical(r["input"]) + "\n" for r in rows)
        os.environ["LLVM_PROFILE_FILE"] = str(directory / "run.profraw")
        try:
            origins = []
            if args.candidate:
                cmd = [args.candidate.resolve(), suite.name]
            else:
                binary, origins = compile_suite(suite, args.source, directory, hashes, args.release)
                if args.prepare:
                    print(binary)
                    return
                cmd = [binary]
            runs = [execute(cmd, input=payload, timeout=60, cwd=directory).splitlines() for _ in range(2)]
            for run in runs:
                verify(rows, run)
                for row in isolated:
                    verify_failure(cmd, directory, row, args.candidate, origins)
            detail = ""
            if not args.candidate:
                lines = coverage(directory, cmd[0], origins)
                for key, hit in lines.items():
                    covered[key] = covered.get(key, False) or hit
                detail = f" {sum(lines.values())}/{len(lines)} extracted lines"
                results.append([suite.name, len(rows) + len(isolated), sum(lines.values()), len(lines)])
            print(suite.name, len(rows) + len(isolated), "passed twice", detail, flush=True)
        except (subprocess.SubprocessError, ValueError) as error:
            print(suite.name, error, flush=True)
            failed.append(suite.name)
    if failed:
        raise SystemExit("Failed suites: " + ", ".join(failed))
    if covered:
        print(len({p for p, _ in covered}), "source files sampled,", sum(covered.values()), "/", len(covered), "unique instrumented lines in extracts")
        with (work / f"{mode}-coverage.csv").open("w") as f:
            writer = csv.writer(f, lineterminator="\n")
            writer.writerow(["source", "line", "hit"])
            writer.writerows([p, n, int(hit)] for (p,n),hit in sorted(covered.items()))
        with (work / f"{mode}-summary.csv").open("w") as f:
            writer = csv.writer(f, lineterminator="\n")
            writer.writerow(["suite", "cases", "lines_hit", "instrumented_extract_lines"])
            writer.writerows(results)
    print(len(seen), "unique cases passed")


if __name__ == "__main__":
    main()
