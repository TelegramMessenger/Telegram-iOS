#!/usr/bin/env python3
"""Stage 3, task I3 (seam 7): the test call sites of AccountFinalStateEvents' memberwise init that name only
some fields move to the test-only `AccountFinalStateEvents.testing(...)`.

Usage: python3 move_I3.py <repo root> [--dry-run]

Seam 7 takes the default values off the memberwise init (tasks-I.json, I3 prod edit), so a construction that
omits a field no longer compiles. The field list is read from that init in
Sources/Account/AccountIntermediateState.swift (with or without its defaults). Every
`AccountFinalStateEvents(` call in TelegramCore's Sources and Tests is classified by its top-level argument
labels:
  - no arguments            -> the explicit empty `init()` (kept);
  - `state:` alone          -> `init(state:)` (kept);
  - every field, in order   -> the memberwise init (kept);
  - an ordered subset       -> in Tests: rewritten to `AccountFinalStateEvents.testing(` (the same labels and
                               arguments; `testing` has the old default values); in Sources: the script
                               stops, because production code must spell out every field.
Anything else (labels out of order, unknown labels) stops the script. Only the callee text changes; the
arguments are untouched. Nothing is written unless every check passes.

Python 3 standard library only.
"""
import os
import re
import sys

DECLARATION = 'submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift'
SCAN_DIRS = ['submodules/TelegramCore/Sources', 'submodules/TelegramCore/Tests']
TESTS_DIR = 'submodules/TelegramCore/Tests'
CALLEE = 'AccountFinalStateEvents('
TESTING_CALLEE = 'AccountFinalStateEvents.testing('


def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


def code_only(text):
    """`text` with comments and string-literal contents (and interpolation delimiters) replaced by spaces,
    newlines kept, so braces, parentheses and identifiers can be scanned by position. Handles `//`, nested
    `/* */`, "..." with escapes and \\( ) interpolation (whose contents stay code), and #"..."# raw strings.
    Multi-line string literals are refused."""
    out = list(text)
    n = len(text)
    i = 0
    # Stack entries: ['code', paren_depth, is_interpolation] / ['string', hashes] / ['block', nesting].
    stack = [['code', 0, False]]

    def blank(a, b):
        for k in range(a, b):
            if out[k] != '\n':
                out[k] = ' '

    while i < n:
        top = stack[-1]
        c = text[i]
        if top[0] == 'code':
            if text.startswith('//', i):
                j = text.find('\n', i)
                j = n if j < 0 else j
                blank(i, j)
                i = j
                continue
            if text.startswith('/*', i):
                stack.append(['block', 1])
                blank(i, i + 2)
                i += 2
                continue
            if text.startswith('"""', i):
                fail('multi-line string literal at offset {}; not supported'.format(i))
            m = re.match(r'(#+)"', text[i:i + 12])
            if m:
                hashes = len(m.group(1))
                stack.append(['string', hashes])
                i += hashes + 1
                continue
            if c == '"':
                stack.append(['string', 0])
                i += 1
                continue
            if top[2]:
                if c == '(':
                    top[1] += 1
                elif c == ')':
                    if top[1] == 0:
                        blank(i, i + 1)
                        stack.pop()
                        i += 1
                        continue
                    top[1] -= 1
            i += 1
        elif top[0] == 'string':
            hashes = top[1]
            if c == '\\' and text[i + 1:i + 1 + hashes] == '#' * hashes:
                j = i + 1 + hashes
                if j < n and text[j] == '(':
                    blank(i, j + 1)
                    stack.append(['code', 0, True])
                    i = j + 1
                    continue
                blank(i, min(j + 1, n))
                i = j + 1
                continue
            if c == '"' and text[i + 1:i + 1 + hashes] == '#' * hashes:
                stack.pop()
                i += 1 + hashes
                continue
            if c == '\n':
                fail('unterminated string literal before offset {}'.format(i))
            blank(i, i + 1)
            i += 1
        else:
            if text.startswith('/*', i):
                top[1] += 1
                blank(i, i + 2)
                i += 2
                continue
            if text.startswith('*/', i):
                top[1] -= 1
                blank(i, i + 2)
                i += 2
                if top[1] == 0:
                    stack.pop()
                continue
            blank(i, i + 1)
            i += 1
    if len(stack) != 1:
        fail('unbalanced string/comment state at end of file')
    return ''.join(out)


def matching_paren(code, open_index):
    depth = 0
    for i in range(open_index, len(code)):
        ch = code[i]
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            depth -= 1
            if depth == 0:
                if ch != ')':
                    fail('mismatched bracket at offset {}'.format(i))
                return i
    fail('no closing parenthesis for offset {}'.format(open_index))


def top_level_labels(code, open_index, close_index):
    """The argument labels of the call whose parentheses are at open_index/close_index (None for an
    unlabelled argument)."""
    args = []
    depth = 0
    start = open_index + 1
    for i in range(open_index + 1, close_index + 1):
        ch = code[i]
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            if depth == 0:
                args.append(code[start:i])
                break
            depth -= 1
        elif ch == ',' and depth == 0:
            args.append(code[start:i])
            start = i + 1
    if len(args) == 1 and args[0].strip() == '':
        return []
    labels = []
    for arg in args:
        m = re.match(r'^\s*(\w+)\s*:(?!:)', arg)
        labels.append(m.group(1) if m else None)
    return labels


def field_list(root):
    path = os.path.join(root, DECLARATION)
    with open(path, encoding='utf-8') as f:
        text = f.read()
    code = code_only(text)
    struct = re.search(r'^struct AccountFinalStateEvents \{', code, re.M)
    if not struct:
        fail('struct AccountFinalStateEvents not found')
    m = re.compile(r'^    init\(addedIncomingMessageIds:', re.M).search(code, struct.end())
    if not m:
        fail('the memberwise init (`init(addedIncomingMessageIds:`) not found')
    open_index = code.index('(', m.start())
    close_index = matching_paren(code, open_index)
    labels = top_level_labels(code, open_index, close_index)
    if None in labels or len(labels) < 10:
        fail('could not read the memberwise init parameters')
    return labels


def is_ordered_subset(labels, fields):
    position = -1
    for label in labels:
        if label not in fields or fields.index(label) <= position:
            return False
        position = fields.index(label)
    return True


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    fields = field_list(root)
    print('memberwise init: {} fields'.format(len(fields)))
    callee_rx = re.compile(r'(?<![\w.])' + re.escape(CALLEE))
    edits = {}
    kept = {'empty': 0, 'state': 0, 'full': 0, 'testing': 0}
    for scan_dir in SCAN_DIRS:
        for dirpath, dirnames, filenames in os.walk(os.path.join(root, scan_dir)):
            dirnames.sort()
            for filename in sorted(filenames):
                if not filename.endswith('.swift'):
                    continue
                path = os.path.join(dirpath, filename)
                rel = os.path.relpath(path, root)
                with open(path, encoding='utf-8') as f:
                    text = f.read()
                kept['testing'] += len(re.findall(re.escape(TESTING_CALLEE), code_only(text)))
                code = code_only(text)
                offsets = []
                for m in callee_rx.finditer(code):
                    open_index = m.end() - 1
                    close_index = matching_paren(code, open_index)
                    labels = top_level_labels(code, open_index, close_index)
                    line = code.count('\n', 0, m.start()) + 1
                    if labels == []:
                        kept['empty'] += 1
                    elif labels == ['state']:
                        kept['state'] += 1
                    elif labels == fields:
                        kept['full'] += 1
                    elif None not in labels and is_ordered_subset(labels, fields):
                        if not rel.startswith(TESTS_DIR + '/'):
                            fail('{}:{}: production code names only some fields ({}); spell out every field'.format(rel, line, labels))
                        offsets.append(m.start())
                        print('{}:{}: {} -> testing({})'.format(rel, line, CALLEE, ', '.join(l + ':' for l in labels)))
                    else:
                        fail('{}:{}: unrecognised argument labels {}'.format(rel, line, labels))
                if offsets:
                    new_text = text
                    for offset in reversed(offsets):
                        if new_text[offset:offset + len(CALLEE)] != CALLEE:
                            fail('{}: offset mismatch'.format(rel))
                        new_text = new_text[:offset] + TESTING_CALLEE + new_text[offset + len(CALLEE):]
                    edits[path] = (text, new_text, len(offsets))
    # Verification: every rewritten file differs only in the callee text, once per rewrite.
    total = 0
    for path, (old, new, count) in edits.items():
        if new.replace(TESTING_CALLEE, CALLEE) != old.replace(TESTING_CALLEE, CALLEE) or new.count(TESTING_CALLEE) - old.count(TESTING_CALLEE) != count:
            fail('{}: the rewrite changed more than the callee'.format(path))
        total += count
    print('kept: {} empty, {} init(state:), {} full, {} already testing(...); rewritten: {} in {} file(s)'.format(
        kept['empty'], kept['state'], kept['full'], kept['testing'], total, len(edits)))
    if dry_run:
        print('dry run: nothing written')
        return
    for path, (_, new, _) in edits.items():
        with open(path, 'w', encoding='utf-8') as f:
            f.write(new)
    print('wrote {} file(s)'.format(len(edits)))


if __name__ == '__main__':
    main()
