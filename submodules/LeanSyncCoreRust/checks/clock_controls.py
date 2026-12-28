import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit
from checks.guard_controls import mutant


controls = [
    ("page", "restarted_chain_ignores_old_page_and_cap_then_orders_live_completion_at_deadline",
     "Launch Step Timers", '"cap/0"', '"cap/1"'),
    ("page", "live_page_precedes_both_overdue_caps_on_one_connected_jump",
     "Timers Step", '["end","cap/0","cap/1"]', '["cap/0","cap/1","end"]'),
    ("page", "host_page_replacement_and_prestart_reset_survive_wall_jumps",
     "Boundary Host Start Coordinator Hold", '"channel/0/43"', '"channel/1/43"'),
    ("page", "stale_delivery_updates_the_untagged_page_but_only_the_live_marker_commits",
     "Launch Step", '"page/42/true"', '"page/42/false"'),
    ("page", "a_marker_accepted_before_the_restart_runs_is_already_untagged_in_the_queue",
     "Launch Coordinator Step", '["launch","end"]', '["launch"]'),
    ("hold", "one_page_hands_back_only_newly_visible_reset_reads_during_wall_jumps",
     "Hold Coordinator", 'read/1/27', 'read/1/41'),
    ("hold", "one_uptime_timer_fires_offline_while_the_connected_cap_keeps_all_domains_held",
     "Timers Hold", 'wake/-/57', 'wake/-/56'),
    ("hold", "one_connected_cap_releases_all_domains_before_uptime_and_ignores_a_duplicate",
     "Boundary Hold Timers", 'offer/validate/10/3', 'offer/validate/10/4'),
    ("refresh", "foreground_at_retry_wall_deadline_fires_retry_and_shortens_period_during_priority_hold",
     "Step Timers", "refresh:5:up:300:1400:7", "refresh:5:up:500:1400:7"),
    ("refresh", "foreground_after_wall_rollback_keeps_retry_and_period_uptime_deadlines_while_page_is_pending",
     "Step Timers", "wake:500:210", "wake:600:210"),
]


def run():
    data = audit.snapshot()
    audit.require(data == json.loads(audit.register.read_text()), "Stale clock inputs")
    cases = {f"clock_{target}::{test}" for target, test, *_ in controls}
    modules = {"SyncCore/One/" + name + ".lean" for _, _, names, *_ in controls for name in names.split()}
    audit.require(len(cases) == len(controls) and cases == {t for t in data["tests"] if t.startswith("clock_")},
                  "Clock test mismatch")
    audit.require(modules == {m for m in data["open"] if m.startswith("SyncCore/One/")}, "Clock scope mismatch")
    with tempfile.TemporaryDirectory(dir=audit.work) as temp:
        runner = Path(temp) / "observe"
        runner.write_text(f'#!/bin/sh\nexec "{sys.executable}" -B "{Path(__file__).resolve()}" "$@"\n')
        runner.chmod(0o700)
        for suffix, name, _, before, after in controls:
            target = "clock_" + suffix
            dep, = [f for f in (audit.work / "target/debug/deps").glob(target + "-*.d")
                    if f"/wrappers/{target}.rs" in f.read_text()]
            args = [dep.with_suffix(""), "--exact", name]
            env = dict(os.environ, SYNC_CORE_PROBE_BIN=str(audit.native / "bin"), ASSERTION_DIR=temp,
                       LLVM_PROFILE_FILE=str(Path(temp) / "%p.profraw"))
            env.pop("SYNC_CORE_CANDIDATE", None)
            clean = subprocess.run(args, cwd=audit.root, env=env, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, text=True)
            audit.require(clean.returncode == 0 and "1 passed" in clean.stdout, clean.stdout[-1200:])
            changed = subprocess.run(args, cwd=audit.root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     text=True, env=dict(env, SYNC_CORE_CANDIDATE=str(runner),
                                                         MUTATION=json.dumps([before, after])))
            audit.require(changed.returncode != 0 and "1 failed" in changed.stdout
                          and f"panicked at {audit.root}/tests/{target}.rs:" in changed.stdout
                          and "assertion `left == right` failed" in changed.stdout, changed.stdout[-1200:])
            print(name, "rejected", flush=True)


if __name__ == "__main__":
    if "MUTATION" in os.environ:
        mutant()
    else:
        run()
