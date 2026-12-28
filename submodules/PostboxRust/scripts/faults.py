"""Build a disposable instrumented copy. Never merge its profiles into coverage."""
import difflib
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import tempfile

suite = Path(__file__).resolve().parents[1]
postbox = suite.parent / "Postbox"
groups = ("clock", "io", "positional")
fault_sources = suite / "scripts/faults"


def prepare(root):
    sources = root / "Postbox/Sources"
    adapter = root / "Probe/adapter"
    shutil.copytree(postbox / "Sources", sources)
    shutil.copytree(suite / "TestSupport/adapter", adapter)
    shutil.copyfile(postbox / "Tests/FixturePeers.swift", adapter / "FixturePeers.swift")
    manifest = (postbox / "Package.swift").read_text().replace('path: "../', f'path: "{postbox.parent}/')
    (sources.parent / "Package.swift").write_text(manifest)
    manifest = (suite / "TestSupport/Package.swift").read_text().replace("../../Postbox", "../Postbox")
    (adapter.parent / "Package.swift").write_text(manifest.replace("../../SSignalKit", str(suite.parent / "SSignalKit")))
    main = adapter / "main.swift"
    hook = '    case "misc": reads = miscProbe(op)'
    source = main.read_text()
    if source.count(hook) != 1:
        raise ValueError("Expected one dispatch insertion point in the copied Swift adapter")
    dispatch = [hook, '    case "clockTimingFault": reads = clockTimingFault()']
    shutil.copyfile(fault_sources / "observations.swift", adapter / "TestFaultObservations.swift")
    for group in groups:
        runpy.run_path(str(fault_sources / f"{group}.py"))["patch"](sources)
        shutil.copyfile(suite / f"TestSupport/faults/{group}.swift", adapter / f"TestFault{group.title()}.swift")
        dispatch.append(f'    case "{group}Fault": reads = {group}Fault(op)')
    main.write_text(source.replace(hook, "\n".join(dispatch)))


def prepare_rust(root):
    for relative in ("Cargo.toml", "Cargo.lock", "scripts/build.rs", "scripts/adjusted.rs"):
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(suite / relative, target)
    tests = root / "tests"
    shutil.copytree(suite / "tests/faults", tests / "faults")
    domains = tests / "domains"
    domains.mkdir()
    for axes in (suite / "tests/domains").glob("*.axes"):
        shutil.copyfile(axes, domains / axes.name)
    shutil.copyfile(fault_sources / "observations.rs", tests / "faults/observations.rs")
    harness = (suite / "tests/faults.rs").read_text()
    (tests / "faults.rs").write_text(
        harness + '\n#[path = "faults/observations.rs"]\nmod observations;\n'
    )


def build(root):
    subprocess.run(["swift", "build", "--package-path", root / "Probe", "--build-system", "native",
                    "--scratch-path", root / "swift", "-j", "6", "-Xswiftc", "-enable-testing",
                    "-Xswiftc", "-profile-generate", "-Xswiftc", "-profile-coverage-mapping"], check=True)


def run(root):
    prepare(root)
    cargo = root / "Cargo"
    prepare_rust(cargo)
    build(root)
    probe = root / "swift/debug/PostboxProbe"
    with tempfile.TemporaryDirectory(dir=root) as profiles:
        env = dict(os.environ, POSTBOX_FAULT_PROBE=str(probe), CARGO_NET_OFFLINE="true",
                   POSTBOX_FAULT_PROFILES=profiles, LLVM_PROFILE_FILE=os.devnull)
        for key in ("POSTBOX_PROFILES", "POSTBOX_EXPORT", "POSTBOX_STORE_GUARD"):
            env.pop(key, None)
        subprocess.run(["cargo", "test", "--locked", "--offline", "--target-dir", root / "cargo-target",
                        "--features", "fault-injection", "--test", "faults"],
                       cwd=cargo, check=True, env=env)
        measure(root, probe, Path(profiles))


targets = [
    ("export-close", "MediaBoxContent", [166, 167]),
    ("clock-ctime-unchanged", "MediaBoxEncryptionMigration", [*range(268, 275), 286, 287]),
    ("clock-ctime-retry-advance", "MediaBoxEncryptionMigration", [281]),
    ("migration-sync", "MediaBoxEncryptionMigration", [566, 567]),
    ("positional-pread-eintr", "MediaBoxFileCipher", [285]),
    ("positional-pwrite-eintr", "MediaBoxFileCipher", [321]),
    ("overlap-sync", "MediaBoxFileContextV2Impl", [796, 797]),
    ("clock-dirent-unknown", "TimeBasedCleanup", [223, 224, 225]),
    ("clock-dirstat-fast", "TimeBasedCleanup", [311]),
]


copied_line_overrides = {
    ("MediaBoxEncryptionMigration.swift", 269):
        "default: now = injectChangeTime ? target - 1_000_000 : Int64(bitPattern: clock_gettime_nsec_np(CLOCK_REALTIME))",
    ("MediaBoxEncryptionMigration.swift", 271):
        "observeWait(useconds_t(min(target - now, 1_100_000_000) / 1000))",
}


def map_lines(original, edited, source_name):
    mapping = {}
    for tag, a, b, c, d in difflib.SequenceMatcher(None, original, edited, autojunk=False).get_opcodes():
        if tag == "equal":
            mapping.update(zip(range(a + 1, b + 1), range(c + 1, d + 1)))
    for (name, line), replacement in copied_line_overrides.items():
        if name == source_name:
            matches = [index for index, text in enumerate(edited, 1) if text.strip() == replacement]
            if len(matches) != 1:
                raise RuntimeError(f"Expected one copied line for {name}:{line}, found {matches}")
            mapping[line] = matches[0]
    return mapping


def measure(root, probe, profiles):
    for group, name, lines in targets:
        merged = profiles / f"{group}.profdata"
        raw = sorted(profiles.glob(f"{group}.*.profraw"))
        if not raw or any(not item.stat().st_size for item in raw):
            raise RuntimeError(f"Missing profiles for {group}")
        subprocess.run(["xcrun", "llvm-profdata", "merge", "-sparse", *raw, "-o", merged], check=True)
        source = root / f"Postbox/Sources/{name}.swift"
        original = (postbox / "Sources" / source.name).read_text().splitlines()
        edited = source.read_text().splitlines()
        mapping = map_lines(original, edited, source.name)
        output = subprocess.check_output(["xcrun", "llvm-cov", "show", probe, f"-instr-profile={merged}",
                                          "-show-instantiations=false", "-use-color=false", source], text=True)
        counts = {int(line): count.strip() for line, count in re.findall(r"^ *([0-9]+)\|([^|]*)\|", output, re.M)}
        for line in lines:
            copied = mapping.get(line)
            count = counts.get(copied, "")
            print(f"Separate copy only {group} {name}.swift:{line} -> {copied} hits={count}", flush=True)
            if not count.isdecimal() or int(count) <= 0:
                raise RuntimeError(f"missing fault observation at {name}:{line}")


if __name__ == "__main__":
    (suite / ".build").mkdir(exist_ok=True)
    subprocess.run(["python3", "-B", "scripts/baseline.py"], cwd=suite, check=True)
    with tempfile.TemporaryDirectory(dir=suite / ".build") as workspace:
        run(Path(workspace))
