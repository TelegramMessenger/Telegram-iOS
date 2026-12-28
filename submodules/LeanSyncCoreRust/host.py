import json
import os
import subprocess
import sys
from pathlib import Path

from run import inventory

ROOT = Path(__file__).resolve().parent



def build_host(build, out, prefix, lean, clang, objects=()):
    out.mkdir(parents=True, exist_ok=True)
    reference = build.parent.parent
    host = reference / "Host"
    if inventory(reference) != json.loads((ROOT / "sources.json").read_text()):
        raise ValueError("Host build differs from the pinned Lean reference")
    env = dict(os.environ, LEAN_PATH=os.pathsep.join([str(out), str(build / "lib/lean")]))
    (out / "Bindings").mkdir(exist_ok=True)
    for module in ["Bindings/Generator", "Bindings/Spec", "IndexSpec"]:
        cwd = reference if "/" in module else reference / "Bindings"
        subprocess.run([lean, "-o", out / (module + ".olean"), module + ".lean"], cwd=cwd, env=env, check=True)
    sources = [ROOT / "Host.c", host / "lean_sync_core_host.c"]
    for name, spec in [("SyncCore", []), ("SyncIndex", ["--spec-module", "IndexSpec", "--spec", "Bindings.indexSpec"])]:
        export = out / (name + "Export.lean")
        bindings = out / (name + "Bindings")
        subprocess.run([lean, "--run", "Bindings/Main.lean", "--sysroot", prefix, *spec,
                        "--out-lean", export, "--out-h", bindings.with_suffix(".h"),
                        "--out-c", bindings.with_suffix(".c"), "--out-swift", bindings.with_suffix(".swift")],
                       cwd=reference, env=env, check=True)
        subprocess.run([lean, "-Dlinter.unusedVariables=false", "-c", export.with_suffix(".c"), export.name], cwd=out, env=env, check=True)
        sources.append(export.with_suffix(".c"))
        sources.append(bindings.with_suffix(".c"))
    if objects:
        sources.extend(["-fprofile-instr-generate", *objects])
    else:
        sources.extend(sorted(build / "ir" / path.relative_to(reference).with_suffix(".c")
                              for path in (reference / "SyncCore").rglob("*.lean")
                              if "Tests" not in path.relative_to(reference).parts))
    runtime = prefix / "lib/lean"
    subprocess.run([clang, "-O0", "-pthread", "-I", prefix / "include", "-I", host, "-I", out,
                    *sources, "-L", runtime, "-Xlinker", "-rpath", "-Xlinker", runtime, "-lleanshared",
                    "-o", out / "Host"], cwd=out, check=True)


if __name__ == "__main__":
    build = Path(os.environ.get("LEAN_PATH", ROOT / ".build/reference/.lake/build/lib/lean")).resolve().parent.parent
    prefix = Path(subprocess.check_output(["lean", "--print-prefix"], cwd=build, text=True).strip())
    clang = os.environ.get("CC", "clang")
    if sys.platform == "darwin":
        clang = os.environ.get("CC") or subprocess.check_output(["xcrun", "--find", "clang"], text=True).strip()
        os.environ.setdefault("SDKROOT", subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip())
    build_host(build, Path(sys.argv[1]).resolve(), prefix, "lean", clang)
