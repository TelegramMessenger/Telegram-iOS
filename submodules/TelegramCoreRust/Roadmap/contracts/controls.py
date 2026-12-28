import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def replay(suite):
    cursor = Path(os.environ["CURSOR"])
    index = int(cursor.read_text())
    records = Path(os.environ["TRACE"]).read_text().splitlines()
    expected, inputs, outputs = json.loads(records[index])
    if suite != expected or inputs != [json.loads(line) for line in sys.stdin] or len(inputs) != len(outputs):
        raise ValueError("different request")
    cursor.write_text(str(index + 1))
    change = json.loads(os.environ["CHANGE"])
    if change and index == change[0]:
        _, path, value = change
        parent = outputs
        for key in path[:-1]:
            parent = parent[key]
        if parent[path[-1]] == value:
            raise ValueError("unchanged observation")
        parent[path[-1]] = value
        cursor.with_suffix(".changed").touch()
    for output in outputs:
        print(json.dumps(output))


def run(root):
    from snapshot import verify, require
    from measure import offline
    from reconcile import cargo_rows
    from verify_current import digest
    record = verify()
    changes = json.loads(Path(__file__).with_name("changes.json").read_text())
    require(sorted("linked/" + key for key in changes) == record["added"], "missing controls")
    source = root / "serial"
    passed = cargo_rows(source / "cargo.log", False)
    binary = json.loads((source / "result.json").read_text())["command"][0]
    results = {}
    with tempfile.TemporaryDirectory(dir=root) as directory:
        adapter = Path(directory) / "adapter"
        adapter.write_text("#!" + sys.executable + "\n" + Path(__file__).read_text())
        adapter.chmod(0o700)
        for name, faults in changes.items():
            require(passed["linked", name] == "ok" and faults, name)
            trace = source / "observations/linked" / name.replace("::", ".")
            results[name] = {"trace": digest(trace), "checks": {}}
            for label, change in [("unchanged", None), *faults.items()]:
                cursor = Path(directory) / "cursor"
                cursor.write_text("0")
                marker = cursor.with_suffix(".changed")
                marker.unlink(missing_ok=True)
                env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
                env.update(TELEGRAM_CORE_CANDIDATE=str(adapter), CURSOR=str(cursor), TRACE=str(trace),
                           CHANGE=json.dumps(change), RUST_BACKTRACE="0")
                job = subprocess.run(["sandbox-exec", "-p", offline, binary, "--exact", name], env=env,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60, text=True)
                site = re.search(r"panicked at (tests/linked/[^:]+:\d+:\d+):", job.stdout)
                if change is None:
                    ok = (job.returncode == 0 and f"test {name} ... ok" in job.stdout
                          and int(cursor.read_text()) == len(trace.read_bytes().splitlines()))
                else:
                    ok = (marker.exists() and job.returncode == 101 and site is not None
                          and f"test {name} ... FAILED" in job.stdout and re.search(r"^assertion .*failed", job.stdout, re.M))
                results[name]["checks"][label] = dict(exit=job.returncode, accepted=bool(ok),
                    site=site[1] if site else None, log=hashlib.sha256(job.stdout.encode()).hexdigest())
                if not ok:
                    print(name, label, job.stdout[:800])
    with (root / "controls.json").open("x") as stream:
        json.dump(results, stream, indent=2)
        stream.write("\n")
    return int(any(not row["accepted"] for case in results.values() for row in case["checks"].values()))


if __name__ == "__main__":
    if "CURSOR" in os.environ:
        replay(sys.argv[1])
    else:
        sys.exit(run(Path(sys.argv[1]).resolve(strict=True)))
