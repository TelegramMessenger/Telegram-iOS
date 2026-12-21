#!/usr/bin/env python3
"""The sync core's budget and the shaker checked against the linker (design section 11):

- size: the stripped probe (the core, the shaken standard library, the runtime) minus the stripped baseline (the same
  main without Lean) stays under 512 KB; the host's size stands in for the device's (the spike measured them within 1%);
- strings: `describe(1234567)` and `describeAll([1,2,3])` read standard-library constants, so they print right only if
  the shaker initialized them (without it they are a SIGSEGV);
- the linker: every standard-library constant the link kept as a runtime-assigned variable (an external `_l_…` symbol
  in `__DATA,__bss` or `__DATA,__common`, not the package's own `_l_SyncCore…`, not a lazy `…___closed__…` term) is one
  the shaker initializes (`eager_globals.txt`). This holds only if the probe calls every function the generated header
  declares (the probe links with `-dead_strip`, so an uncalled one and the constants only it reaches would vanish from
  the link while the app keeps them): each must be defined in the probe. And so that a parse that matches nothing cannot
  pass, the kept variables must include every constant the shaker initializes (its initializer assigns them all);
- start-up: under 1 ms (`init_ns`), checked by the test only (`--deterministic` skips it: a loaded build machine would
  make it flaky).

usage: check_budget.py --probe BIN --baseline BIN --eager eager_globals.txt --header SyncCoreBindings.h
                       --header SyncIndexBindings.h [--deterministic] [--out HEADER]
"""

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

# 512 KiB through M2b; 640 KiB from M3 Task 5 (owner, 2026-10-29), when the channel machine crossed the bindings;
# 672 KiB from M5 (owner, 2026-10-30: "don't mind the budget for now", then at M5's report "Ignore the size budget"),
# since M3's follow-up 1 crossed 640 KiB; the core is not shaken back. 704 KiB from M5c (the standing "ignore the size
# budget"), when the topic lists' machine crossed the bindings (678 KiB with it). 768 KiB from M6a (the same standing
# instruction), when the read state's machine crossed the bindings (730 KiB with it: 747,648 bytes). 832 KiB from M6b
# (the same standing instruction), when the outbox's machine crossed the bindings (783 KiB with it: 801,344 bytes).
# 896 KiB from M7b (owner, 2026-11-03: "Raise to 896 KiB (Recommended)"), when the reference follow-ups' machine crossed
# the bindings (836 KiB with it: 856,240 bytes). 1024 KiB from unread counters plan 3 (the standing "ignore the size
# budget"), when the counters machine crossed the bindings (955 KiB with it: 978,368 bytes). 1152 KiB from the one
# machine's phase B (the owner's O5: the next 128 KiB step with at least 32 KiB of headroom), when its one step crossed
# the bindings (1,025 KiB with it: 1,050,032 bytes). 1280 KiB from its Task 8 (O5 again), when the one step's glue and
# timers made it 1,177 KiB (1,205,008 bytes). 1408 KiB from C4a's rebase onto layer 238 (O5 again), when the proved
# history index and the carried channel tops together made it 1,309 KiB (1,340,176 bytes).
SIZE_LIMIT = 1408 * 1024
INIT_LIMIT_NS = 1_000_000
EXPECTED = {'describe': '1234567/64', 'describeAll': '1,2,3'}


def stripped_size(binary, workdir):
    copy = os.path.join(workdir, os.path.basename(binary) + '.stripped')
    shutil.copy(binary, copy)
    os.chmod(copy, 0o755)
    subprocess.run(['xcrun', 'strip', copy], check=True)
    return os.path.getsize(copy)


def kept_variables(binary):
    """External `_l_…` symbols in zero-initialized data: the constants an initializer assigns at runtime."""
    out = subprocess.run(['nm', '-m', binary], check=True, capture_output=True, text=True).stdout
    names = set()
    for line in out.splitlines():
        match = re.search(r'\(__DATA,__(?:bss|common)\) external (_l_\w+)$', line)
        if not match:
            continue
        name = match.group(1)
        if name.startswith('_l_SyncCore') or '___closed__' in name:
            continue
        names.add(name[1:])
    return names


def header_functions(header):
    """The functions a generated header declares (`sync_core_…`, the index's `sync_index_…`): what the app may call."""
    return set(re.findall(r'\b((?:sync_core|sync_index)_\w+)\(', open(header).read()))


def defined_functions(binary):
    """The `sync_core_…` and `sync_index_…` functions the binary defines: after `-dead_strip`, the ones it calls."""
    out = subprocess.run(['nm', binary], check=True, capture_output=True, text=True).stdout
    return {match.group(1) for match in re.finditer(r' T _((?:sync_core|sync_index)_\w+)$', out, re.MULTILINE)}


def probe_output(binary):
    """The probe's `key=value` lines and its exit status (negative: killed by that signal, SIGSEGV being -11)."""
    result = subprocess.run([binary], capture_output=True, text=True)
    return dict(line.split('=', 1) for line in result.stdout.splitlines() if '=' in line), result.returncode


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--probe', required=True)
    parser.add_argument('--baseline', required=True)
    parser.add_argument('--eager', required=True)
    parser.add_argument('--header', required=True, action='append',
                        help='a generated header: the core\'s, then the index\'s (repeated)')
    parser.add_argument('--deterministic', action='store_true')
    parser.add_argument('--out')
    args = parser.parse_args()

    failures = []
    with tempfile.TemporaryDirectory() as workdir:
        added = stripped_size(args.probe, workdir) - stripped_size(args.baseline, workdir)
    print('size: the core adds %d bytes (limit %d)' % (added, SIZE_LIMIT))
    if added >= SIZE_LIMIT:
        failures.append('the core adds %d bytes, over %d' % (added, SIZE_LIMIT))

    eager = {line.strip() for line in open(args.eager) if line.strip()}
    kept = kept_variables(args.probe)
    missing = sorted(kept - eager)
    print('linker: %d standard-library constants kept, %d initialized by the shaker' % (len(kept), len(eager)))
    if missing:
        failures.append('constants the link kept but the shaker does not initialize: %s' % ', '.join(missing))
    if not kept or not eager <= kept:
        failures.append('the linker check found %d kept variables, not all %d the shaker initializes (missing: %s): '
                        'nm\'s output no longer parses' % (len(kept), len(eager), ', '.join(sorted(eager - kept))))
    declared = set()
    for header in args.header:
        functions = header_functions(header)
        if not functions:
            failures.append('the generated header %s declares no functions' % header)
        declared |= functions
    uncalled = sorted(declared - defined_functions(args.probe))
    if uncalled:
        failures.append('the probe does not call %s: Budget/probe.c must call every exported function, or the link '
                        'drops what only they reach' % ', '.join(uncalled))

    values, status = probe_output(args.probe)
    if status != 0:
        failures.append('the probe exited with status %d' % status)
    init_ns = int(values.get('init_ns', '-1'))
    print('start-up: %d ns (limit %d)' % (init_ns, INIT_LIMIT_NS))
    if not args.deterministic and not 0 <= init_ns < INIT_LIMIT_NS:
        failures.append('start-up took %d ns' % init_ns)
    for key, expected in EXPECTED.items():
        if values.get(key) != expected:
            failures.append('%s printed %r, expected %r' % (key, values.get(key), expected))

    if failures:
        for failure in failures:
            print('FAIL: ' + failure)
        return 1
    if args.out:
        with open(args.out, 'w') as out:
            out.write('// Generated by Budget/check_budget.py: the sync core passed its budget and linker check.\n')
    print('PASS')
    return 0


if __name__ == '__main__':
    sys.exit(main())
