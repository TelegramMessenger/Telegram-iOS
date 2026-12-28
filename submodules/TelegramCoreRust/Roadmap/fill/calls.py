import json
from pathlib import Path
import sys

from freeze import digest, require
from measure import finish, launch

test = "calls_confirming::a_call_that_cannot_be_confirmed_is_abandoned"


def run(root):
    binary, = [p for p in (root / "cargo/debug/deps").glob("linked-*") if p.is_file() and not p.suffix]
    jobs = [launch(root, f"confirm-{i}", [str(binary), "--exact", test]) for i in range(5)]
    return [finish(job) for job in jobs]


def archive(root, dest):
    records = []
    for i in range(5):
        folder = root / f"confirm-{i}"
        log = folder / "cargo.log"
        result = json.loads((folder / "result.json").read_text())
        require(result["command"][1:] == ["--exact", test], result)
        row = dict(id=i, exit=result["exit"], log_sha256=digest(log))
        text = log.read_text()
        path = folder / "observations/linked" / test.replace("::", ".")
        if path.exists():
            suite, inputs, outputs = json.loads(path.read_text())
            require(suite == "linked-calls_confirming" and len(inputs) == len(outputs) == 1, path)
            row["trace_sha256"] = digest(path)
            row["watch"] = outputs[0]["watch"]["0"]
            row["requests"] = {m: len(values) for m, values in outputs[0]["payloads"].items()}
            if result["exit"]:
                (dest / f"calls-{i}.jsonl").write_bytes(path.read_bytes())
        if result["exit"]:
            row["error"] = [s.strip().split("/TelegramCoreRust/")[-1] for s in text.splitlines()
                            if "error: -[" in s or "panicked at" in s or s.strip().startswith(("left:", "right:"))]
        records.append(row)
    (dest / "calls.json").write_text(json.dumps(records, indent=2) + "\n")


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve(strict=True)
    if len(sys.argv) == 2:
        run(root)
    archive(root, root)
