import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit
from checks import guard_map


def mutant():
    name = sys.argv[1]
    raw = subprocess.check_output([audit.native / "bin" / name, *sys.argv[2:]], text=True)
    before, after = json.loads(os.environ["MUTATION"])
    audit.require(before in raw, f"No mutation site for {name}")
    sys.stdout.write(raw.replace(before, after, 1))


def controls():
    data = audit.snapshot()
    audit.require(json.loads(audit.register.read_text()) == data, "Stale guard inputs")
    rows = guard_map.mappings(data)
    with tempfile.TemporaryDirectory(dir=audit.work) as temp:
        scratch = Path(temp)
        runner = scratch / "observe"
        runner.write_text(f'#!/bin/sh\nexec "{sys.executable}" -B "{Path(__file__).resolve()}" "$@"\n')
        runner.chmod(0o700)
        programs = {}
        deps = audit.work / "target/debug/deps"
        for target in ("guard_account", "guard_index", "guard_direct", "guard_models", "guard_out", "guard_one", "guard_steps"):
            dep, = [p for p in deps.glob(target + "-*.d") if f"/wrappers/{target}.rs" in p.read_text()]
            programs[target] = dep.with_suffix("")
        for target, name, before, after in [
            ("one", "one_start_guards", "~readStored~", "~more~"),
            ("steps", "history_pause_priority_and_commit_guards", '"millis":200,', '"millis":20000,'),
            ("models", "wire_answers", '"channelId":301', '"channelId":999'),
            ("models", "store_writes", "[201,101,150]", "[201,101,151]"),
            ("out", "out_cases", '[[1,[8,26]]]', '[[1,[8,27]]]'),
            ("direct", "gate_examples", "answered/", "timeout/"),
            ("direct", "index_examples", "10//1-10/3/true/", "10//1-10/4/true/"),
            ("direct", "read_examples", "push:0:1:10", "push:0:1:11"),
            ("direct", "reference_examples", "send0:r1/1", "send0:r1/2"),
            ("direct", "chat_examples", "send0:0@2000:0:1", "send0:0@2000:0:2"),
            ("direct", "topic_examples", "send:0:1", "send:0:2"),
            ("direct", "priority_examples", "timer0=10000", "timer0=9999"),
            ("direct", "server_examples", "slice:5:6:5,4", "slice:5:6:4,5"),
            ("index", "index_store_guards", '"setAnchor":{"a":12}', '"setAnchor":{"a":11}'),
            ("account", "account_poll_and_reset_guards", "readPollInputs { n := 0 }", "readPollInputs { n := 9 }"),
        ]:
            test = "guard_" + target
            audit.require(any(row[1] == test + "::" + name for row in rows.values()), name)
            env = dict(os.environ, ASSERTION_DIR=temp, SYNC_CORE_CANDIDATE=str(runner),
                       LLVM_PROFILE_FILE=str(scratch / "%p.profraw"), MUTATION=json.dumps([before, after]))
            result = subprocess.run([programs[test], "--exact", name], env=env, cwd=audit.root, text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            audit.require(result.returncode != 0 and "1 failed" in result.stdout
                          and f"panicked at {audit.root}/tests/{test}.rs:" in result.stdout
                          and "assertion \u0060left == right\u0060 failed" in result.stdout, result.stdout[-1400:])
            print(name, "rejected", flush=True)


if __name__ == "__main__":
    if "MUTATION" in os.environ:
        mutant()
    else:
        controls()
