import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

from .variants import results


def check(bundle, executable, folder, name, timeout):
    home = folder / name
    tmp = home / "tmp"
    for path in (tmp, home / "Documents", home / "Library" / "Caches"):
        path.mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home),
               TELEGRAM_CORE_TEST_HOME=str(home), TMPDIR=str(tmp), TMP=str(tmp), TEMP=str(tmp),
               LLVM_PROFILE_FILE=str(tmp / "%p.profraw"))
    env.pop("XCTestConfigurationFilePath", None)
    suite = f"TelegramCoreRustTests.{name}"
    start = time.monotonic()
    with (home / "test.log").open("w") as log:
        process = subprocess.run([executable, "-XCTest", suite, bundle], cwd=home, env=env,
                                 stdout=log, stderr=subprocess.STDOUT, timeout=timeout)
    with (home / "test.log").open(errors="replace") as log:
        observed = results(log)
    if process.returncode != 0 or any(status != "passed" or case.split(".")[0] != name
                                      for case, status in observed.items()):
        raise ValueError("failed, skipped or unexpected tests")
    return len(observed), time.monotonic() - start


def inventory(lines):
    methods = {}
    for line in lines:
        name = line.strip()
        if not name.startswith("TelegramCoreRustTests."):
            continue
        match = re.fullmatch(r"TelegramCoreRustTests\.([A-Za-z_][A-Za-z_0-9]*)/([^/\s]+)", name)
        if not match:
            raise ValueError(f"Malformed XCTest identifier: {name}")
        suite, method = match.groups()
        names = methods.setdefault(suite, set())
        if method in names:
            raise ValueError(f"Duplicate XCTest identifier: {name}")
        names.add(method)
    if not methods:
        raise ValueError("No TelegramCoreRustTests methods discovered")
    return methods


def audit(folder, methods):
    observed = set()
    for log in folder.glob("*/test.log"):
        with log.open(errors="replace") as stream:
            records = results(stream)
        for name, status in records.items():
            if name in observed or name.split(".")[0] != log.parent.name or status != "passed":
                raise ValueError(f"Unexpected group result: {name} {status}")
            observed.add(name)
    expected = {f"{suite}.{method}" for suite, names in methods.items() for method in names}
    if observed != expected:
        raise ValueError(f"Missing: {sorted(expected - observed)}. Unexpected: {sorted(observed - expected)}")
    return len(observed)


def main():
    parser = argparse.ArgumentParser(description="Run selected offline suites in separate processes using one built macOS XCTest bundle.")
    parser.add_argument("bundle", type=Path)
    parser.add_argument("suites", nargs="*")
    parser.add_argument("--inventory", type=Path, help="Run and verify every method in a SwiftPM test list")
    parser.add_argument("--xctest", default="xctest")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--timeout", type=int, default=90)
    args = parser.parse_args()
    if bool(args.inventory) == bool(args.suites):
        parser.error("Provide either explicit suites or --inventory")
    if args.inventory:
        methods = inventory(args.inventory.read_text().splitlines())
        args.suites = sorted(methods)
    if not args.bundle.is_dir() or args.jobs < 1 or args.timeout < 1:
        parser.error("Provide an existing bundle and positive jobs and timeout")
    if len(set(args.suites)) != len(args.suites) or any(not re.fullmatch("[A-Za-z_][A-Za-z_0-9]*", name) for name in args.suites):
        parser.error("Provide unique unqualified XCTest class names")
    args.out.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(dir=args.out.resolve(), prefix="run-"))
    print(folder, flush=True)
    failures = 0
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        tasks = {pool.submit(check, args.bundle.resolve(), args.xctest, folder, name, args.timeout): name for name in args.suites}
        for task in as_completed(tasks):
            try:
                count, elapsed = task.result()
                print(f"{tasks[task]} passed {count} in {elapsed:.2f}s", flush=True)
            except (OSError, ValueError, subprocess.TimeoutExpired) as error:
                failures += 1
                print(f"{tasks[task]} failed ({error}). See {folder / tasks[task] / 'test.log'}", flush=True)
    if failures:
        raise SystemExit(1)
    if args.inventory:
        print(f"Verified {audit(folder, methods)} methods across {len(methods)} classes")


if __name__ == "__main__":
    main()
