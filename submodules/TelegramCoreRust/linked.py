import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


TRAP = re.compile(r"((?:TelegramCore|Postbox)/[\w+]+\.swift):(\d+): (?:Fatal error|Assertion failed|Precondition failed)(?:: ([^\n]*))?")
SERIALIZATION_TRAP = re.compile(r"^TelegramApi: [^\n]* has its flag bit set but no value$", re.M)


def exchange(suite, inputs):
    if suite.endswith("_traps"):
        return [run(suite, [item], traps=True) for item in inputs]
    return run(suite, inputs)


def run(suite, inputs, traps=False):
    bundle = Path(os.environ["TELEGRAM_CORE_LINKED_BUNDLE"]).resolve(strict=True)
    developer = Path(os.environ.get("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer"))
    simulator = os.environ.get("TELEGRAM_CORE_SIMULATOR")
    root = Path(__file__).resolve().parent / ".build" / "exchange"
    root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as directory:
        home = Path(directory)
        for child in ("Documents", "Library/Caches", "tmp"):
            (home / child).mkdir(parents=True)
        (home / "inputs.json").write_text(json.dumps(inputs), encoding="utf-8")
        env = os.environ.copy()
        child = dict(HOME=directory, CFFIXED_USER_HOME=directory, TELEGRAM_CORE_TEST_HOME=directory,
                     TMPDIR=str(home / "tmp"), TMP=str(home / "tmp"), TEMP=str(home / "tmp"),
                     TELEGRAM_CORE_EXCHANGE=directory, TELEGRAM_CORE_SUITE=suite)
        profiles = env.get("TELEGRAM_CORE_PROFILES")
        if profiles:
            output = Path(profiles).resolve()
            output.mkdir(parents=True, exist_ok=True)
            continuous = traps or (not simulator and suite == "linked-laste_crash")
            child["LLVM_PROFILE_FILE"] = str(output / (home.name + ("-%c%p.profraw" if continuous else "-%p.profraw")))
        if simulator:
            env.update({"SIMCTL_CHILD_" + key: value for key, value in child.items()})
            command = [developer / "usr/bin/simctl", "spawn", "-s", simulator,
                       developer / "Platforms/iPhoneSimulator.platform/Developer/Library/Xcode/Agents/xctest"]
            module = ("TelegramCoreRustTests" if bundle.name == "TelegramCoreRustPackageTests.xctest"
                      else "submodules_TelegramCoreRust_TelegramCoreRustTestsLib")
        else:
            env.update(child)
            command = [developer / "usr/bin/xctest"]
            module = "TelegramCoreRustTests"
        env.pop("XCTestConfigurationFilePath", None)
        command.extend(["-XCTest", module + ".RustReferenceBridge/testExchange", bundle])
        result = subprocess.run(command, cwd=home, env=env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=1320 if suite == "linked-netmore_idle_wait" else 300 if suite.endswith("_wait") else 120)
        response = home / "outputs.json"
        if profiles and not simulator:
            index = output.parent / "profile-index"
            index.mkdir(exist_ok=True)
            entry = dict(suite=suite, continuous=continuous, exit=result.returncode, response=response.is_file())
            if suite == "linked-laste_crash":
                entry.update(replies=inputs[0]["replies"], fatal=b"Fatal error: Range requires lowerBound <= upperBound" in result.stdout)
            if b"Z4SP " in result.stdout:
                entry["events"] = [line[5:] for line in result.stdout.decode(errors="replace").splitlines() if line.startswith("Z4SP ")]
            pending = index / (home.name + ".tmp")
            pending.write_text(json.dumps(entry))
            pending.rename(pending.with_suffix(".json"))
        if traps:
            text = result.stdout.decode(errors="replace")
            found = TRAP.search(text)
            if result.returncode and found and not response.is_file():
                return {"trap": [found[1], int(found[2]), found[3] or ""]}
            serialization = SERIALIZATION_TRAP.search(text)
            if result.returncode and serialization and not response.is_file():
                return {"trap": [None, None, serialization[0]]}
            raise RuntimeError("no trap: " + text)
        if result.returncode or not response.is_file():
            raise RuntimeError(result.stdout.decode(errors="replace"))
        return json.loads(response.read_text(encoding="utf-8"))


if __name__ == "__main__":
    for item in exchange(sys.argv[1], [json.loads(line) for line in sys.stdin]):
        print(json.dumps(item, allow_nan=False))
