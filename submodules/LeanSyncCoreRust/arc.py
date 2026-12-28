import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from run import inventory

ROOT = Path(__file__).resolve().parent
CORE = ROOT.parent / "TelegramCore"


def build_arc(build, out, prefix, lean, clang, swiftc, objects=()):
    reference = build.parent.parent
    if inventory(reference) != json.loads((ROOT / "sources.json").read_text()):
        raise ValueError("ARC build differs from the pinned Lean reference")
    host = reference / "Host"
    ir = build / "ir"
    modules = sorted(ir / p.relative_to(reference).with_suffix(".c")
                     for p in (reference / "SyncCore").rglob("*.lean")
                     if "Tests" not in p.relative_to(reference).parts)
    if not modules or any(not module.is_file() for module in modules):
        raise ValueError(f"Expected compiled SyncCore modules under {ir}")
    out.mkdir(parents=True, exist_ok=True)
    staging = out / "arc-build"
    (staging / "Bindings").mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, LEAN_PATH=os.pathsep.join([str(staging), str(build / "lib/lean")]),
               TMPDIR=str(staging), CLANG_MODULE_CACHE_PATH=str(staging / "clang"))
    for module in ("Bindings/Generator", "Bindings/Spec", "IndexSpec"):
        cwd = reference if "/" in module else reference / "Bindings"
        subprocess.run([lean, "-o", staging / (module + ".olean"), module + ".lean"],
                       cwd=cwd, env=env, check=True)
    sources = [host / "lean_sync_core_host.c"]
    for name, spec in (("SyncCore", []),
                       ("SyncIndex", ["--spec-module", "IndexSpec", "--spec", "Bindings.indexSpec"])):
        export = staging / (name + "Export")
        bindings = staging / (name + "Bindings")
        subprocess.run([lean, "--run", "Bindings/Main.lean", "--sysroot", prefix, *spec,
                        "--out-lean", export.with_suffix(".lean"), "--out-h", bindings.with_suffix(".h"),
                        "--out-c", bindings.with_suffix(".c"), "--out-swift", bindings.with_suffix(".swift")],
                       cwd=reference, env=env, check=True)
        subprocess.run([lean, "-Dlinter.unusedVariables=false", "-c", export.with_suffix(".c"), export.name + ".lean"],
                       cwd=staging, env=env, check=True)
        sources.extend([export.with_suffix(".c"), bindings.with_suffix(".c")])

    postbox = ROOT.parent / "Postbox/Sources/ProvedIndexRules.swift"
    startup = re.findall(r"^enum PostboxLeanIndex \{\n.*?^\}", postbox.read_text(), re.MULTILINE | re.DOTALL)
    if len(startup) != 1:
        raise ValueError(f"Expected one PostboxLeanIndex declaration in {postbox}")
    (staging / "PostboxLeanIndex.swift").write_text("internal import LeanSyncCoreC\n\n" + startup[0] + "\n")
    headers = [host / "lean_sync_core_host.h", *(staging / (name + "Bindings.h") for name in ("SyncCore", "SyncIndex"))]
    (staging / "module.modulemap").write_text(
        "module LeanSyncCoreC {\n" + "".join(f"  header {json.dumps(str(header))}\n" for header in headers)
        + "  export *\n}\n")

    darwin = sys.platform == "darwin"
    library = staging / ("libArcCore.dylib" if darwin else "libArcCore.so")
    runtime = prefix / "lib/lean"
    link = ["-L", runtime, "-Xlinker", "-rpath", "-Xlinker", runtime, "-lleanshared"]
    profile = ["-fprofile-instr-generate"] if objects else []
    subprocess.run([clang, "-dynamiclib" if darwin else "-shared", "-O0", "-fPIC", "-pthread",
                    "-I", prefix / "include", "-I", host, "-I", staging,
                    *profile, *sources, *(objects or modules), *link, "-o", library],
                   cwd=staging, env=env, check=True)
    binary = staging / "Arc"
    subprocess.run([swiftc, "-swift-version", "5", "-I", staging, "-module-cache-path", staging / "swift-modules",
                    ROOT / "Arc.swift", CORE / "Sources/State/Core/LeanSyncCore.swift",
                    staging / "PostboxLeanIndex.swift", staging / "SyncCoreBindings.swift",
                    staging / "SyncIndexBindings.swift", "-L", staging, "-lArcCore",
                    "-Xlinker", "-rpath", "-Xlinker", staging, *link, "-o", binary],
                   cwd=staging, env=env, check=True)
    binary.replace(out / "Arc")


def main():
    parser = argparse.ArgumentParser(description="Build the Swift ARC probe using an existing Lake reference")
    parser.add_argument("out", type=Path, help="Directory to receive the Arc executable")
    parser.add_argument("--objects", nargs="+", type=Path, default=(),
                        help="Instrumented production SyncCore object files from coverage.py")
    args = parser.parse_args()
    build = Path(os.environ.get("LEAN_PATH", ROOT / ".build/reference/.lake/build/lib/lean")).resolve().parent.parent
    lean = Path(os.environ["LEAN_TOOLCHAIN"]) / "bin/lean" if "LEAN_TOOLCHAIN" in os.environ else "lean"
    version = (build.parent.parent / "lean-toolchain").read_text().strip().split(":v")[-1]
    if f"version {version}," not in subprocess.check_output([lean, "--version"], cwd=build, text=True):
        parser.error(f"Expected Lean {version}")
    prefix = Path(subprocess.check_output([lean, "--print-prefix"], cwd=build, text=True).strip())
    clang = os.environ.get("CC")
    if sys.platform == "darwin":
        clang = clang or subprocess.check_output(["xcrun", "--find", "clang"], text=True).strip()
        os.environ.setdefault("SDKROOT", subprocess.check_output(
            ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip())
    build_arc(build, args.out.resolve(), prefix, lean, clang or "clang",
              os.environ.get("SWIFTC", "swiftc"), tuple(p.resolve() for p in args.objects))


if __name__ == "__main__":
    main()
