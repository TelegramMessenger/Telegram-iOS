from pathlib import Path
import subprocess
import sys

from schedules import chain, require, launch, finish
from contracts.snapshot import historical_ids
from reconcile import cargo_rows
from measure import offline


def tests():
    current, prior = chain()
    keys = [name.removeprefix("linked/") for name in historical_ids() + prior["added"] if name.startswith("linked/")]
    modules = {"calls_accepting", "calls_confirming", "calls_dialing", "calls_invites", "calls_lifecycle",
               "calls_ringing", "calls_switching", "calls_updates", "r7_calls", "r7_folders", "folders",
               "peers_filter_sync", "peersmore_filters", "z7_filters"}
    return sorted(keys), sorted(key for key in keys if key.split("::")[0] in modules)


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve(strict=True)
    binary, = [path for path in (root / "cargo/debug/deps").glob("linked-*") if not path.suffix]
    keys, selected = tests()
    listing = subprocess.check_output(["sandbox-exec", "-p", offline, binary, "--list"], text=True)
    require(sorted(row[:-6] for row in listing.splitlines() if row.endswith(": test")) == keys, "linked discovery")
    code = finish(launch(root, "neighbors", [str(binary), "--test-threads=5", "--exact", *selected]))
    rows = cargo_rows(root / "neighbors/cargo.log", False)
    require(rows == {("linked", key): "ok" for key in selected}, "neighbor failure")
    sys.exit(code)
