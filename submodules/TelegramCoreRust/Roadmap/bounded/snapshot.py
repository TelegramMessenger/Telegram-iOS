import json
from pathlib import Path
import sys

here = Path(__file__).resolve().parent
base = here.parent
sys.path.insert(0, str(base))
sys.path.insert(0, str(base / "fill"))
sys.path.insert(0, str(here))
from verify_current import digest, fingerprint, inputs, require, tracked, core

prior = base / "isolation"
allowed = {"SwiftTests/TelegramCoreRustTests/" + n + ".swift" for n in
           ("LinkedMessagesAds", "LinkedZ4EngineMisc", "LinkedCallsRinging", "LinkedR7Folders")}


def supplemental():
    return {p.name: digest(p) for p in sorted(here.glob("*.rs"))}


def verify():
    return verify_at(inputs())


def verify_at(current):
    record = json.loads((here / "snapshot.json").read_text())
    previous = json.loads((prior / "snapshot.json").read_text())
    require(digest(prior / "call.rs") == previous["supplemental"]["call.rs"], "changed inherited calls")
    require(record["inputs"] == fingerprint(current), "stale inputs")
    require(set(record["before"]) <= allowed, "unexpected change")
    require(fingerprint({**current, **record["before"]}) == previous["inputs"], "prior fixture mismatch")
    require(record["linked"] == previous["linked"], "changed discovery")
    require(record["supplemental"] == supplemental() and record["supplemental"], "supplemental schedules changed")
    pinned = {row["path"] for row in tracked()}
    generated = {str(path.relative_to(core)): digest(path) for path in (core / "Sources").rglob("*.swift")
                 if str(path.relative_to(core)) not in pinned}
    require(json.loads((base / "freeze.json").read_text())["generated"] == generated, "changed generated code")
    return record


if __name__ == "__main__":
    if len(sys.argv) == 2:
        previous = json.loads((prior / "snapshot.json").read_text())
        old = json.loads(Path(sys.argv[1]).read_text())
        current = inputs()
        require(fingerprint(old) == previous["inputs"] and old.keys() == current.keys(), "wrong baseline")
        changed = {k: old[k] for k in sorted(old) if old[k] != current[k]}
        require(changed and set(changed) <= allowed, "unexpected changes")
        with (here / "snapshot.json").open("x") as stream:
            json.dump(dict(before=changed, inputs=fingerprint(current), linked=previous["linked"],
                           supplemental=supplemental()), stream, indent=2)
            stream.write("\n")
    print(verify()["inputs"])
