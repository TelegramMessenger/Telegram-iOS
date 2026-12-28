import argparse
from collections import Counter
import csv
import os
from pathlib import Path
import subprocess

from reconcile import cargo_rows


def run(binary, root, filters, rounds, threads):
    if "TELEGRAM_CORE_CANDIDATE" in os.environ or "TELEGRAM_CORE_SIMULATOR" in os.environ:
        raise ValueError("This run requires the macOS reference bundle")
    if not Path(os.environ["TELEGRAM_CORE_LINKED_BUNDLE"]).is_dir():
        raise ValueError("No linked reference bundle")
    root.mkdir(parents=True, exist_ok=False)
    listing = root / "discovery.log"
    with listing.open("w") as stream:
        subprocess.run([binary, "--list", *filters], stdout=stream, check=True)
    expected = cargo_rows(listing, True)
    for pattern in filters:
        if not any(pattern in name for _, name in expected):
            raise ValueError(f"Unmatched test filter {pattern}")
    failed = False
    with (root / "attempts.csv").open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["round", "test", "result", "exit"])
        for index in range(1, rounds + 1):
            log = root / f"round-{index}.log"
            env = dict(os.environ, TELEGRAM_CORE_PROFILES=str(root / f"profiles-{index}"))
            with log.open("w") as out:
                result = subprocess.run([binary, f"--test-threads={threads}", *filters], env=env,
                                        stdout=out, stderr=subprocess.STDOUT)
            try:
                observed = cargo_rows(log, False)
            except ValueError as error:
                print(error, flush=True)
                observed = {}
            for key in sorted(expected.keys() | observed.keys()):
                status = observed.get(key, "missing") if key in expected else "unexpected"
                writer.writerow([index, key[1], status, result.returncode])
                if status != "ok" or result.returncode != 0:
                    failed = True
            stream.flush()
            print(index, dict(Counter(observed.values())), "exit", result.returncode, flush=True)
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("root", type=Path)
    parser.add_argument("filters", nargs="+")
    parser.add_argument("--rounds", type=int, default=10)
    parser.add_argument("--threads", type=int, default=8)
    args = parser.parse_args()
    if args.rounds < 1 or args.threads < 1:
        parser.error("Specify positive rounds and threads")
    run(args.binary.resolve(strict=True), args.root.resolve(), args.filters, args.rounds, args.threads)
