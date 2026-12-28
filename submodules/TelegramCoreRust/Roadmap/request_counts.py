from pathlib import Path
import subprocess
import sys

from measure import base


def check(root, destination):
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "request-counts"
    subprocess.run(["rustc", "--edition=2021", base / "request_counts.rs", "-L", "dependency=" + str(deps),
                    "--extern", "serde_json=" + str(library), "-o", binary], check=True)
    with destination.open("w") as stream:
        stream.write("trace,ordinal,methods,requests\n")
        stream.flush()
        subprocess.run([binary, root / "ordinary/observations/linked"], stdout=stream, check=True)


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]))
