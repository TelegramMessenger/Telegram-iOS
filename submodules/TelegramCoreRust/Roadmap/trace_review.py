import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

base = Path(__file__).resolve().parent


def review(root, sweep):
    deps = root / "cargo/debug/deps"
    [library] = deps.glob("libserde_json-*.rlib")
    binary = root / "trace-checks"
    subprocess.run(["rustc", "--edition=2021", "--test", base / "trace_checks.rs", "-L", "dependency=" + str(deps),
                    "--extern", "serde_json=" + str(library), "-o", binary], check=True)
    tests = {"botweb_threads": "thread_refreshes_send_only_the_expected_discussion_packets",
             "calls_e2e": "call_cleanup_failures_do_not_mark_the_call_state_as_failed"}
    with sweep.open() as stream:
        challenges = [r for r in csv.DictReader(stream) if r["perturbation"] == "survived" and
                      r["test"].split("::")[0] in tests]
    if len(challenges) != 10:
        raise ValueError(challenges)
    traces = root / "ordinary/observations/linked"
    env = dict(os.environ, TELEGRAM_CORE_TRACE_ROOT=str(traces))
    baseline = subprocess.run([binary], env=env, text=True, stdout=subprocess.PIPE, check=True)
    if not all(f"test {name} ... ok" in baseline.stdout for name in tests.values()):
        raise ValueError(baseline.stdout)
    with (root / "extra.csv").open("x", newline="") as stream, tempfile.TemporaryDirectory(dir=root) as temp:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["test", "trace_sha256", "supplemental_test", "original", "mutation"])
        directory = Path(temp)
        for domain in tests:
            for trace in traces.glob(domain + ".*"):
                (directory / trace.name).write_bytes(trace.read_bytes())
        env["TELEGRAM_CORE_TRACE_ROOT"] = temp
        for row in challenges:
            domain, name = row["test"].split("::")
            path = directory / (domain + "." + name)
            original = path.read_bytes()
            data = json.loads(original)
            if domain == "calls_e2e":
                data[2][0]["failed"][0] = True
            else:
                packets = data[2][0]["requests"]
                if packets:
                    packets["messages.getDiscussionMessage"][0][0] = 0
                else:
                    data[2][0]["requests"] = None
            path.write_text(json.dumps(data))
            result = subprocess.run([binary, "--exact", tests[domain]], env=env, text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            path.write_bytes(original)
            if result.returncode != 101 or "assertion `left == right` failed: " + name not in result.stdout.splitlines():
                raise ValueError(result.stdout)
            writer.writerow([row["test"], hashlib.sha256(original).hexdigest(), tests[domain], "ok", "rejected"])
    print("Two Rust checks, ten individually rejected mutations on captured reference responses")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("sweep", type=Path)
    args = parser.parse_args()
    review(args.root.resolve(strict=True), args.sweep)
