import json
import sys

from run import cases
from sensitivity import faults
from snapshot import here, require, verify


def read(name):
    return json.loads((here / name).read_text())


def check():
    pins = verify()
    failures = []
    report = read("final.json")
    require(report["inputs"] == pins, "fixture changed")
    expected = [folder for phase in ("control", "focus") for batch in cases(phase) for folder, _ in batch]
    rows = report["results"]
    require([row["schedule"] for row in rows] == expected, "missing or repeated execution")
    require(report["controls"] == {
        name: {"unchanged": 0, **dict.fromkeys(changes, 101)}
        for name, changes in faults.items()
    }, "observation controls changed")
    for row in rows:
        require(len(row["log"]) == 64, "missing log digest")
        if row["exit"] != 0:
            failures.append(row["schedule"])
    publications = read("publication.json")
    require(publications["probe"] == pins["supplemental"]["ads.rs"], "wrong publication probe")
    runs = publications["runs"]
    require([r["run"] for r in runs] == [f"publication-{i}-{j}" for i in range(3) for j in range(4)],
            "incomplete publication run")
    require(rows[0]["exit"] == 0 and rows[0]["timeline"], "missing publication baseline")
    for row in runs:
        require(row["exit"] == 0 and row["events"] == rows[0]["timeline"], row["run"])
    print(f"{len(rows) - len(failures)}/{len(rows)} schedules passed, 12 matched timelines")
    print("Failed schedules", failures)
    return int(bool(failures))


if __name__ == "__main__":
    sys.exit(check())
