import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit


def reject_mutants():
    source = (audit.root / "Probes/WorldBounds.lean").read_text()
    name = "integrated_current_page_waits_for_listed_channel_settlement_and_hole_closure"
    mutations = [
        ("hole", ".page channels hole => some (.firstPage channels hole)", ".page channels _ => some (.firstPage channels false)"),
        ("pending", "toJson (p.pending.map (·.id))", "toJson ([] : List Nat)"),
        ("clock", ".tick wall up connected => some (.tick ⟨wall, up, connected⟩)", ".tick wall up _ => some (.tick ⟨wall, up, up⟩)"),
        ("position", ".observe i => some (.observe i)", ".observe _ => some (.observe 0)"),
    ]
    deps = audit.work / "target/debug/deps"
    serde, = deps.glob("libserde_json-*.rlib")
    with tempfile.TemporaryDirectory(dir=audit.work) as temp:
        scratch = Path(temp)
        env = dict(os.environ, CARGO_MANIFEST_DIR=str(audit.root), CARGO_TARGET_TMPDIR=temp,
                   TMPDIR=temp, LEAN_PATH=str(audit.reference / ".lake/build/lib/lean"))
        env.pop("SYNC_CORE_CANDIDATE", None)
        env.pop("SYNC_CORE_PROBE_BIN", None)
        binary = scratch / "world_bounds"
        subprocess.run(["rustc", "--edition=2021", "--test", "tests/world_bounds.rs",
                        "-L", f"dependency={deps}", "--extern", f"serde_json={serde}", "-o", binary],
                       cwd=audit.root, env=env, check=True)
        probe = scratch / "WorldBounds.lean"
        adapter = scratch / "observe"
        adapter.write_text('#!/bin/sh\nshift\nexec lean --run "$TMPDIR/WorldBounds.lean" "$@"\n')
        adapter.chmod(0o700)
        env["SYNC_CORE_CANDIDATE"] = str(adapter)
        for label, original, replacement in [("control", "", ""), *mutations]:
            if original:
                audit.require(source.count(original) == 1, "Mutation site drift")
            probe.write_text(source.replace(original, replacement))
            result = subprocess.run([binary, "--exact", name], env=env, cwd=audit.root, text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if label == "control":
                audit.require(result.returncode == 0 and "1 passed" in result.stdout, result.stdout)
            else:
                location = "tests/world_bounds.rs"
                if label == "position":
                    location = "tests/common/sync_checks.rs"
                    audit.require("failed: observation of [301," in result.stdout, result.stdout)
                audit.require(result.returncode != 0 and "1 failed" in result.stdout and
                              f"panicked at {location}:" in result.stdout, result.stdout)
            print(label, "passed" if not original else "rejected", flush=True)


def reject_incomplete_runs():
    with tempfile.TemporaryDirectory(dir=audit.root) as temp:
        directory = Path(temp)
        audit.results_dir = directory
        program = directory / "test-output"
        for label, status, summary in [
            ("ignored", "ignored", "0 passed; 0 failed; 1 ignored; 0 measured; 0 filtered out;"),
            ("filtered", "ok", "1 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out;"),
            ("failed", "FAILED", "0 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out;"),
            ("no-trace", "ok", "1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out;"),
        ]:
            program.write_text(f"#!/bin/sh\necho 'test sample ... {status}'\necho '{summary}'\n")
            program.chmod(0o700)
            try:
                audit.run_target(("interpreter", label, str(program), ["sample"]))
            except ValueError as error:
                print(label, "rejected", str(error))
            else:
                raise ValueError("Accepted " + label)


def reject_bad_evidence():
    data = audit.snapshot()
    original = json.loads(audit.evidence.read_text())
    audit.validate(data, original)
    for label in ("missing mode", "missing ID", "stale source", "missing assertion", "changed count"):
        changed = copy.deepcopy(original)
        test = next(iter(changed["traces"]))
        if label == "missing mode":
            changed["modes"].pop()
        elif label == "missing ID":
            del changed["traces"][test]
        elif label == "stale source":
            changed["register"] = "stale"
        elif label == "missing assertion":
            changed["traces"][test].clear()
        else:
            changed["traces"][test][next(iter(changed["traces"][test]))] += 1
        try:
            audit.validate(data, changed)
        except ValueError as error:
            print(label, "rejected", str(error))
        else:
            raise ValueError("Accepted " + label)


if __name__ == "__main__":
    if sys.argv[1:] == ["world"]:
        reject_mutants()
    elif sys.argv[1:] == ["evidence"]:
        reject_bad_evidence()
        reject_incomplete_runs()
    else:
        raise SystemExit("Choose world or evidence")
