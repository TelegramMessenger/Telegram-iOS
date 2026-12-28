from pathlib import Path
import sys
from focus import schedules
from measure import launch, finish
from snapshot import verify, require

groups = {"events": 5, "gated": 1, "fresh": 1, "folders": 2, "queued": 1, "cleaned": 1}


def names():
    for round in range(1, 4):
        yield {f"stress-{label}-{round}-{i}": label for label, n in groups.items() for i in range(n)}


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve(strict=True)
    verify()
    results = []
    for group in names():
        jobs = [launch(root, name, [str(root / "probes"), "--exact", schedules[label]]) for name, label in group.items()]
        results.extend(finish(job) for job in jobs)
    require(not any(results), "contention failures")
