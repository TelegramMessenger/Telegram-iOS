#!/usr/bin/env python3
"""Stage 4, task Q2: the operation kinds get the names of spec section 3.1, by identifier.

Usage: python3 move_Q2.py <repo root> [--dry-run]

Runs on the tree after Q1, E and D (and on Q1 alone). Reads every .swift file under submodules/TelegramCore/Sources
and submodules/TelegramCore/Tests that mentions an old name, classifies each character as code, comment or string
(a scanner that knows //, nested /* */, "...", #"..."#, multi-line \"\"\" literals and \\( ) interpolation, whose
contents are code), and renames:

  CASES, the 1:1 operation kinds of `enum AccountStateManagerOperationContent` (Sync/StateOperationQueue.swift):
      a code token `.old` naming the case (implicit member, or qualified by the enum's name), and `case old` inside
      the enum's declaration;
  IDENTIFIERS, the content type and the methods named after a kind: every code token;
  in comments only, a name of either list inside a backticked span (`...`).

String literals are never touched, so the log lines that say "pollDifference" stay byte-identical.
`collectUpdateGroups` / `popCollectUpdateGroups` are NOT renamed here: the kind splits into `batchUpdates` and
`gapWait`, which the task's JSON entry does by exact replacement after this script.

Checks before anything is written:
  - every old name occurs in code at least once, and no new name occurs anywhere yet (a new name already present
    would make the rename ambiguous);
  - every code token `.old` of a case name is an implicit member expression (after `case`, `(`, `,`, `=`, `:`, ...)
    or qualified by the enum's name; a `.old` on any other receiver (a member of another type named like a case,
    a leading-dot chain) stops the script, as does a declaration named like a case outside the enum;
  - after the rename no code token of an old name is left, the enum declares exactly the new cases, and undoing
    every recorded rename restores each file byte for byte (so nothing else changed);
  - the changed lines are exactly the lines that held a renamed token.
Prints the count per file and name, and the old names left in comments outside backticks and in strings
(informational: stage 6 refreshes prose).

Python 3 standard library only.
"""
import collections
import os
import re
import sys

SCAN_DIRS = ['submodules/TelegramCore/Sources', 'submodules/TelegramCore/Tests']
ENUM_OLD = 'AccountStateManagerOperationContent'
ENUM_NEW = 'StateOperation'

CASES = collections.OrderedDict([
    ('pollDifference', 'fetchDifference'),
    ('processUpdateGroups', 'processBatch'),
    ('pollCompletion', 'stateBarrier'),
    ('processEvents', 'dispatchEvents'),
    ('replayAsynchronouslyBuiltFinalState', 'replayPrebuilt'),
])

IDENTIFIERS = collections.OrderedDict([
    (ENUM_OLD, ENUM_NEW),
    ('popPollDifference', 'popFetchDifference'),
    ('popProcessUpdateGroups', 'popProcessBatch'),
    ('popPollCompletion', 'popStateBarrier'),
    ('popProcessEvents', 'popDispatchEvents'),
    ('popReplayAsynchronouslyBuiltFinalState', 'popReplayPrebuilt'),
    ('insertProcessEvents', 'insertDispatchEvents'),
    ('postponePollCompletionOperation', 'postponeStateBarrier'),
])

# Kept on purpose (the JSON entry splits them); reported, required present.
SPLIT_LATER = ['collectUpdateGroups', 'popCollectUpdateGroups']

ALL_OLD = list(CASES) + list(IDENTIFIERS)
ALL_NEW = list(CASES.values()) + list(IDENTIFIERS.values())

IDENT_CHARS = set('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_')
# What makes `.name` an implicit member expression: the character right before the dot (no space between), or the
# last token before the whitespace in front of it. `?` and `!` right before the dot are optional chaining and force
# unwrapping, a member access on an expression; after a space `?` is the ternary operator.
IMPLICIT_RIGHT_BEFORE_DOT = set('(,[:{=;&|+-*/%<')
IMPLICIT_AFTER_SPACE_PUNCT = IMPLICIT_RIGHT_BEFORE_DOT | set('?>')
IMPLICIT_AFTER_KEYWORDS = {'case', 'let', 'var', 'return', 'in', 'else', 'try', 'throw', 'is', 'as', 'await', 'where', 'if', 'guard', 'while', 'switch'}

TOKEN_RE = re.compile(r'[A-Za-z_][A-Za-z0-9_]*')


def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


def classify(text, path):
    """One class per character: 'c' code, 'm' comment, 's' string literal (delimiters included; the contents of an
    interpolation are code)."""
    n = len(text)
    cls = ['c'] * n
    i = 0
    # Stack entries: ['code', paren_depth, is_interpolation] / ['string', hashes, multiline] / ['block', nesting].
    stack = [['code', 0, False]]
    while i < n:
        top = stack[-1]
        c = text[i]
        if top[0] == 'code':
            if text.startswith('//', i):
                j = text.find('\n', i)
                j = n if j < 0 else j
                for k in range(i, j):
                    cls[k] = 'm'
                i = j
                continue
            if text.startswith('/*', i):
                stack.append(['block', 1])
                cls[i] = cls[i + 1] = 'm'
                i += 2
                continue
            m = re.match(r'(#*)("""|")', text[i:i + 16])
            if m and (m.group(1) or c == '"'):
                hashes = len(m.group(1))
                multiline = m.group(2) == '"""'
                length = hashes + len(m.group(2))
                for k in range(i, i + length):
                    cls[k] = 's'
                stack.append(['string', hashes, multiline])
                i += length
                continue
            if top[2]:
                if c == '(':
                    top[1] += 1
                elif c == ')':
                    if top[1] == 0:
                        cls[i] = 's'
                        stack.pop()
                        i += 1
                        continue
                    top[1] -= 1
            i += 1
        elif top[0] == 'string':
            hashes, multiline = top[1], top[2]
            if c == '\\' and text[i + 1:i + 1 + hashes] == '#' * hashes:
                j = i + 1 + hashes
                if j < n and text[j] == '(':
                    for k in range(i, j + 1):
                        cls[k] = 's'
                    stack.append(['code', 0, True])
                    i = j + 1
                    continue
                for k in range(i, min(j + 1, n)):
                    cls[k] = 's'
                i = j + 1
                continue
            closer = ('"""' if multiline else '"') + '#' * hashes
            if text.startswith(closer, i):
                for k in range(i, i + len(closer)):
                    cls[k] = 's'
                stack.pop()
                i += len(closer)
                continue
            if c == '\n' and not multiline:
                fail('{}: unterminated string literal before offset {}'.format(path, i))
            cls[i] = 's'
            i += 1
        else:
            if text.startswith('/*', i):
                top[1] += 1
                cls[i] = cls[i + 1] = 'm'
                i += 2
                continue
            if text.startswith('*/', i):
                top[1] -= 1
                cls[i] = cls[i + 1] = 'm'
                i += 2
                if top[1] == 0:
                    stack.pop()
                continue
            cls[i] = 'm'
            i += 1
    if len(stack) != 1:
        fail('{}: unbalanced string/comment state at end of file'.format(path))
    return cls


def code_tokens(text, cls):
    """(start, end, name) of every identifier token whose characters are all code."""
    out = []
    for m in TOKEN_RE.finditer(text):
        a, b = m.span()
        if a > 0 and text[a - 1] in IDENT_CHARS:
            continue
        if all(cls[k] == 'c' for k in range(a, b)):
            out.append((a, b, m.group(0)))
    return out


def comment_backtick_spans(text, cls):
    """(start, end) of every backticked span inside one comment run (no newline inside)."""
    spans = []
    i = 0
    n = len(text)
    while i < n:
        if cls[i] == 'm' and text[i] == '`':
            j = text.find('`', i + 1)
            line_end = text.find('\n', i)
            line_end = n if line_end < 0 else line_end
            if j < 0 or j > line_end or any(cls[k] != 'm' for k in range(i, j + 1)):
                i += 1
                continue
            spans.append((i + 1, j))
            i = j + 1
            continue
        i += 1
    return spans


def enum_body_range(text, cls, enum_name):
    """(start, end) offsets of the body of `enum <enum_name> {`, by brace depth over code characters."""
    m = re.search(r'\benum\s+' + enum_name + r'\s*\{', text)
    if not m or cls[m.start()] != 'c':
        return None
    depth = 0
    for k in range(m.end() - 1, len(text)):
        if cls[k] != 'c':
            continue
        if text[k] == '{':
            depth += 1
        elif text[k] == '}':
            depth -= 1
            if depth == 0:
                return (m.end(), k)
    fail('unbalanced enum {}'.format(enum_name))


def previous_significant(text, cls, k):
    """Index of the last code character before k that is not whitespace, or -1."""
    k -= 1
    while k >= 0 and (text[k].isspace() or cls[k] != 'c'):
        k -= 1
    return k


def identifier_ending_at(text, k):
    j = k
    while j >= 0 and text[j] in IDENT_CHARS:
        j -= 1
    return text[j + 1:k + 1]


def is_case_reference(text, cls, a, path):
    """`text[a:...]` is a case name preceded by '.': is it the operation enum's case? Stops on any other receiver."""
    dot = a - 1
    before = dot - 1
    if before >= 0 and cls[before] == 'c' and not text[before].isspace():
        ch = text[before]
        if ch in IDENT_CHARS:
            receiver = identifier_ending_at(text, before)
            if receiver in (ENUM_OLD, ENUM_NEW):
                return True
            fail('{}: `{}.{}` is a member of another receiver; rename by hand'.format(path, receiver, text[a:a + 40].split('(')[0]))
        if ch in IMPLICIT_RIGHT_BEFORE_DOT:
            return True
        fail('{}: `{}.{}…` is a member access on an expression; rename by hand'.format(path, ch, text[a:a + 30]))
    k = previous_significant(text, cls, dot)
    if k < 0:
        return True
    ch = text[k]
    if ch in IDENT_CHARS:
        word = identifier_ending_at(text, k)
        if word in IMPLICIT_AFTER_KEYWORDS:
            return True
        fail('{}: `.{}` after `{}` reads as a leading-dot member chain; rename by hand'.format(path, text[a:a + 30], word))
    if ch in IMPLICIT_AFTER_SPACE_PUNCT:
        return True
    fail('{}: `.{}` after `{}` reads as a member access on an expression; rename by hand'.format(path, text[a:a + 30], ch))


def swift_files(root):
    out = []
    for d in SCAN_DIRS:
        for dirpath, dirnames, filenames in os.walk(os.path.join(root, d)):
            dirnames.sort()
            for name in sorted(filenames):
                if name.endswith('.swift'):
                    out.append(os.path.relpath(os.path.join(dirpath, name), root))
    return out


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith('-'):
        print(__doc__)
        sys.exit(2)
    root = args[0]
    dry_run = '--dry-run' in args[1:]

    # Pass 1: read and classify every file that mentions any name involved (old, new, kept).
    names = ALL_OLD + ALL_NEW + SPLIT_LATER
    files = collections.OrderedDict()
    for rel in swift_files(root):
        with open(os.path.join(root, rel), encoding='utf-8') as f:
            text = f.read()
        if any(name in text for name in names):
            files[rel] = (text, classify(text, rel))

    # Pre-checks over the whole set.
    code_count = collections.Counter()
    for rel, (text, cls) in files.items():
        for a, b, name in code_tokens(text, cls):
            code_count[name] += 1
            if name in ALL_NEW:
                fail('{}: `{}` already occurs in code'.format(rel, name))
        for a, b in comment_backtick_spans(text, cls):
            for m in TOKEN_RE.finditer(text[a:b]):
                if m.group(0) in ALL_NEW:
                    fail('{}: `{}` already occurs in a comment'.format(rel, m.group(0)))
    for name in ALL_OLD + SPLIT_LATER:
        if code_count[name] == 0:
            fail('`{}` does not occur in code: the tree is not the one this task was written for'.format(name))
    enum_files = [rel for rel, (text, cls) in files.items() if enum_body_range(text, cls, ENUM_OLD)]
    if len(enum_files) != 1:
        fail('`enum {}` declared in {} files: {}'.format(ENUM_OLD, len(enum_files), enum_files))
    decl_re = re.compile(r'\b(func|var|let|case|enum|struct|class|typealias)\s+(' + '|'.join(CASES) + r')\b')

    # Pass 2: plan every rename as (start, end, old, new, kind) per file.
    plans = collections.OrderedDict()
    for rel, (text, cls) in files.items():
        body = enum_body_range(text, cls, ENUM_OLD)
        edits = []
        for m in decl_re.finditer(text):
            if cls[m.start()] != 'c':
                continue
            inside = body is not None and body[0] <= m.start() < body[1]
            if not (inside and m.group(1) == 'case'):
                fail('{}: a declaration `{} {}` outside the operation enum; rename by hand'.format(rel, m.group(1), m.group(2)))
        for a, b, name in code_tokens(text, cls):
            if name in CASES:
                if a > 0 and text[a - 1] == '.':
                    if is_case_reference(text, cls, a, rel):
                        edits.append((a, b, name, CASES[name], 'case'))
                elif body is not None and body[0] <= a < body[1]:
                    k = previous_significant(text, cls, a)
                    if k >= 0 and identifier_ending_at(text, k) == 'case':
                        edits.append((a, b, name, CASES[name], 'case declaration'))
                # Any other bare token of a case name (a local, a label) is not the case: left as it is.
            elif name in IDENTIFIERS:
                edits.append((a, b, name, IDENTIFIERS[name], 'identifier'))
        for a, b in comment_backtick_spans(text, cls):
            for m in TOKEN_RE.finditer(text[a:b]):
                s, e = a + m.start(), a + m.end()
                if s > 0 and text[s - 1] in IDENT_CHARS:
                    continue
                if e < len(text) and text[e] in IDENT_CHARS:
                    continue
                name = m.group(0)
                if name in CASES:
                    edits.append((s, e, name, CASES[name], 'comment'))
                elif name in IDENTIFIERS:
                    edits.append((s, e, name, IDENTIFIERS[name], 'comment'))
        if edits:
            edits.sort()
            for (a1, b1, _, _, _), (a2, _, _, _, _) in zip(edits, edits[1:]):
                if a2 < b1:
                    fail('{}: overlapping renames at {}'.format(rel, a2))
            plans[rel] = edits

    # Apply, then verify.
    results = collections.OrderedDict()
    counts = collections.Counter()
    for rel, edits in plans.items():
        text, cls = files[rel]
        out = []
        last = 0
        new_spans = []
        delta = 0
        for a, b, old, new, kind in edits:
            out.append(text[last:a])
            out.append(new)
            new_spans.append((a + delta, a + delta + len(new), old, new))
            delta += len(new) - len(old)
            last = b
            counts[(rel, old, kind)] += 1
        out.append(text[last:])
        new_text = ''.join(out)

        # Undoing every rename restores the file byte for byte.
        back = []
        last = 0
        for a, b, old, new in new_spans:
            if new_text[a:b] != new:
                fail('{}: rename bookkeeping is off at {}'.format(rel, a))
            back.append(new_text[last:a])
            back.append(old)
            last = b
        back.append(new_text[last:])
        if ''.join(back) != text:
            fail('{}: undoing the renames does not restore the file'.format(rel))

        # The changed lines are exactly the lines that held a renamed token.
        old_lines = text.split('\n')
        new_lines = new_text.split('\n')
        if len(old_lines) != len(new_lines):
            fail('{}: line count changed'.format(rel))
        renamed_lines = set(text.count('\n', 0, a) for a, _, _, _, _ in edits)
        changed = set(k for k, (x, y) in enumerate(zip(old_lines, new_lines)) if x != y)
        if changed != renamed_lines:
            fail('{}: changed lines {} != renamed lines {}'.format(rel, sorted(changed)[:5], sorted(renamed_lines)[:5]))

        # No code token of an old name is left; the new names sit only where they were put.
        new_cls = classify(new_text, rel)
        for a, b, name in code_tokens(new_text, new_cls):
            if name in IDENTIFIERS:
                fail('{}: `{}` still occurs in code'.format(rel, name))
            if name in CASES and a > 0 and new_text[a - 1] == '.':
                fail('{}: `.{}` still occurs in code'.format(rel, name))
        results[rel] = new_text

    # The enum declares exactly the new cases (the split kind still under its old name).
    enum_rel = enum_files[0]
    text = results.get(enum_rel, files[enum_rel][0])
    cls = classify(text, enum_rel)
    body = enum_body_range(text, cls, ENUM_NEW)
    if body is None:
        fail('{}: no `enum {}` after the rename'.format(enum_rel, ENUM_NEW))
    declared = re.findall(r'^\s*case\s+([A-Za-z_][A-Za-z0-9_]*)', text[body[0]:body[1]], re.M)
    expected = ['fetchDifference', 'collectUpdateGroups', 'processBatch', 'custom', 'stateBarrier', 'dispatchEvents', 'replayPrebuilt']
    if declared != expected:
        fail('{}: the enum declares {}, expected {}'.format(enum_rel, declared, expected))

    for rel in results:
        print(rel)
        for (r, old, kind), count in sorted(counts.items()):
            if r == rel:
                print('  {:<40} -> {:<24} {:>3} {}'.format(old, CASES.get(old) or IDENTIFIERS[old], count, kind))
    print('kept for the JSON split:', ', '.join('{} ({} in code)'.format(n, code_count[n]) for n in SPLIT_LATER))

    leftovers = collections.Counter()
    for rel, (text, cls) in files.items():
        text = results.get(rel, text)
        cls = classify(text, rel)
        for m in TOKEN_RE.finditer(text):
            a, b = m.span()
            if m.group(0) in ALL_OLD and cls[a] != 'c':
                leftovers[(rel, m.group(0), 'string' if cls[a] == 's' else 'comment')] += 1
    if leftovers:
        print('old names left in prose (informational):')
        for (rel, name, where), count in sorted(leftovers.items()):
            print('  {} {} x{} in {}'.format(rel, name, count, where))

    total = sum(counts.values())
    if dry_run:
        print('dry run: {} renames in {} files verified; nothing written'.format(total, len(results)))
        return
    for rel, new_text in results.items():
        with open(os.path.join(root, rel), 'w', encoding='utf-8') as f:
            f.write(new_text)
    print('OK: {} renames in {} files'.format(total, len(results)))


if __name__ == '__main__':
    main()
