from pathlib import Path
import subprocess
import sys

from measure import base
from reconcile import cargo_rows


def check(root, output):
    deps = root / "cargo/debug/deps"
    library, = deps.glob("libserde_json-*.rlib")
    binary = root / "rpc-checks"
    subprocess.run(["rustc", "-O", "--edition=2021", base / "rpc_checks.rs",
                    "-L", "dependency=" + str(deps), "--extern", "serde_json=" + str(library),
                    "-o", binary], check=True)
    directory = root / "ordinary/observations/linked"
    entries = sorted(name.replace("::", ".") for (target, name), result in cargo_rows(root / "ordinary/cargo.log", False).items()
                     if target == "linked" and result == "ok" and (directory / name.replace("::", ".")).is_file())
    with output.open("w") as stream:
        stream.write("trace,suite,batch,index,field,methods,empty,packets,count_only\n")
        stream.flush()
        subprocess.run([binary, directory], input="\n".join(entries) + "\n", text=True, stdout=stream, check=True, cwd=base.parent)


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]))
