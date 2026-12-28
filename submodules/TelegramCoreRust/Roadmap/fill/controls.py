import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

faults = ("unchanged", "missing-first", "lost-anchors", "early-second", "no-pause", "wrong-delay",
          "duplicate-request", "timer-retained", "first-repeated", "before-release", "missing-second",
          "still-open", "late-first", "late-second", "wrong-anchor", "missing-retry")


def replay(suite):
    name, inputs, outputs = json.loads(Path(os.environ["TRACE_FILE"]).read_text())
    if suite != name or inputs != [json.loads(line) for line in sys.stdin]:
        raise ValueError("fixture changed")
    result, = outputs
    fault = os.environ["FAULT"]
    trace = result["trace"]
    rpc = result["rpc"]["messages.search"]
    if fault == "wrong-anchor":
        rpc[1][44] ^= 1
    elif fault == "missing-retry":
        rpc.pop()
    elif fault in ("no-pause", "wrong-delay", "duplicate-request"):
        index = {"no-pause": 0, "wrong-delay": 1, "duplicate-request": 2}[fault]
        trace[4][index] = 0 if fault == "no-pause" else trace[4][index] + 1
    elif fault == "lost-anchors":
        trace[2] = trace[9]
    elif fault == "still-open":
        trace[9] = trace[2]
    elif fault != "unchanged":
        index = {"missing-first": 1, "early-second": 3, "timer-retained": 5, "first-repeated": 6,
                 "before-release": 7, "missing-second": 8, "late-first": 10, "late-second": 11}[fault]
        trace[index] = 0 if fault.startswith("missing") else trace[index] + 1
    print(json.dumps(result))


def run(binary, trace):
    from freeze import require, sparse
    rows = {}
    with tempfile.TemporaryDirectory(dir=binary.parent) as temp:
        adapter = Path(temp) / "replay"
        adapter.write_text("#!" + sys.executable + "\n" + Path(__file__).read_text())
        adapter.chmod(0o700)
        for fault in faults:
            env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
            env.update(TELEGRAM_CORE_CANDIDATE=str(adapter), TRACE_FILE=str(trace), FAULT=fault)
            job = subprocess.run([binary, "--exact", sparse], env=env, text=True,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
            if fault == "unchanged":
                require(job.returncode == 0 and f"test {sparse} ... ok" in job.stdout, job.stdout)
            else:
                require(job.returncode == 101 and f"test {sparse} ... FAILED" in job.stdout and
                        "assertion `left == right` failed" in job.stdout, job.stdout)
            rows[fault] = [job.returncode, hashlib.sha256(job.stdout.encode()).hexdigest()]
    return rows


if __name__ == "__main__":
    if len(sys.argv) == 2:
        replay(sys.argv[1])
    else:
        print(json.dumps(run(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]).resolve(strict=True)), indent=2))
