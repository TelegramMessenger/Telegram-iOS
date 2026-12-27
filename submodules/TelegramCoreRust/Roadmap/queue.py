import csv
import hashlib
import sys
from collections import Counter, defaultdict
from pathlib import Path

base = Path(__file__).resolve().parent
astra = "gpt-6.3-astra medium"
sol = "gpt-6.2-sol high"


def inventory(root):
    groups = defaultdict(list)
    for path in sorted(root.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        name = path.relative_to(root)
        first = name.parts[0]
        if first == "Sources" and path.suffix == ".swift":
            lane = "contract"
        elif first == "Tests":
            lane = "baseline"
        elif first == "SyncCore":
            lane = "model"
        elif first in ("FlatBuffers", "FlatSerialization"):
            lane = "codec"
        else:
            lane = "build"
        data = path.read_bytes()
        groups[lane, str(name.parent)].append((str(name), len(data.splitlines()), hashlib.sha256(data).hexdigest()))
    for (lane, folder), files in sorted(groups.items()):
        batch = []
        size = 0
        for row in files:
            if batch and (size + row[1] > 1200 or len(batch) >= 6):
                yield lane, folder, batch
                size, batch = 0, []
            batch.append(row)
            size += row[1]
        yield lane, folder, batch


def generate(root):
    tasks, files, ends = [], [], []
    def add(key, deps, owner, work, scope="-"):
        tasks.append([key, " ".join(deps), owner, work, scope])
    add("PIN", [], astra, "Verify private checkout, source hashes, target and configuration manifest")
    add("FORMAT", [], astra, "Freeze case schema, comparison rules and negative controls")
    add("BUILD", ["PIN"], sol, "Run four reference suites and publish discovery, skips and raw profiles")
    add("REPLAY", ["PIN", "FORMAT"], sol, "Implement deterministic reference adapter and offline Rust reader")
    add("PILOT", ["BUILD", "REPLAY"], astra, "Approve sequence, batching, storage and RPC pilot with planted mismatches")
    for n, (lane, folder, batch) in enumerate(inventory(root), 1):
        key = f"{n:04d}"
        for row in batch:
            files.append([key, lane, *row])
        add("M"+key, ["PIN"], sol, "Map "+lane+" obligations and existing evidence", folder)
        add("T"+key, ["M"+key, "PILOT"], sol, "Implement "+lane+" acceptance packet", folder)
        add("V"+key, ["T"+key], astra, "Independently challenge "+lane+" packet and verify evidence", folder)
        ends.append("V"+key)
    for i in range(0, len(ends), 20):
        add(f"G{i//20:02}", ends[i:i+20], astra, "Reconcile ownership, missing branches and duplicate cases")
    add("JOIN", [t[0] for t in tasks if t[0].startswith("G")], sol, "Run cross-domain scenarios and rebuild coverage matrix")
    add("FREEZE", ["JOIN"], astra, "Audit gaps and sign immutable reference corpus")
    add("SWAP", ["FREEZE"], sol, "Run candidate replay, dual reads, switch and rollback drill")
    add("EXIT", ["SWAP"], astra, "Verify parity and migration criteria")
    for filename, header, rows in [
        ("files.csv", "packet lane path lines sha256", files),
        ("tasks.csv", "id depends model deliverable scope", tasks)
    ]:
        with (base / filename).open("x", newline="") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(header.split())
            writer.writerows(rows)


def read(name):
    with (base / name).open(newline="") as stream:
        return list(csv.DictReader(stream))


def check():
    rows = read("tasks.csv")
    files = read("files.csv")
    tasks = {}
    for row in rows:
        key = row["id"]
        if key in tasks or not set(row["depends"].split()) <= tasks.keys():
            raise ValueError(key)
        tasks[key] = row
    packets = {r["packet"] for r in files}
    assert len(files) == len({r["path"] for r in files})
    for prefix in "MTV":
        assert packets == {k[1:] for k in tasks if k.startswith(prefix)}
    if len(sys.argv) == 3 and sys.argv[1] == "verify":
        expected = [[f["packet"], f["lane"], f["path"], f["lines"], f["sha256"]] for f in files]
        actual = [[f"{i:04d}", lane, path, str(size), digest]
                  for i, (lane, _, batch) in enumerate(inventory(Path(sys.argv[2])), 1)
                  for path, size, digest in batch]
        if expected != actual:
            raise ValueError("Source snapshot differs from files.csv")
    state, done, owners = {}, set(), {}
    for event in read("events.csv"):
        key, status, owner, evidence = (event[k] for k in ("id","status","owner","evidence"))
        prev = state.get(key, "open")
        if status not in {"open":["claimed"], "claimed":["blocked","done","open"], "blocked":["open"], "done":[]}[prev]:
            raise ValueError(event)
        if not owner or not evidence or not set(tasks[key]["depends"].split()) <= done:
            raise ValueError(event)
        if status == "claimed":
            if key.startswith("V") and owners["T"+key[1:]] == owner:
                raise ValueError("Independent review required")
            owners[key] = owner
        elif owner != owners[key]:
            raise ValueError("Owner mismatch")
        if status == "done":
            done.add(key)
        state[key] = status
    ready = [r for k,r in tasks.items() if state.get(k,"open") == "open" and set(r["depends"].split()) <= done]
    print(len(files), Counter(r["lane"] for r in files), len(packets), "packets")
    print(len(tasks), "tasks", Counter(state.get(k,"open") for k in tasks), len(ready), "ready")
    for row in ready[:12]:
        print(row["id"], row["model"], row["deliverable"], row["scope"])


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "generate":
        generate(Path(sys.argv[2]))
    check()
