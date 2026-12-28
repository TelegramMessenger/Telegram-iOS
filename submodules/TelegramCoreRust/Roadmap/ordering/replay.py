import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from schedules import here, names, require
from measure import offline


def check(root):
    results = {}
    with tempfile.TemporaryDirectory(dir=root) as directory:
        adapter = Path(directory) / "adapter"
        adapter.write_text("#!" + sys.executable + "\n" + (here.parent / "bounded/sensitivity.py").read_text())
        adapter.chmod(0o700)
        for label in ("slow", "coalesced", "folder"):
            name = names[label]
            for i in range(3):
                folder = root / "old" / f"{label}-{i}"
                trace = folder / "observations/probes" / name.replace("::", ".")
                expected = json.loads((folder / "result.json").read_text())["exit"]
                env = {k: v for k, v in os.environ.items() if not k.startswith("TELEGRAM_CORE_")}
                env.update(TELEGRAM_CORE_CANDIDATE=str(adapter), TRACE=str(trace), FAULT="unchanged")
                run = subprocess.run(["sandbox-exec", "-p", offline, root / "fixed/bounded", "--exact", name],
                                     env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
                require(run.returncode == expected and "tests/common/mod.rs:" not in run.stdout and
                        f'test {name} ... {"FAILED" if expected else "ok"}' in run.stdout, (folder, run.stdout[:500]))
                results[folder.name] = run.returncode
    return results


if __name__ == "__main__":
    root = Path(sys.argv[1]).resolve(strict=True)
    results = check(root)
    with (root / "replay.json").open("x") as stream:
        json.dump(results, stream)
    print(results)
