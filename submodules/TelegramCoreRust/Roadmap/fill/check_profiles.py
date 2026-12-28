from collections import Counter
import json
import subprocess

from freeze import base, digest, require
from stream import completed


def abort_hits(root, raw):
    binary = root / "swiftpm/arm64-apple-macosx/debug/TelegramCoreRustPackageTests.xctest/Contents/MacOS/TelegramCoreRustPackageTests"
    data = root / (raw.name + ".profdata")
    subprocess.run(["xcrun", "llvm-profdata", "merge", "--failure-mode=any", "-sparse", raw, "-o", data], check=True)
    source = base.parents[1] / "TelegramCore/Sources/State/PendingMessageManager.swift"
    lcov = subprocess.check_output(["xcrun", "llvm-cov", "export", "-format=lcov", "-instr-profile=" + str(data),
                                    binary, source], text=True)
    hits = {}
    for line in lcov.splitlines():
        if line.startswith("DA:"):
            number, value, *_ = line[3:].split(",")
            if number in ("1561", "1562"):
                hits[number] = int(value)
    require(hits == {"1561": 1, "1562": 1}, hits)
    return hits


def check_ranges(rows):
    expected = Counter((method, "FILE_REFERENCE_" + end) for method in ("messages.forwardMessages", "messages.sendMultiMedia")
                       for end in ("EXPIRED", "INVALID"))
    actual = Counter()
    for row in rows:
        (method, replies), = row["replies"].items()
        error, repeated = replies
        require(error == repeated, row)
        actual[method, error] += 1
        abort = error == "FILE_REFERENCE_EXPIRED"
        require(row["continuous"] and row["bytes"] > 0 and row["fatal"] == abort and
                (row["exit"] != 0) == abort and row["response"] != abort, row)
        if abort:
            require(row["hits"] == {"1561": 1, "1562": 1}, row)
    require(actual == expected, actual)


def profiles(root, phase):
    folder = root / phase
    files, keys = completed(folder)
    require(files and files.keys() == keys, (phase, files.keys() ^ keys))
    require(not list((folder / "profile-index").glob("*.tmp")), phase)
    records = []
    ranges = []
    for key, path in sorted(files.items()):
        size = path.stat().st_size
        require(size > 0, path)
        row = json.loads((folder / "profile-index" / (key + ".json")).read_text())
        records.append((path.name, size, row))
        if row["suite"] == "linked-laste_crash":
            row.update(name=path.name, bytes=size, sha256=digest(path))
            if row["fatal"]:
                row["hits"] = abort_hits(root, path)
            ranges.append(row)
        elif phase == "traps":
            require(row["exit"] and not row["response"] and row["continuous"], (path, row))
        else:
            require(not row["continuous"], (path, row))
    if phase in ("ordinary", "range-traps"):
        check_ranges(ranges)
    return records
