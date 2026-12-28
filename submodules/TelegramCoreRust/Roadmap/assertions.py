from functools import lru_cache
import re

function = re.compile(r"^(\s*)(?:(?:pub(?:\(crate\))?|async|unsafe)\s+)*fn\s+(\w+)")
assertion = re.compile(r"\b(?:assert(?:_eq|_ne|_matches)?|panic|unreachable)!")
call = re.compile(r"\b(\w+)\s*\(")


@lru_cache(maxsize=None)
def functions(path):
    lines = path.read_text().splitlines()
    bodies = {}
    for index, text in enumerate(lines):
        match = function.match(text)
        if not match:
            continue
        indent, name = match.groups()
        end = index + 1
        if not text.rstrip().endswith("}"):
            while end < len(lines) and lines[end] != indent + "}":
                end += 1
        bodies.setdefault(name, []).append((index, min(len(lines), end + 1)))
    return lines, bodies


def references(source, test):
    lines, bodies = functions(source)
    name = test.split("::")[-1]
    if name not in bodies:
        declaration = re.search(r"linked_suite!\(\s*" + re.escape(name) + r",", source.read_text())
        if declaration is None:
            raise ValueError((source, test))
        start = source.read_text()[:declaration.start()].count("\n") + 1
        name = "replay"
    else:
        start = bodies[name][0][0] + 1
    sources = [source]
    for relative in re.findall(r'^#\[path = "([^"]+)"\]', source.read_text(), re.M):
        if relative.endswith("_records.rs"):
            sources.append(source.parent / relative)
    visited, locations = set(), set()
    stack = [(source, name)]
    while stack:
        current, item = stack.pop()
        lines, bodies = functions(current)
        if (current, item) in visited:
            continue
        visited.add((current, item))
        for left, right in bodies[item]:
            for index in range(left, right):
                text = lines[index]
                if assertion.search(text):
                    locations.add((current, index + 1))
                for callee in call.findall(text):
                    for path in sources:
                        if callee in functions(path)[1] and (path, callee) not in visited:
                            stack.append((path, callee))
    return start, " ".join(str(i) if file == source else f"{file.name}:{i}" for file, i in sorted(locations))
