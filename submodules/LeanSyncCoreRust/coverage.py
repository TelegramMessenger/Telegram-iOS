import argparse
import concurrent.futures
import csv
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from host import build_host
from run import inventory

ROOT = Path(__file__).resolve().parent
CORE = ROOT.parent / "TelegramCore" / "SyncCore"


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def source_definitions(ir, sources, functions):
    symbols = {path: {} for path in sources}
    for function in functions:
        path = Path(function["filenames"][0])
        if path in symbols:
            symbols[path][function["name"].split(":")[-1]] = function["count"]
    for path, entries in symbols.items():
        module = path.relative_to(ir.parent).with_suffix(".lean")
        constants = set(re.findall(r"^LEAN_EXPORT const lean_object\* (\w+) = ", path.read_text(), re.M))
        namespace = []
        for line_number, line in enumerate((CORE / module).read_text().splitlines(), 1):
            if line.startswith("namespace "):
                namespace.append(line.split()[1])
            elif line.startswith("end ") and namespace:
                namespace.pop()
            elif line.startswith("def "):
                local = line.split()[1]
                name = local[7:] if local.startswith("_root_.") else ".".join(namespace + [local])
                symbol = "lp_SyncCore_" + name.replace(".", "_").replace("?", "_x3f")
                yield (module.as_posix(), line_number, name, entries.get(symbol), entries.get(symbol + "___redArg"),
                       entries.get("_init_" + symbol), int(symbol in constants))


def main():
    parser = argparse.ArgumentParser(description="LLVM coverage of generated SyncCore C, excluding probes and runtime headers")
    parser.add_argument("--build", type=Path, default=ROOT / ".build/reference/.lake/build")
    parser.add_argument("--out", type=Path, default=ROOT / ".build/coverage")
    parser.add_argument("--jobs", type=int, default=4)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--prepare-only", action="store_true")
    mode.add_argument("--report-only", action="store_true")
    args = parser.parse_args()
    build = args.build.resolve()
    out = args.out.resolve()
    objects, binaries, profiles = (out / name for name in ("objects", "bin", "profiles"))
    ir = build / "ir" / "SyncCore"
    sources = sorted(ir / p.relative_to(CORE / "SyncCore").with_suffix(".c")
                     for p in (CORE / "SyncCore").rglob("*.lean")
                     if "Tests" not in p.relative_to(CORE / "SyncCore").parts)
    if not sources or any(not p.is_file() for p in sources):
        parser.error(f"Build SyncCore with Lake first. Expected generated C under {ir}")
    expected = json.loads((ROOT / "sources.json").read_text())
    if inventory(CORE) != expected or inventory(build.parent.parent) != expected:
        parser.error("Current source or Lake reference differs from sources.json")
    lake = (CORE / "lakefile.lean").read_text().split("lean_lib SyncCore where", 1)[1].split("]", 1)[0]
    roots = {ir.parent / (name.replace(".", "/") + ".c") for name in re.findall(r"`(SyncCore[.\w]+)", lake)}
    if set(sources) != roots:
        parser.error("Production files differ from the SyncCore Lake roots")
    darwin = sys.platform == "darwin"
    if darwin:
        tools = Path(subprocess.check_output(["xcrun", "--no-cache", "--find", "llvm-cov"], text=True).strip()).parent
        os.environ["PATH"] = str(tools) + os.pathsep + os.environ["PATH"]
        os.environ.setdefault("SDKROOT", subprocess.check_output(["xcrun", "--no-cache", "--sdk", "macosx", "--show-sdk-path"], text=True).strip())
    library = out / ("libSyncCore.dylib" if darwin else "libSyncCore.so")
    if not args.report_only:
        if profiles.exists() and any(profiles.iterdir()):
            parser.error("Use a fresh --out directory to avoid merging unrelated profiles")
        for directory in (objects, binaries, profiles):
            directory.mkdir(parents=True, exist_ok=True)
        lean = Path(os.environ["LEAN_TOOLCHAIN"]) / "bin/lean" if "LEAN_TOOLCHAIN" in os.environ else "lean"
        prefix = Path(subprocess.check_output([lean, "--print-prefix"], cwd=CORE, text=True).strip())
        version = (CORE / "lean-toolchain").read_text().strip().split(":v")[-1]
        if f"version {version}," not in subprocess.check_output([lean, "--version"], cwd=CORE, text=True):
            parser.error(f"Expected Lean {version}")
        clang = os.environ.get("CC", "clang")
        runtime = prefix / "lib/lean"
        headers = ["-I", prefix / "include"]
        link = ["-L", runtime, "-Xlinker", "-rpath", "-Xlinker", runtime, "-lleanshared"]
        os.environ.update(LEAN_PATH=str(build / "lib/lean"), TMPDIR=str(out), CLANG_MODULE_CACHE_PATH=str(out / "clang"))
        os.environ.pop("SYNC_CORE_CANDIDATE", None)

        def compile_module(source):
            obj = objects / (".".join(source.relative_to(ir.parent).parts) + ".o")
            flags = ["-fprofile-instr-generate", "-fcoverage-mapping"] if ir in source.parents else []
            run(clang, *headers, "-O0", "-fPIC", *flags, "-c", source, "-o", obj)
            return obj

        def compile_probe(source):
            c = objects / source.with_suffix(".c").name
            run(lean, "-c", c, source.name, cwd=source.parent)
            extra = sorted((ir.parent / "SchedEquiv").glob("*.c")) if source.stem == "GuardEquiv" else []
            run(clang, *headers, c, *extra, library, *link, "-o", binaries / source.stem)

        with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
            models = sorted((ir.parent / "Model").glob("*.c"))
            modules = list(pool.map(compile_module, sources + models))
            build_host(build, binaries, prefix, lean, clang, modules[:len(sources)])
            null = objects / "null.o"
            run(clang, *headers, "-fPIC", "-x", "c", "-c", "-", "-o", null,
                input=b"#include <lean/lean.h>\nlean_obj_res lean_sync_core_handle_null(lean_obj_arg unit) { return lean_box(0); }\n")
            run(clang, "-dynamiclib" if darwin else "-shared", "-fprofile-instr-generate", *modules, null,
                *link, "-o", library)
            list(pool.map(compile_probe, sorted((ROOT / "Probes").glob("*.lean"))))
        if args.prepare_only:
            return
        os.environ.update(SYNC_CORE_PROBE_BIN=str(binaries), LLVM_PROFILE_FILE=str(profiles / "%p.profraw"),
                          CARGO_TARGET_DIR=str(out / "target"))
        run("cargo", "test", "--offline", "--locked", cwd=ROOT)

    if not any(profiles.glob("*.profraw")):
        parser.error(f"No raw LLVM profiles under {profiles}")
    merged = out / "generated.profdata"
    run("llvm-profdata", "merge", "-sparse", profiles, "-o", merged)
    cmd = ["llvm-cov", "export", library, "-instr-profile", merged, "-skip-expansions", *sources]
    report = json.loads(subprocess.check_output(cmd))["data"][0]
    files = {Path(f["filename"]): f["summary"] for f in report["files"]}
    if set(files) != set(sources):
        parser.error("LLVM file list differs from the production SyncCore module list")
    with (out / "source-definitions.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["module", "lean_line", "definition", "entry_calls", "reduced_calls", "initializer_calls", "static_data"])
        writer.writerows(source_definitions(ir, sources, report["functions"]))
    missed = []
    for file in report["files"]:
        path = Path(file["filename"])
        module = (Path("SyncCore") / path.relative_to(ir)).with_suffix(".lean")
        lines = path.read_text().splitlines()
        for line, col, _, _, yes, no, *_ in file["branches"]:
            if not yes or not no:
                missed.append((module.as_posix(), line, col, yes, no, lines[line - 1].strip()))
    branches = report["totals"]["branches"]
    if sum((yes == 0) + (no == 0) for _, _, _, yes, no, _ in missed) != branches["count"] - branches["covered"]:
        parser.error("Branch gap inventory does not match the LLVM summary")
    with (out / "missed-branches.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["module", "c_line", "c_column", "true_count", "false_count", "condition"])
        writer.writerows(sorted(missed))
    gaps = []
    for function in report["functions"]:
        if function["count"]:
            continue
        region = function["regions"][0]
        source = Path(function["filenames"][region[5]])
        if source not in files:
            continue
        start, end = region[0], region[2]
        module = (Path("SyncCore") / source.relative_to(ir)).with_suffix(".lean")
        gaps.append((end - start + 1, module.as_posix(), start, end, function["name"]))
    functions = report["totals"]["functions"]
    if len(gaps) != functions["count"] - functions["covered"]:
        parser.error("Function gap inventory does not match the LLVM summary")
    with (out / "unhit-functions.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["span", "module", "first_c_line", "last_c_line", "symbol"])
        writer.writerows(sorted(gaps, key=lambda row: (-row[0], *row[1:])))
    summary = {"scope": "Generated C from production SyncCore modules", "totals": report["totals"],
               "profile_count": len(list(profiles.glob("*.profraw"))),
               "files": {p.relative_to(ir).as_posix(): files[p] for p in sources}}
    (out / "generated.json").write_text(json.dumps(summary, indent=2) + "\n")
    metrics = ("lines", "functions", "branches", "regions")
    with (out / "coverage.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["module", *[f"{metric}_{suffix}" for metric in metrics for suffix in ("hit", "total")]])
        for name, data in sorted(summary["files"].items()):
            module = (Path("SyncCore") / name).with_suffix(".lean").as_posix()
            writer.writerow([module, *[data[key][field] for key in metrics for field in ("covered", "count")]])
    print(json.dumps(summary["totals"], indent=2))


if __name__ == "__main__":
    main()
