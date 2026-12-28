import os
from pathlib import Path
import subprocess
import sys
here = Path(__file__).resolve().parent
base = here.parent


def build(root):
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "bounded"
    subprocess.run(["rustc", "--edition=2021", "--test", here / "probes.rs",
                    "-L", "dependency=" + str(deps), "--extern", "serde_json=" + str(library),
                    "-o", binary], env=dict(os.environ, CARGO_MANIFEST_DIR=str(base.parent)), check=True)
    return binary


if __name__ == "__main__":
    print(build(Path(sys.argv[1]).resolve(strict=True)))
