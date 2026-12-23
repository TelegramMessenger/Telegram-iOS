#!/usr/bin/env python3
"""Checks runtime_lean_exports.txt: the C names of the functions Lean's standard library implements and the vendored
runtime calls. They are the undefined `lean_*` and `l_*` symbols of the runtime's archives (runtime, libuv, mimalloc)
that none of those archives defines. The sync core's shaker (submodules/TelegramCore/SyncCore/Tools/Shaker.lean)
treats them as roots, so a stale list could leave a reachable standard-library constant uninitialized.

usage: check_runtime_exports.py [--write] <runtime_lean_exports.txt> <archive.a> ...
"""

import subprocess
import sys


def symbols(archive, flag):
    out = subprocess.run(['nm', flag, '-j', archive], check=True, capture_output=True, text=True).stdout
    return {line.strip() for line in out.splitlines() if line.strip() and not line.endswith(':')}


def lean_implemented(archives):
    undefined, defined = set(), set()
    for archive in archives:
        undefined |= symbols(archive, '-u')
        defined |= symbols(archive, '-U')
    names = {s[1:] for s in undefined - defined if s.startswith(('_lean_', '_l_'))}
    return sorted(names)


def main():
    args = sys.argv[1:]
    write = args and args[0] == '--write'
    if write:
        args = args[1:]
    expected_path, archives = args[0], args[1:]
    actual = lean_implemented(archives)
    if write:
        with open(expected_path, 'w') as out:
            out.write(''.join(name + '\n' for name in actual))
        return 0
    expected = [line.strip() for line in open(expected_path) if line.strip()]
    if expected != actual:
        print('runtime_lean_exports.txt is stale. Expected contents:')
        print('\n'.join(actual))
        print('Missing from the file: %s' % sorted(set(actual) - set(expected)))
        print('Extra in the file: %s' % sorted(set(expected) - set(actual)))
        return 1
    print('PASS: %d Lean-implemented functions' % len(actual))
    return 0


if __name__ == '__main__':
    sys.exit(main())
