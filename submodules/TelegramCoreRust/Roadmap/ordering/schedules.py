import json
import os
from pathlib import Path
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
from contracts.snapshot import chain, digest, require
from measure import launch, finish
from run import cases, names
from sensitivity import check


def groups():
    for phase in ("control", "focus"):
        yield from cases(phase)
    for i in range(5):
        yield [(f"stress-{i}-{label}", label) for label in ("slow", "coalesced", "folder", "events", "original", "both")]


def run(root):
    chain()
    previous = json.loads((here.parent / "bounded/final.json").read_text())
    require(digest(root / "bounded") == previous["binary"], "unexpected bounded probe")
    os.environ["SWIFT_BACKTRACE"] = "enable=yes,threads=crashed,registers=none,images=none,interactive=no"
    codes = []
    for batch in groups():
        jobs = [launch(root, directory, [str(root / "bounded"), "--exact", names[label]]) for directory, label in batch]
        codes.extend(finish(job) for job in jobs)
    with (root / "controls.json").open("x") as stream:
        json.dump(check(root), stream, indent=2)
    return int(any(codes))


if __name__ == "__main__":
    sys.exit(run(Path(sys.argv[1]).resolve(strict=True)))
