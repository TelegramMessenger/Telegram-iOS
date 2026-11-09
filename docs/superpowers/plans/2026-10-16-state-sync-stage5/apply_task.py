#!/usr/bin/env python3
"""Applies one task of the state-sync stage-5 plan (copied from stage 4) (python3 stdlib only).

Task entries live in tasks-*.json next to this script (one JSON list per drafting area). Each entry:
  {"id": "RS", "testReplacements": [{"file", "old", "new"}], "newTestFiles": [{"file", "code"}],
   "prod": [{"file", "old", "new"}], "newProdFiles": [{"file", "code"}]}
Paths are relative to the repository root. An insertion is a replacement whose `old` is a unique anchor and
whose `new` is the anchor plus the inserted text.

Usage:
  python3 apply_task.py <repo root> <TASK-ID> --check   # every replacement applies, new files absent; writes nothing
  python3 apply_task.py <repo root> <TASK-ID> --tests   # test replacements + new test files
  python3 apply_task.py <repo root> <TASK-ID> --prod    # production replacements + new production files
  python3 apply_task.py <repo root> --list

Every replacement's `old` text must occur exactly once in its file at the moment it is applied; otherwise
nothing is written and the script exits 1. New files must not exist yet.
"""
import glob
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def load():
    tasks = []
    for path in sorted(glob.glob(os.path.join(HERE, 'tasks-*.json'))):
        with open(path, encoding='utf-8') as f:
            for task in json.load(f):
                task.setdefault('source', os.path.basename(path))
                tasks.append(task)
    return tasks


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


def check_new_files(root, files):
    for t in files:
        if os.path.exists(os.path.join(root, t['file'])):
            print('FAIL {} already exists; nothing written'.format(t['file']))
            sys.exit(1)


def write_new_files(root, files):
    for t in files:
        path = os.path.join(root, t['file'])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8') as f:
            f.write(t['code'] if t['code'].endswith('\n') else t['code'] + '\n')


def main():
    args = sys.argv[1:]
    if len(args) < 2:
        print(__doc__)
        sys.exit(2)
    root = args[0]
    tasks = load()
    if args[1] == '--list':
        for task in tasks:
            print(task['id'], '({})'.format(task['source']))
        return
    task_id = args[1]
    mode = args[2] if len(args) > 2 else '--check'
    matches = [t for t in tasks if t['id'] == task_id]
    if len(matches) != 1:
        print('unknown or duplicate task id', task_id, len(matches))
        sys.exit(2)
    task = matches[0]
    test_repl = task.get('testReplacements', [])
    prod_repl = task.get('prod', [])
    new_tests = task.get('newTestFiles', [])
    new_prod = task.get('newProdFiles', [])
    if mode == '--check':
        check_new_files(root, new_tests + new_prod)
        n = apply_replacements(root, test_repl + prod_repl, write=False)
        print('{}: {} replacements apply cleanly; {} new file(s) absent'.format(task_id, n, len(new_tests) + len(new_prod)))
    elif mode == '--tests':
        check_new_files(root, new_tests)
        n = apply_replacements(root, test_repl, write=True)
        write_new_files(root, new_tests)
        print('{}: {} test replacement(s), {} new test file(s)'.format(task_id, n, len(new_tests)))
    elif mode == '--prod':
        check_new_files(root, new_prod)
        n = apply_replacements(root, prod_repl, write=True)
        write_new_files(root, new_prod)
        print('{}: {} production replacement(s), {} new production file(s)'.format(task_id, n, len(new_prod)))
    else:
        print('unknown mode', mode)
        sys.exit(2)


if __name__ == '__main__':
    main()
