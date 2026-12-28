import csv
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def change(value):
    if isinstance(value, list) and value:
        return [change(value[0]), *value[1:]]
    if isinstance(value, dict) and value:
        key = next(iter(value))
        return {**value, key: change(value[key])}
    if isinstance(value, bool):
        return not value
    if isinstance(value, str):
        return value + "!"
    if isinstance(value, (int, float)):
        return 1 if value == 0 else 0
    return True if value is None else None


def adapter(suite):
    name, inputs, values = json.loads(Path(os.environ["CONTROL_TRACE"]).read_text())
    if suite != name or [json.loads(line) for line in sys.stdin] != inputs:
        raise ValueError(suite)
    index = int(os.environ["CONTROL_INDEX"])
    if index:
        original = values[index - 1]
        if os.environ["CONTROL_ID"] == "batches.elevenThenUngroupedThenKeyed":
            wrong = [[0, 10], [10, 11], [11, 13], [13, 15]]
        elif os.environ["CONTROL_ID"] == "sequence.combined_2":
            wrong = {**original, "classification": "apply"}
        elif os.environ["CONTROL_ID"] == "reference.group_legacy_max":
            wrong = {**original, "encoded": [{"_r": 1}, {"i": 2147483647}]}
        else:
            wrong = change(original)
        if wrong == original:
            raise ValueError(index)
        values[index - 1] = wrong
    for value in values:
        print(json.dumps(value, separators=(",", ":")))


def check(root, binary):
    from check_fixtures import linked_cases
    from reconcile import cargo_rows
    tests = linked_cases(root, "sensitivity")
    folder = root / "sensitivity"
    results = cargo_rows(folder / "cargo.log", False)
    if results != {("linked", t): "ok" for t, _ in tests.values()}:
        raise ValueError(results)
    with tempfile.TemporaryDirectory(dir=folder) as temp, (folder / "faults.csv").open("x", newline="") as stream:
        executable = Path(temp) / "mutate"
        executable.write_text("#!" + sys.executable + "\n" + Path(__file__).read_text())
        executable.chmod(0o700)
        env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
        env["TELEGRAM_CORE_CANDIDATE"] = str(executable)
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["test", "ordinal", "id", "trace_sha256", "exit", "result"])
        previous = None
        bad = []
        for key, (test, index) in tests.items():
            if test != previous:
                path = folder / "observations/linked" / test
                env["CONTROL_TRACE"] = str(path)
                digest = hashlib.sha256(path.read_bytes()).hexdigest()
                stream.flush()
            for number in ([0, index] if test != previous else [index]):
                env.update(CONTROL_INDEX=str(number), CONTROL_ID=key)
                result = subprocess.run([binary, "--exact", test], env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
                if number == 0:
                    valid = result.returncode == 0 and f"test {test} ... ok" in result.stdout
                else:
                    valid = result.returncode == 101 and f"test {test} ... FAILED" in result.stdout and (
                        "assertion `left == right` failed: " + key) in result.stdout.splitlines()
                if not valid:
                    bad.append((test, number))
                    (folder / f"{test}-{number}.log").write_text(result.stdout)
                writer.writerow([test, number, key if number else "", digest, result.returncode,
                                 ("rejected" if number else "unchanged") if valid else "invalid"])
            previous = test
        if bad:
            raise ValueError(bad)
        print(len(results), "unchanged suites and", len(tests), "individually rejected mutations")


if __name__ == "__main__":
    if len(sys.argv) == 2:
        adapter(sys.argv[1])
    else:
        root = Path(sys.argv[1]).resolve(strict=True)
        if sys.argv[3:] == ["--capture"]:
            import re
            from measure import base, commands, finish, launch
            tests = re.findall(r'linked_suite!\(\s*(\w+),', (base.parent / "tests/linked.rs").read_text())
            if len(tests) != 59:
                raise ValueError(len(tests))
            code = finish(launch(root, "sensitivity", commands("linked")[:7] + ["--test", "linked", "--", "--exact", "--test-threads=2", *tests]))
            if code:
                sys.exit(code)
        check(root, Path(sys.argv[2]).resolve(strict=True))
