import json
from pathlib import Path
import sys

from run import finish, launch, names, verify


def check(root):
    snapshot = verify()
    rows = []
    for batch in range(3):
        jobs = [launch(root, f"publication-{batch}-{i}", [str(root / "bounded"), "--exact", names["ads"]])
                for i in range(4)]
        for job in jobs:
            code = finish(job)
            path = job[1]
            row = {"run": path.name, "exit": code}
            trace = path / "observations/probes" / names["ads"].replace("::", ".")
            if trace.exists():
                row["events"] = json.loads(trace.read_text().splitlines()[0])[2][0]["timeline"]
            rows.append(row)
    with (root / "publication.json").open("x") as stream:
        json.dump({"probe": snapshot["supplemental"]["ads.rs"], "runs": rows}, stream, indent=2)
        stream.write("\n")
    return int(any(row["exit"] or "events" not in row for row in rows))


if __name__ == "__main__":
    sys.exit(check(Path(sys.argv[1]).resolve(strict=True)))
