import argparse
import csv
import json
import os
from pathlib import Path
import subprocess
import sys

from reconcile import cargo_rows

base = Path(__file__).resolve().parent
targets = ["linked", "composer", "reply_record", "secret_state", "suggested_post", "transcription"]
idle = "netmore_manager::idle_worker_expires_while_a_busy_target_retains_its_worker"
offline = "(version 1)(allow default)(deny network*)"
local = offline + '(allow network-bind network-inbound (local ip "localhost:*"))(allow network-outbound (remote ip "localhost:*"))'


def stress_ids():
    with (base / "story-reaction-fix.csv").open() as stream:
        tests = [r["test"] for r in csv.DictReader(stream) if r["test"] != "process_exit"]
    if len(set(tests)) != 42 or len(tests) != 42:
        raise ValueError("Expected the original 42 stress tests")
    return tests


def launch(root, phase, command, linked=True, loopback=False):
    directory = root / phase
    directory.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
    env.update(CARGO_TARGET_DIR=str(root / "cargo"), CARGO_NET_OFFLINE="true",
               TELEGRAM_CORE_OBSERVATIONS=str(directory / "observations"))
    env["TELEGRAM_CORE_REPLAY_ROOT"] = str(root / "replay")
    if linked:
        bundle = root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest"
        env.update(TELEGRAM_CORE_LINKED_BUNDLE=str(bundle.resolve(strict=True)),
                   TELEGRAM_CORE_PROFILES=str(directory / "profiles"))
    with (directory / "cargo.log").open("x") as stream:
        process = subprocess.Popen(["sandbox-exec", "-p", local if loopback else offline, *command],
                                   env=env, stdout=stream, stderr=subprocess.STDOUT, cwd=base.parent)
    return process, directory, command


def finish(job):
    process, directory, command = job
    code = process.wait()
    (directory / "result.json").write_text(json.dumps(dict(command=command, exit=code)) + "\n")
    print(directory.name, code, flush=True)
    return code


def commands(mode):
    cargo = ["cargo", "test", "--locked", "--offline", "--no-fail-fast"]
    if mode == "linked":
        return cargo + ["--features", "linked"] + [a for t in targets for a in ("--test", t)]
    return cargo + (["--release"] if mode == "release" else [])


def main(root, phase):
    root = root.resolve(strict=True)
    mode = phase if phase in ("debug", "release") else "linked"
    cargo = commands(mode)
    if phase == "diagnostic":
        selected = ["retry_uses_the_newly_stored_hash", "a_stored_hash_takes", "exclusion_discards_only", "idle_timers_arm", "canceled_requests_stay",
                    "disposing_a_request_with_no_worker", "dropping_the_folder_list", "album_order_validates",
                    "a_held_viewer_page"]
        return finish(launch(root, phase, cargo[:7] + ["--test", "linked", "--", "--test-threads=3", *selected]))
    if phase == "stress":
        results = [finish(launch(root, f"stress-{i}", cargo[:7] + ["--test", "linked", "--", "--test-threads=8", "--exact", *stress_ids()])) for i in range(1, 4)]
        return int(any(results))
    linked = mode == "linked"
    if finish(launch(root, mode + "-list", cargo + ["--", "--list"], linked)):
        return 1
    cargo_rows(root / (mode + "-list") / "cargo.log", True)
    if not linked:
        results = [
            finish(launch(root, mode + "-replay", ["python3", "-B", "run.py", *([] if mode == "debug" else ["--release"])], False)),
            finish(launch(root, mode, cargo + ["--", "--test-threads=2"], False)),
        ]
        return int(any(results))
    single = cargo[:7] + ["--test", "linked", "--"]
    timer = launch(root, "idle", single + ["--exact", idle])
    ordinary = launch(root, "ordinary", cargo + ["--", "--test-threads=5", "--skip", "_traps::", "--skip", idle], loopback=True)
    traps = launch(root, "traps", single + ["--test-threads=1", "_traps::"])
    return int(any([finish(ordinary), finish(traps), finish(timer)]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("phase", choices=["diagnostic", "linked", "stress", "debug", "release"])
    args = parser.parse_args()
    sys.exit(main(args.root, args.phase))
