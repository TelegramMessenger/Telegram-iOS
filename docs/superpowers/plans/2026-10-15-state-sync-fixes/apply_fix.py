#!/usr/bin/env python3
"""Applies one state-sync fix from stage7_fixes.json (python3 stdlib only).

Usage:
  python3 apply_fix.py <repo root> <FIX-ID> --tests   # pin flips (exact replacements) + new test files
  python3 apply_fix.py <repo root> <FIX-ID> --prod    # production edits (exact replacements)
  python3 apply_fix.py <repo root> <FIX-ID> --check   # verify every replacement still applies; writes nothing
  python3 apply_fix.py <repo root> --list

Every replacement's old text must occur exactly once in its file at the moment it is applied; if any does not,
nothing is written and the script exits 1. New test files must not exist yet. Test code that goes INTO an existing
file (`testInsertions`) is not applied by this script: `--tests` prints each one with its placement, and fix-<ID>.md
shows the code; insert it by hand.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def load():
    with open(os.path.join(HERE, 'stage7_fixes.json'), encoding='utf-8') as f:
        return json.load(f)


def apply_replacements(root, replacements, write):
    texts = {}
    failures = []
    for r in replacements:
        path = os.path.join(root, r['file'])
        if r['file'] not in texts:
            if not os.path.exists(path):
                failures.append('{}: file does not exist'.format(r['file']))
                continue
            with open(path, encoding='utf-8') as f:
                texts[r['file']] = f.read()
        count = texts[r['file']].count(r['old'])
        if count != 1:
            failures.append('{}: old text occurs {} times (expected 1): {!r}'.format(r['file'], count, r['old'][:160]))
            continue
        texts[r['file']] = texts[r['file']].replace(r['old'], r['new'])
    if failures:
        for failure in failures:
            print('FAIL', failure)
        print('nothing written')
        sys.exit(1)
    if write:
        for rel, text in texts.items():
            with open(os.path.join(root, rel), 'w', encoding='utf-8') as f:
                f.write(text)
    return len(replacements)


def main():
    args = sys.argv[1:]
    if len(args) < 2:
        print(__doc__)
        sys.exit(2)
    root = args[0]
    fixes = load()
    if args[1] == '--list':
        for fix in fixes:
            print(fix['id'], '({})'.format(fix['group']))
        return
    fix_id = args[1]
    mode = args[2] if len(args) > 2 else '--check'
    matches = [f for f in fixes if f['id'] == fix_id]
    if len(matches) != 1:
        print('unknown fix id', fix_id)
        sys.exit(2)
    fix = matches[0]
    if mode == '--check':
        n = apply_replacements(root, fix['testReplacements'] + fix['prod'], write=False)
        for t in fix['newTestFiles']:
            if os.path.exists(os.path.join(root, t['file'])):
                print('FAIL {} already exists'.format(t['file']))
                sys.exit(1)
        print('{}: {} replacements apply cleanly'.format(fix_id, n))
    elif mode == '--tests':
        for t in fix['newTestFiles']:
            if os.path.exists(os.path.join(root, t['file'])):
                print('FAIL {} already exists; nothing written'.format(t['file']))
                sys.exit(1)
        n = apply_replacements(root, fix['testReplacements'], write=True)
        for t in fix['newTestFiles']:
            path = os.path.join(root, t['file'])
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, 'w', encoding='utf-8') as f:
                f.write(t['code'] if t['code'].endswith('\n') else t['code'] + '\n')
        print('{}: {} test replacement(s), {} new test file(s)'.format(fix_id, n, len(fix['newTestFiles'])))
        for i, t in enumerate(fix['testInsertions']):
            print('INSERT BY HAND #{} into {}:\n  {}'.format(i + 1, t['file'], t['placement'].replace('\n', '\n  ')))
            print('  (code: fix-{}.md, section "Test code to INSERT BY HAND")'.format(fix_id))
    elif mode == '--prod':
        n = apply_replacements(root, fix['prod'], write=True)
        print('{}: {} production replacement(s)'.format(fix_id, n))
    else:
        print('unknown mode', mode)
        sys.exit(2)


if __name__ == '__main__':
    main()
