from pathlib import Path
import re
import sys

from snapshot import historical_ids, verify
from measure import commands, finish, launch
from reconcile import cargo_rows
from verify_current import discovery, fingerprint, require


def run(root, phase):
    if phase == "linked-list":
        return finish(launch(root, phase, commands("linked") + ["--", "--list"]))
    record = verify()
    require(record["linked"] == fingerprint(discovery(root, "linked")), "different linked suite")
    listing = (root / "linked-list/cargo.log").read_text()
    binary, = re.findall(r"Running tests/linked.rs \((.*)\)", listing)
    ids = [name.removeprefix("linked/") for name in record["added"]]
    modules = {name.split("::")[0] for name in ids}
    if phase == "neighbors":
        ids = [name.split("/", 1)[1] for name in historical_ids()
               if name.split("::")[0] in {"linked/" + module for module in modules}]
    threads = "1" if phase == "serial" else "5"
    code = finish(launch(root, phase, [binary, "--test-threads=" + threads, "--exact", *ids]))
    rows = cargo_rows(root / phase / "cargo.log", False)
    require(set(rows) == {("linked", name) for name in ids}, "missing or extra test")
    return code or int(any(status != "ok" for status in rows.values()))


if __name__ == "__main__":
    sys.exit(run(Path(sys.argv[1]).resolve(strict=True), sys.argv[2]))
