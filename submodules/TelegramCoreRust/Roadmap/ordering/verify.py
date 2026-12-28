import json
from pathlib import Path
import sys

from schedules import digest, groups, here, names, require, chain
from neighbors import tests
from reconcile import cargo_rows
from sensitivity import faults


def summarize(root, directory, label):
    path = root / directory
    result = json.loads((path / "result.json").read_text())
    require(result["command"][1:] == ["--exact", names[label]], directory)
    log = path / "cargo.log"
    passed = result["exit"] == 0
    require(f'test {names[label]} ... {"ok" if passed else "FAILED"}' in log.read_text(), directory)
    row = dict(exit=result["exit"], log=digest(log))
    if label in ("slow", "coalesced", "folder"):
        trace = path / "observations/probes" / names[label].replace("::", ".")
        if trace.exists():
            output = json.loads(trace.read_text().splitlines()[-1])[2][0]
            if label == "slow":
                row["events"] = [e[4][1] if e[3] == "watch.enter" else e[3] for e in output["callEvents"]
                                 if e[3] in ("watch.enter", "pause.enter", "discard.delivered", "pause.exit")]
            else:
                row["folder"] = {key: output[key] for key in ("pullQueued", "foreignCleaned", "foreignLeft",
                                                             "pulls", "foreignPresentAtFirstPull", "completedInTime")}
    return row


def collect(root):
    pins, prior = chain()
    fixed = root / "fixed"
    old = {f"{label}-{i}": summarize(root / "old", f"{label}-{i}", label)
           for i in range(3) for label in ("slow", "coalesced", "folder")}
    rows = {key: summarize(fixed, key, label) for group in groups() for key, label in group}
    neighbors = cargo_rows(root / "neighbors/cargo.log", False)
    binary = "TelegramCoreRustPackageTests.xctest/Contents/MacOS/TelegramCoreRustPackageTests"
    return dict(inputs=pins["inputs"], before=prior["inputs"], old=old, fixed=rows, replay=json.loads((root / "replay.json").read_text()),
                old_bundle=digest(root / binary), bundle=digest(root / "swiftpm/debug" / binary),
                probe=digest(fixed / "bounded"), old_probe=digest(root / "bounded"),
                controls=json.loads((fixed / "controls.json").read_text()),
                neighbors={name: status for (_, name), status in neighbors.items()},
                neighbor_exit=json.loads((root / "neighbors/result.json").read_text())["exit"],
                neighbor_log=digest(root / "neighbors/cargo.log"))


def check(report):
    pins, prior = chain()
    require(report["inputs"] == pins["inputs"] and report["before"] == prior["inputs"], "wrong inputs")
    previous = json.loads((here.parent / "bounded/final.json").read_text())
    require(report["probe"] == previous["binary"], "wrong probe")
    require(report["controls"] == {name: {"unchanged": 0, **dict.fromkeys(changes, 101)}
                                    for name, changes in faults.items()}, "replay controls")
    require(report["neighbor_exit"] == 0 and report["neighbors"] == dict.fromkeys(tests()[1], "ok"), "neighbors")
    sequence = ["requesting", "requesting", "requesting.ringing", "pause.enter", "discard.delivered",
                "pause.exit", "dropping", "terminated"]
    require(report["replay"] == {name: row["exit"] for name, row in report["old"].items()}, "old replay changed")
    for i in range(3):
        old = report["old"][f"slow-{i}"]
        require(old["exit"] == 101 and old["events"].index("terminated") < old["events"].index("dropping"), old)
        old = report["old"][f"coalesced-{i}"]
        require(old["exit"] == 101 and old["folder"]["pulls"] == 0, old)
    rows = report["fixed"]
    require(set(rows) == {key for group in groups() for key, _ in group}, "schedule inventory")
    for group in groups():
        for key, label in group:
            row = rows[key]
            require(row["exit"] == 0 and len(row["log"]) == 64, (key, row))
            if label == "slow":
                require(row["events"] == sequence, row)
            if label in ("coalesced", "folder"):
                require(row["folder"] == dict(pullQueued=True, foreignCleaned=True, foreignLeft=0, pulls=1,
                                              foreignPresentAtFirstPull=False, completedInTime=True), row)
    print(len(rows), "schedules,", len(report["neighbors"]), "neighbors,", sum(map(len, faults.values())), "faults")


if __name__ == "__main__":
    destination = here / "results.json"
    if len(sys.argv) == 2:
        result = collect(Path(sys.argv[1]).resolve(strict=True))
        with destination.open("x") as stream:
            json.dump(result, stream, indent=2, sort_keys=True)
            stream.write("\n")
    check(json.loads(destination.read_text()))
