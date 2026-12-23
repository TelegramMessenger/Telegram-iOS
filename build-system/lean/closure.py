#!/usr/bin/env python3
"""The import closure of Lean modules, read from their sources: what the sync core's standard-library C is generated
for (lean_stdlib.bzl's `lean_stdlib_modules` repository rule, and generate-swiftpm.sh through lean_build.py).

A module's imports are the `import` lines of its header, in every form the module system allows (`import`,
`public import`, `private import`, `meta import`, `import all`); comments are skipped and the header ends at the first
other line. A module whose header has no `prelude` also imports `Init`, as Lean does.

usage: closure.py --sysroot TOOLCHAIN --roots Init,Std.Data.HashMap   (one module per line, sorted)
       closure.py --source-root DIR --roots A                          (a source tree other than the toolchain's)
"""

import argparse
import os
import re
import sys

IMPORT_LINE = re.compile(r'^(?:(?:public|private)\s+)?(?:meta\s+)?import\s+(?:all\s+)?(.+)$')


class MissingModule(Exception):
    pass


def parse_header(text):
    """(imports, is_prelude) of a Lean file's header."""
    imports = []
    prelude = False
    in_block_comment = 0
    for raw in text.splitlines():
        line = raw.strip()
        if in_block_comment:
            in_block_comment += line.count('/-') - line.count('-/')
            continue
        if line.startswith('/-'):
            in_block_comment = line.count('/-') - line.count('-/')
            continue
        if not line or line.startswith('--') or line == 'module':
            continue
        if line == 'prelude':
            prelude = True
            continue
        match = IMPORT_LINE.match(line)
        if not match:
            break
        imports.extend(match.group(1).split('--')[0].split())
    return imports, prelude


def header_imports(text):
    return parse_header(text)[0]


def closure(source_root, roots):
    """The sorted closure of `roots` over the `.lean` files under `source_root`."""
    seen = set()
    stack = list(roots)
    while stack:
        module = stack.pop()
        if module in seen:
            continue
        path = os.path.join(source_root, *module.split('.')) + '.lean'
        if not os.path.exists(path):
            raise MissingModule('%s (no %s)' % (module, path))
        seen.add(module)
        with open(path, encoding='utf-8') as f:
            imports, prelude = parse_header(f.read())
        stack.extend(imports)
        if not prelude:
            stack.append('Init')
    return sorted(seen)


def main(argv):
    parser = argparse.ArgumentParser(prog='closure.py')
    where = parser.add_mutually_exclusive_group(required=True)
    where.add_argument('--sysroot', help='a Lean toolchain; its sources are in src/lean')
    where.add_argument('--source-root')
    parser.add_argument('--roots', required=True)
    args = parser.parse_args(argv)
    source_root = args.source_root or os.path.join(args.sysroot, 'src', 'lean')
    try:
        modules = closure(source_root, [r for r in args.roots.split(',') if r])
    except MissingModule as error:
        sys.stderr.write('closure.py: missing module %s\n' % error)
        return 1
    sys.stdout.write(''.join(m + '\n' for m in modules))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
