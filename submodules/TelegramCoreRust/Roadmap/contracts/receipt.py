import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from contracts.snapshot import here, historical_ids, verify_historical
from reconcile import cargo_rows
from verify_current import digest, require


def receipt(root):
    pins = verify_historical()
    result = {"inputs": pins["inputs"], "changes": digest(here / "changes.json"), "runs": {}}
    for phase in ("serial", "parallel", "repeat", "neighbors"):
        path = root / phase
        rows = cargo_rows(path / "cargo.log", False)
        run = json.loads((path / "result.json").read_text())
        result["runs"][phase] = dict(exit=run["exit"], log=digest(path / "cargo.log"),
            tests={name: status for (target, name), status in rows.items()})
    result["controls"] = json.loads((root / "controls.json").read_text())
    return result


def check(data):
    pins = verify_historical()
    changes = json.loads((here / "changes.json").read_text())
    require(data["inputs"] == pins["inputs"] and data["changes"] == digest(here / "changes.json"), "stale receipt")
    added = {key.removeprefix("linked/") for key in pins["added"]}
    modules = {key.split("::")[0] for key in pins["added"]}
    neighbors = {key.removeprefix("linked/") for key in historical_ids() if key.split("::")[0] in modules}
    require(set(data["runs"]) == {"serial", "parallel", "repeat", "neighbors"}, "incomplete schedules")
    for phase, run in data["runs"].items():
        expected = neighbors if phase == "neighbors" else added
        require(run["exit"] == 0 and run["tests"] == dict.fromkeys(expected, "ok"), phase)
    require(set(data["controls"]) == set(changes) == added, "missing replay")
    for name, case in data["controls"].items():
        require(set(case["checks"]) == {"unchanged", *changes[name]}, name)
        for fault, row in case["checks"].items():
            require(row["accepted"] and row["exit"] == (0 if fault == "unchanged" else 101), (name, fault))
    return len(added), len(neighbors), sum(map(len, changes.values()))


if __name__ == "__main__":
    destination = here / "results.json"
    if len(sys.argv) == 2:
        with destination.open("x") as stream:
            json.dump(receipt(Path(sys.argv[1])), stream, indent=2)
            stream.write("\n")
    focused, neighbors, faults = check(json.loads(destination.read_text()))
    print(focused, "focused IDs,", neighbors, "neighbors,", faults, "faults")
