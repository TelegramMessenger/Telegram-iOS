import json
import sys
from pathlib import Path

from run import cases, names
from snapshot import verify, require, digest


def record(root):
    results = []
    for phase in ("control", "focus"):
        for batch in cases(phase):
            for folder, label in batch:
                path = root / folder
                result = json.loads((path / "result.json").read_text())
                require(result["command"][1:] == ["--exact", names[label]], folder)
                log = (path / "cargo.log").read_text()
                passed = result["exit"] == 0
                require(not passed or f"test {names[label]} ... ok" in log, folder)
                row = dict(schedule=folder, exit=result["exit"], log=digest(path / "cargo.log"))
                if label in ("slow", "coalesced", "ads"):
                    trace = path / "observations/probes" / names[label].replace("::", ".")
                    if trace.exists():
                        data = json.loads(trace.read_text().splitlines()[0])[2][0]
                        if label == "slow":
                            row["states"] = [e[4][1] for e in data["callEvents"] if e[3] == "watch.enter"]
                        elif label == "ads":
                            row["timeline"] = data["timeline"]
                        else:
                            row["folder"] = {k: data[k] for k in ("beforeOutboxRead", "after", "pulls", "completedInTime")}
                results.append(row)
    return dict(inputs=verify(), binary=digest(root / "bounded"), results=results,
                controls=json.loads((root / "controls.json").read_text()))


if __name__ == "__main__":
    report = record(Path(sys.argv[1]))
    with Path(sys.argv[2]).open("x") as stream:
        json.dump(report, stream, indent=2)
        stream.write("\n")
    sys.exit(int(any(row["exit"] for row in report["results"])))
