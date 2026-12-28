import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

faults = {
    "ads": ("blank", "late", "dispatch", "bytes"),
    "callback": ("registered", "delivered", "toast", "answer"),
    "both": ("reorder", "drop-state", "missing-confirm", "duplicate-discard"),
    "cleaned": ("missed-cleanup", "lost-pull", "early-pull"),
}


def perturb(label, fault, requests, results):
    row = results[0]
    if label == "ads":
        if fault == "blank":
            row["states"]["first"].pop(0)
        if fault == "late":
            row["states"]["firstLate"] = row["states"]["first"]
        if fault == "dispatch":
            row["timeline"][2:4] = reversed(row["timeline"][2:4])
        if fault == "bytes":
            packet, = [values[0] for values in row["requests"].values() if values]
            packet[0] ^= 1
    elif label == "callback":
        if fault == "registered":
            row["callbackEvents"].pop(7)
        if fault == "delivered":
            row["callbackEvents"][9:11] = reversed(row["callbackEvents"][9:11])
        if fault == "toast":
            row["trace"][0][1] = "err:generic"
        if fault == "answer":
            row["rpc"]["messages.getBotCallbackAnswer"].clear()
    elif label == "both":
        watch = row["watch"]["0"]
        if fault == "reorder":
            watch[2], watch[3] = watch[3], watch[2]
        if fault == "drop-state":
            watch.pop(2)
        if fault == "missing-confirm":
            row["payloads"]["phone.confirmCall"].pop()
        if fault == "duplicate-discard":
            row["payloads"]["phone.discardCall"].append(row["payloads"]["phone.discardCall"][0])
    elif label == "cleaned" and requests[0]["core"]:
        key, value = {
            "missed-cleanup": ("foreignCleaned", False), "stale-entry": ("foreignLeft", 1),
            "unseen-pull": ("pullQueued", False), "lost-pull": ("pulls", 0),
            "double-pull": ("pulls", 2), "early-pull": ("foreignPresentAtFirstPull", True),
            "late-cleanup": ("completedInTime", False),
        }[fault]
        row[key] = value


def replay(suite):
    inputs = [json.loads(line) for line in sys.stdin]
    rows = [json.loads(line) for line in Path(os.environ["TRACE"]).read_text().splitlines()]
    outputs, = [o for s, i, o in rows if s == suite and i == inputs]
    if os.environ["FAULT"] != "unchanged":
        perturb(os.environ["LABEL"], os.environ["FAULT"], inputs, outputs)
    for output in outputs:
        print(json.dumps(output))


def check(root):
    from run import names as schedules, controls as baseline
    from snapshot import require
    controls = {}
    with tempfile.TemporaryDirectory(dir=root) as temp:
        adapter = Path(temp) / "replay"
        adapter.write_text("#!" + sys.executable + "\n" + Path(__file__).read_text())
        adapter.chmod(0o700)
        for label, changes in faults.items():
            name = schedules[label]
            folder = root / f"control-0-{baseline.index(label)}-{label}"
            require(json.loads((folder / "result.json").read_text())["exit"] == 0, label)
            trace = folder / "observations/probes" / name.replace("::", ".")
            controls[label] = {}
            for fault in ("unchanged", *changes):
                env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
                env.update(TELEGRAM_CORE_CANDIDATE=str(adapter), FAULT=fault, LABEL=label, TRACE=str(trace))
                job = subprocess.run([root / "bounded", "--exact", name], env=env, text=True,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
                if fault == "unchanged":
                    require(job.returncode == 0 and f"test {name} ... ok" in job.stdout, label)
                else:
                    require(job.returncode == 101 and f"test {name} ... FAILED" in job.stdout and
                            "tests/common/mod.rs:" not in job.stdout and "panicked at " in job.stdout,
                            (label, fault, job.returncode))
                controls[label][fault] = job.returncode
    return controls


if __name__ == "__main__":
    if len(sys.argv) == 2:
        replay(sys.argv[1])
    else:
        root = Path(sys.argv[2]).resolve(strict=True)
        (root / "controls.json").write_text(json.dumps(check(root), indent=2) + "\n")
