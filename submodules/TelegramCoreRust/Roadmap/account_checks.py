from pathlib import Path
import os
import subprocess
import sys

from measure import base, finish, launch


def check(root):
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "account-checks"
    subprocess.run(["rustc", "--edition=2021", "--test", base / "account_checks.rs",
                    "-L", "dependency=" + str(deps), "--extern", "serde_json=" + str(library),
                    "-o", binary], env=dict(os.environ, CARGO_MANIFEST_DIR=str(base.parent)), check=True)
    return finish(launch(root, "payment-checks", [str(binary), "--test-threads=1", "payment::payment_"]))


if __name__ == "__main__":
    sys.exit(check(Path(sys.argv[1]).resolve(strict=True)))
