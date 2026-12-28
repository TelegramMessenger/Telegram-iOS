import csv
import json
from pathlib import Path
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
from bounded.snapshot import verify_at
from verify_current import base, digest, discovery, fingerprint, inputs, require


def historical_ids():
    with (base / "current/evidence.csv").open() as stream:
        return sorted(row["target"] + "/" + row["test"] for row in csv.DictReader(stream)
                      if row["phase"] in ("ordinary", "traps", "idle"))


def bounded_receipts():
    return {name: digest(base / "bounded" / name) for name in ("snapshot.json", "initial.json", "final.json", "publication.json")}


def validate(record, current):
    require(record["bounded"] == bounded_receipts(), "historical evidence changed")
    require(record["inputs"] == fingerprint(current), "stale contract inputs")
    before = record["before"]
    require(set(before) == paths and all(before[k] != current[k] for k in paths), "unexpected fixture changes")
    prior = verify_at({**current, **before})
    require(prior == json.loads((base / "bounded/final.json").read_text())["inputs"], "bounded receipt mismatch")
    previous = historical_ids()
    require(fingerprint(previous) == prior["linked"], "historical discovery changed")
    additions = record["added"]
    require(additions == sorted(set(additions) - set(previous)) and additions, "invalid new IDs")
    require(fingerprint(sorted(previous + additions)) == record["linked"], "linked discovery changed")
    return record


def chain():
    record = json.loads((base / "ordering/snapshot.json").read_text())
    current = inputs()
    require(fingerprint(current) == record["inputs"], "stale ordering inputs")
    require(set(record["before"]) == {"Roadmap/files.csv", "SwiftTests/TelegramCoreRustTests/LinkedCallsRinging.swift",
                                      "SwiftTests/TelegramCoreRustTests/OfflineAccountCase.swift"}, "unexpected ordering changes")
    prior = validate(json.loads((here / "snapshot.json").read_text()), {**current, **record["before"]})
    require(record["linked"] == prior["linked"], "ordering discovery changed")
    return record, prior


def verify_historical():
    return chain()[1]


def verify():
    record, prior = chain()
    return {**record, "added": prior["added"]}


def capture(root):
    old = json.loads((root / "before.json").read_text())
    current = inputs()
    require(old.keys() == current.keys(), "input inventory changed")
    linked = discovery(root, "linked")
    record = dict(bounded=bounded_receipts(), before={k: old[k] for k in sorted(old) if old[k] != current[k]},
                  inputs=fingerprint(current), linked=fingerprint(linked),
                  added=sorted(set(linked) - set(historical_ids())))
    validate(record, current)
    with (here / "snapshot.json").open("x") as stream:
        json.dump(record, stream, indent=2)
        stream.write("\n")


paths = {
    "SwiftTests/TelegramCoreRustTests/AdAndPinNetworkContracts.swift",
    "SwiftTests/TelegramCoreRustTests/LinkedFolders.swift",
    "SwiftTests/TelegramCoreRustTests/LinkedMsgmoreScheduled.swift",
    "SwiftTests/TelegramCoreRustTests/LinkedPendingSendUpdates.swift",
    "SwiftTests/TelegramCoreRustTests/LinkedStatemoreDrafts.swift",
    "tests/linked/folders.rs",
    "tests/linked/msgmore_scheduled.rs",
    "tests/linked/pending_send_updates.rs",
    "tests/linked/pins.rs",
    "tests/linked/statemore_drafts.rs",
}


if __name__ == "__main__":
    if len(sys.argv) == 2:
        capture(Path(sys.argv[1]))
    print(verify()["inputs"])
