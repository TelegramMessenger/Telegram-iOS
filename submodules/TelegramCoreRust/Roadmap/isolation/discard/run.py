from pathlib import Path
import os
import subprocess
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
from snapshot import base, digest, verify, require
from measure import finish, launch


def run(root):
    verify()
    src = here / "probe.rs"
    require(digest(src) == (here / "probe.sha256").read_text().strip(), "discard fixture changed")
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "discard"
    subprocess.run(["rustc", "--edition=2021", "--test", src, "-L", "dependency=" + str(deps),
                    "--extern", "serde_json=" + str(library), "-o", binary],
                   env=dict(os.environ, CARGO_MANIFEST_DIR=str(base.parent)), check=True)
    outcomes = []
    for round in range(1, 4):
        jobs = [launch(root, f"{name}-{round}-{i}", [str(binary), "--exact", "call::" + name])
                for name in ("hold_discard", "hold_both") for i in range(3)]
        outcomes.extend(finish(job) for job in jobs)
    require(not any(outcomes), "discard schedule failures")


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve(strict=True))
