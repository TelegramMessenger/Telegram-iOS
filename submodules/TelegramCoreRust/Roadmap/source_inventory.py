import argparse
from collections import Counter
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess

base = Path(__file__).resolve().parent
core = base.parents[1] / "TelegramCore"
tree = "36dead14b7773ce586cce1d6747e0e354a560d28"
decisions = {
    "guard_stmt": "continue exit", "if_stmt": "true false", "if_expr": "true false",
    "ternary_expr": "true false", "case_stmt": "selected", "return_stmt": "return",
    "throw_stmt": "throw", "catch_stmt": "caught", "for_each_stmt": "empty iterate",
    "while_stmt": "enter exit", "repeat_while_stmt": "repeat exit", "defer_stmt": "cleanup",
    "optional_try_expr": "value nil", "bind_optional_expr": "some none",
    "conditional_checked_cast_expr": "cast nil", "if_config_decl": "platform",
    "public": "api", "open": "api", "#if": "enabled disabled", "#elseif": "enabled disabled",
    "#else": "fallback", "?.": "some none", "try?": "success nil", "as?": "cast nil", "?": "true false",
    "func_decl": "contract", "constructor_decl": "contract", "subscript_decl": "contract",
    "accessor_decl": "contract", "destructor_decl": "release", "enum_element_decl": "variant",
    "var_decl": "binding",
}
node = re.compile(rb"\s*\((\w+)\b.*?range=\[.*?\.swift:(\d+):(\d+) - ")
operator = re.compile(r"&&|[|][|]|[?][?]|[?][.]|\btry[?]|\bas[?]|\b(?:public|open)\b|#(?:if|elseif|else)\b|\?\s+")


def tracked():
    actual = subprocess.check_output(["git", "rev-parse", "HEAD:submodules/TelegramCore"], cwd=core, text=True).strip()
    if actual != tree:
        raise ValueError(actual)
    with (base / "files.csv").open() as stream:
        files = list(csv.DictReader(stream))
    if len(files) != 1593 or len({f["packet"] for f in files}) != 521:
        raise ValueError("packet inventory changed")
    paths = set(subprocess.check_output(["git", "ls-files"], cwd=core, text=True).splitlines())
    if paths != {f["path"] for f in files} or len(paths) != len(files):
        raise ValueError("file set changed")
    for f in files:
        path = core / f["path"]
        data = path.read_bytes()
        if f["path"] == "Package.swift":
            data = subprocess.check_output(["git", "show", "HEAD:submodules/TelegramCore/Package.swift"], cwd=core)
        if hashlib.sha256(data).hexdigest() != f["sha256"]:
            raise ValueError(path)
    return files


def parse(swift, path):
    data = subprocess.check_output([swift, "-frontend", "-dump-parse", path], cwd=core)
    if not data.startswith(b"(source_file"):
        raise ValueError(path)
    found = set()
    for line in data.splitlines():
        if match := node.match(line):
            kind = match[1].decode()
            if kind in decisions and kind != "binary_expr":
                found.add((int(match[2]), int(match[3]), kind))
    for number, text in enumerate((core / path).read_text().splitlines(), 1):
        for match in operator.finditer(text.split("//", 1)[0]):
            found.add((number, len(text[:match.start()].encode()) + 1, match[0].strip()))
    return sorted(found)


def inventory():
    swift = subprocess.check_output(["xcrun", "--find", "swiftc"], text=True).strip()
    files = tracked()
    for f in files:
        if f["lane"] == "contract":
            for line, column, kind in parse(swift, f["path"]):
                for outcome in decisions.get(kind, "evaluate shortCircuit").split():
                    yield f["packet"], f["path"], line, column, kind, outcome
        else:
            yield f["packet"], f["path"], 0, 0, f["lane"], "review"
    for name in ["FINDINGS.md", "../BLOCKERS.md", "PILOT.md", "README.md"]:
        for number, line in enumerate((base / name).read_text().splitlines(), 1):
            if line and not line.startswith(("#", "|---")):
                yield "-", name, number, 1, "document", line


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    counts = Counter()
    with args.output.open("x", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["packet", "source", "line", "column", "kind", "obligation"])
        for row in inventory():
            writer.writerow(row)
            counts[row[4]] += 1
    print(json.dumps(counts, sort_keys=True))
    print(hashlib.sha256(args.output.read_bytes()).hexdigest())
