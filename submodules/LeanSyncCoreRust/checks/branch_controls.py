import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit
from checks import branches
from checks.guard_controls import mutant


controls = [
    ("sync", "branch_sync_domain_tokens_overlap_without_consuming_other_queues", "Account.Op.custom ", "Account.Op.custom 1"),
    ("account", "extension_overtakes_the_apps_staged_batch_commit", '["commit",5,', '["commit",99,'),
    ("account", "finishing_with_retained_state_preserves_the_prior_queue", '["dispatch",[912,913]]', '["dispatch",[912]]'),
    ("one", "prestart_gate_orders_paced_commits_and_filters_only_obsolete_holes", "chatCommit/41@71", "chatCommit/41@70"),
    ("counters", "mixed_commits_preserve_newer_reads_and_prioritize_real_fill_races", '"nextToken":2,', '"nextToken":23,'),
    ("pages", "page_order_with_total_and_offset_hints_at_both_id_edges", "2147483647..2147483646", "1..2147483646"),
    ("pages", "a_concurrent_newer_store_preserves_every_subset_of_interior_holes", "mark:9:1..8:3", "mark:9:1..8:2"),
    ("withdraw", "withdrawing_only_the_matching_preload_preserves_offer_order_until_release", "offer7", "offer8"),
]


def run():
    data = audit.snapshot()
    audit.require(data == json.loads(audit.register.read_text()), "Stale inputs")
    with tempfile.TemporaryDirectory(dir=audit.work) as temp:
        scratch = Path(temp)
        runner = scratch / "observe"
        runner.write_text(f'#!/bin/sh\nexec "{sys.executable}" -B "{Path(__file__).resolve()}" "$@"\n')
        runner.chmod(0o700)
        deps = audit.work / "target/debug/deps"
        env = dict(os.environ, ASSERTION_DIR=temp, LLVM_PROFILE_FILE=str(scratch / "%p.profraw"),
                   SYNC_CORE_PROBE_BIN=str(audit.native / "bin"))
        env.pop("SYNC_CORE_CANDIDATE", None)
        ledger = branches.table(branches.baseline)
        for suffix, name, before, after in controls:
            test = "branch_" + suffix
            case = test + "::" + name
            audit.require(case in data["tests"], case)
            dep, = [p for p in deps.glob(test + "-*.d") if f"/wrappers/{test}.rs" in p.read_text()]
            args = [dep.with_suffix(""), "--exact", name]
            expected = {branches.key(row) for row in ledger if row["isolated_test"] == case}
            directory = scratch / name / "profiles"
            directory.mkdir(parents=True)
            clean = subprocess.run(args, cwd=audit.root, env=dict(env, ASSERTION_DIR=str(directory.parent),
                                    LLVM_PROFILE_FILE=str(directory / "%p.profraw")), text=True, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT)
            audit.require(clean.returncode == 0 and "1 passed" in clean.stdout, clean.stdout)
            if expected:
                profile = directory.parent / "isolated.profdata"
                exe = ["xcrun", "llvm-profdata"] if sys.platform == "darwin" else ["llvm-profdata"]
                subprocess.run([*exe, "merge", "-sparse", directory, "-o", profile], check=True)
                _, observed = branches.native_map(data["open"], profile)
                audit.require(all(observed[k][0] for k in expected), f"Missing isolated outcomes for {case}")
            changed = subprocess.run(args, env=dict(env, SYNC_CORE_CANDIDATE=str(runner), MUTATION=json.dumps([before, after]),
                                     ASSERTION_DIR=str(directory)), cwd=audit.root, text=True, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT)
            audit.require(changed.returncode != 0 and "1 failed" in changed.stdout
                          and f"panicked at {audit.root}/tests/{test}.rs:" in changed.stdout
                          and "assertion `left == right` failed" in changed.stdout, changed.stdout[-1400:])
            print(case, "rejected", len(expected), "isolated outcomes", flush=True)
        audit.require({r["isolated_test"] for r in ledger if r["isolated_test"]} <=
                      {"branch_" + t + "::" + n for t, n, *_ in controls}, "Missing isolated controls")


if __name__ == "__main__":
    if "MUTATION" in os.environ:
        mutant()
    else:
        run()
