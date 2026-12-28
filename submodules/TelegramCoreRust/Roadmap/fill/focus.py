from pathlib import Path
import json
import os
import subprocess
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
from measure import base, commands, finish, launch
from verify_current import require

case = "sparse::lean_core_keeps_placeholders_when_fill_closes_nothing"


def run(root):
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "diagnose"
    subprocess.run(["rustc", "--edition=2021", "--test", here / "diagnose.rs",
                    "-L", "dependency=" + str(deps), "--extern", "serde_json=" + str(library),
                    "-o", binary], env=dict(os.environ, CARGO_MANIFEST_DIR=str(base.parent)), check=True)
    cargo = commands("linked")[:7] + ["--test", "linked", "--"]
    diagnostic = launch(root, "range-traps", cargo + ["--show-output", "--test-threads=1", "laste_crash::"])
    results = {}
    for mode in ["poll", "signal", "round1", "round2", "round3"]:
        os.environ.pop("POLL_FIRST", None)
        if mode == "poll":
            os.environ["POLL_FIRST"] = "1"
        test = case if mode.startswith("round") else "sparse::immediate"
        jobs = [launch(root, f"{mode}-{i}", [str(binary), "--exact", test]) for i in range(5)]
        for job in jobs:
            code = finish(job)
            folder = job[1]
            index, = (folder / "profile-index").glob("*.json")
            record = json.loads(index.read_text())
            record["exit_rust"] = code
            events = record["events"]
            origin = int(events[0].split()[0])
            record["events"] = [[int(t) - origin, name] for t, name in (line.split(" ", 1) for line in events)]
            results[folder.name] = record
        (root / "focused.json").write_text(json.dumps(results, indent=2) + "\n")
    require(finish(diagnostic) == 0, "range diagnostics")
    require(all(row["exit_rust"] == 0 for k, row in results.items() if k.startswith("round")), "focused failure")


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve(strict=True))
