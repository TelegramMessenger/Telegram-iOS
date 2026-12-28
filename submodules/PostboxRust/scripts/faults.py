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


def prepare(root):
    sources = root / "Postbox/Sources"
    adapter = root / "Probe/adapter"
    shutil.copytree(postbox / "Sources", sources, dirs_exist_ok=True)
    shutil.copytree(suite / "TestSupport/adapter", adapter, dirs_exist_ok=True)
    shutil.copyfile(postbox / "Tests/FixturePeers.swift", adapter / "FixturePeers.swift")
    manifest = (postbox / "Package.swift").read_text().replace('path: "../', f'path: "{postbox.parent}/')
    (sources.parent / "Package.swift").write_text(manifest)
    manifest = (suite / "TestSupport/Package.swift").read_text().replace("../../Postbox", "../Postbox")
    (adapter.parent / "Package.swift").write_text(manifest.replace("../../SSignalKit", str(suite.parent / "SSignalKit")))
    main = adapter / "main.swift"
    hook = '    case "misc": reads = miscProbe(op)'
    text = main.read_text()
    assert text.count(hook) == 1
    for group in groups:
        runpy.run_path(str(suite / f"scripts/faults/{group}.py"))["patch"](sources)
        shutil.copyfile(suite / f"TestSupport/faults/{group}.swift", adapter / f"TestFault{group.title()}.swift")
        text = text.replace(hook, hook + f'\n    case "{group}Fault": reads = {group}Fault(op)')
    main.write_text(text)


def build(root):
    subprocess.run(["swift", "build", "--package-path", root / "Probe", "--build-system", "native",
                    "--scratch-path", root / "swift", "-j", "6", "-Xswiftc", "-enable-testing",
                    "-Xswiftc", "-profile-generate", "-Xswiftc", "-profile-coverage-mapping"], check=True)


def run(root):
    prepare(root)
    build(root)
    probe = root / "swift/debug/PostboxProbe"
    with tempfile.TemporaryDirectory(dir=root) as profiles:
        env = dict(os.environ, POSTBOX_FAULT_PROBE=str(probe), CARGO_NET_OFFLINE="true",
                   POSTBOX_FAULT_PROFILES=profiles, LLVM_PROFILE_FILE=os.devnull)
        for key in ("POSTBOX_PROFILES", "POSTBOX_EXPORT", "POSTBOX_STORE_GUARD"):
            env.pop(key, None)
        subprocess.run(["cargo", "test", "--locked", "--features", "fault-injection", "--test", "faults"],
                       cwd=suite, check=True, env=env)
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
        mapping = {}
        for tag, a, b, c, d in difflib.SequenceMatcher(None, original, edited, autojunk=False).get_opcodes():
            if tag == "equal" or (tag == "replace" and b - a == d - c):
                mapping.update(zip(range(a + 1, b + 1), range(c + 1, d + 1)))
        output = subprocess.check_output(["xcrun", "llvm-cov", "show", probe, f"-instr-profile={merged}",
                                          "-show-instantiations=false", "-use-color=false", source], text=True)
        counts = {int(line): count.strip() for line, count in re.findall(r"^ *([0-9]+)\|([^|]*)\|", output, re.M)}
        for line in lines:
            copied = mapping.get(line)
            count = counts.get(copied, "")
            print(f"Separate copy only {group} {name}.swift:{line} -> {copied} hits={count}", flush=True)
            if not count or count == "0":
                raise RuntimeError(f"missing fault observation at {name}:{line}")


if __name__ == "__main__":
    (suite / ".build").mkdir(exist_ok=True)
    subprocess.run(["python3", "-B", "scripts/baseline.py"], cwd=suite, check=True)
    with tempfile.TemporaryDirectory(dir=suite / ".build") as workspace:
        run(Path(workspace))
