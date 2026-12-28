from pathlib import Path
import os
import subprocess
import sys

from measure import base, finish, launch


def check(root, concurrent):
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "sparse-checks"
    subprocess.run(["rustc", "--edition=2021", "--test", base / "sparse_checks.rs",
                    "-L", "dependency=" + str(deps), "--extern", "serde_json=" + str(library),
                    "-o", binary], env=dict(os.environ, CARGO_MANIFEST_DIR=str(base.parent)), check=True)
    test = "concurrent_sparse_fill_completes_only_the_duplicate_while_held" if concurrent else "gated_sparse_failure_then_empty_response"
    return finish(launch(root, "sparse-concurrent" if concurrent else "sparse-checks-run", [str(binary), "--exact", "sparse::" + test]))


if __name__ == "__main__":
    sys.exit(check(Path(sys.argv[1]).resolve(strict=True), "--concurrent" in sys.argv))
