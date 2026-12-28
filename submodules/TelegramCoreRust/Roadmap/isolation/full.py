from pathlib import Path
import subprocess
import sys

from snapshot import verify, base
from stream import export
from measure import launch, finish, commands
from verify_current import require


if __name__ == "__main__":
    verify()
    root = Path(sys.argv[1]).resolve(strict=True)
    process = subprocess.Popen([sys.executable, "-B", base / "measure.py", root, "linked"])
    try:
        diagnostic = launch(root, "range-traps", commands("linked")[:7] + [
            "--test", "linked", "--", "--show-output", "--test-threads=1", "laste_crash::"])
        require(finish(diagnostic) == 0, "supplemental diagnostics failed")
        export(root, process)
    finally:
        process.wait()
