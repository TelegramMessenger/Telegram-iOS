#!/usr/bin/env python3
"""EagerAgreementTest: every constant a standard-library module's initializer sets names an IR declaration of that
module under the emitter's naming, which is how the shaker joins what code can reach (IR) with what an initializer
sets (C). Reads the shaker's `--check-names` output (one problem per line, then `checked <n>`).

usage: check_eager_agreement.py <check-names output>
"""

import sys


def main():
    lines = [line.strip() for line in open(sys.argv[1]) if line.strip()]
    problems = [line for line in lines if not line.startswith('checked ')]
    counts = [int(line.split()[1]) for line in lines if line.startswith('checked ')]
    if problems:
        print('Initializer constants without an IR declaration:')
        print('\n'.join(problems))
        return 1
    if not counts or counts[0] == 0:
        print('The shaker checked no initializer constants')
        return 1
    print('PASS: %d initializer constants each name an IR declaration' % counts[0])
    return 0


if __name__ == '__main__':
    sys.exit(main())
