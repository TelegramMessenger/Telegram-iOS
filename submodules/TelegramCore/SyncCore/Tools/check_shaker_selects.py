#!/usr/bin/env python3
"""ShakerPapFixtureTest: the shaker selected the given standard-library constants for a fixture (its
`eager_globals.txt`). `Tools/tests/PapFixture.lean` reaches `ByteArray.empty` only through a partial application, so
the constant is selected only if `Tools/Shaker.lean` follows `pap` edges and not only calls.

usage: check_shaker_selects.py <eager_globals.txt> <C symbol>...
"""

import sys


def main():
    selected = {line.strip() for line in open(sys.argv[1]) if line.strip()}
    missing = [symbol for symbol in sys.argv[2:] if symbol not in selected]
    if missing:
        print('The shaker did not select: %s (it selected %s)' % (', '.join(missing), ', '.join(sorted(selected))))
        return 1
    print('PASS: the shaker selected %s' % ', '.join(sys.argv[2:]))
    return 0


if __name__ == '__main__':
    sys.exit(main())
