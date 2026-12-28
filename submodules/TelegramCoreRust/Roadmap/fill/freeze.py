from pathlib import Path
import json
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
from verify_current import base, core, digest, fingerprint, inputs, require, tracked

changes = {"linked.py", "SwiftTests/TelegramCoreRustTests/LinkedZ4Sparse.swift", "tests/linked/z4_sparse.rs"}
sparse = "z4_sparse::lean_core_keeps_placeholders_when_fill_closes_nothing"


def verify():
    previous = json.loads((base / "freeze.json").read_text())
    record = json.loads((here / "freeze.json").read_text())
    current = inputs()
    require(record["inputs"] == fingerprint(current), "current fixture or manifest changed")
    require(set(record["before"]) == changes, "unrecognized fixture change")
    require(previous["inputs"] == fingerprint({**current, **record["before"]}), "baseline mismatch")
    require(record["linked"] == previous["linked"], "discovery changed")
    pinned = {row["path"] for row in tracked()}
    generated = {str(path.relative_to(core)): digest(path) for path in (core / "Sources").rglob("*.swift")
                 if str(path.relative_to(core)) not in pinned}
    require(previous["generated"] == generated, "generated sources changed")
    for name, value in record["controls"].items():
        require(digest(here / name) == value, name)
    return record


if __name__ == "__main__":
    if len(sys.argv) == 2:
        old = json.loads(Path(sys.argv[1]).read_text())
        previous = json.loads((base / "freeze.json").read_text())
        require(fingerprint(old) == previous["inputs"], "wrong baseline")
        current = inputs()
        require(set(old) == set(current) and {k for k in old if old[k] != current[k]} == changes, "unexpected scope")
        with (here / "freeze.json").open("x") as stream:
            json.dump(dict(inputs=fingerprint(current), linked=previous["linked"],
                           before={k: old[k] for k in sorted(changes)},
                           controls={k: digest(here / k) for k in ("diagnose.rs", "focus.py")}),
                      stream, indent=2)
            stream.write("\n")
    print(verify()["inputs"])
