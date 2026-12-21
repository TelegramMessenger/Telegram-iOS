#!/usr/bin/env python3
"""Lists who may claim that a chat's history is complete (the proved store's census, §4.5).

A history space is complete below its anchor and outside its holes. Adding a hole or storing out
of order (`.Random`) never breaks that: the store claims less. A few moves claim something is
complete, and the history index stays proved only while each one's caller makes its precondition
true (TelegramCore's `Sources/State/CLAUDE.md`, "The census"). This check counts, per file, the
calls of each claim-bearing move and fails on any count that differs from its line in
submodules/Postbox/ClaimCallers.txt (`<move> <path> <count>` per line, sorted):

- a file that calls a move more often than listed (or is not listed) is a new claim, which must
  be added to the list deliberately, in review;
- a listed count above what the file calls must come down (the list only shrinks).

Comments and string literals do not count; code inside string interpolation does. A declaration
(`func <move>(`) is not a call. In scope: Swift files under submodules/ and Telegram/, except
Postbox itself (which applies the moves) and test sources (any directory named `Tests` or ending
in `Tests`).

Make.py runs this before `build` and `test`. To run it alone:
    python3 build-system/Make/ClaimCallersCheck.py [repository root]
To print what the tree calls, in the list's format:
    python3 build-system/Make/ClaimCallersCheck.py --census [repository root]
"""

import os
import re
import sys

import PostboxImportCheck

LIST_PATH = 'submodules/Postbox/ClaimCallers.txt'

SCAN_ROOTS = PostboxImportCheck.SCAN_ROOTS

EXEMPT_PREFIXES = ('submodules/Postbox/',)

_NOT_A_DECLARATION = r'(?<!func )(?<!func  )'

# The claim-bearing moves: a name for the list, and what a call of it looks like in code.
MOVES = (
    # A fill's close, the reset's clearing above its top, the reply-thread opener's close (L2's, until C4b).
    ('closeHistoryRange', re.compile(_NOT_A_DECLARATION + r'\bcloseHistoryRange\(')),
    # A dialog's top: clears the holes above it.
    ('.UpperHistoryBlock', re.compile(r'\.UpperHistoryBlock\b')),
    # In-order delivery: clears from the anchor to the batch and moves the anchor.
    ('.InOrder', re.compile(r'\.InOrder\b')),
    # A fill's store: holes only between the space's floor and the page.
    ('.Fill(', re.compile(r'\.Fill\(')),
    # The anchor's write, and TelegramCore's anchor writers (`HistoryAnchors.swift`).
    ('setMessageHistoryAnchor', re.compile(_NOT_A_DECLARATION + r'\bsetMessageHistoryAnchor\(')),
    ('setHistoryAnchor', re.compile(_NOT_A_DECLARATION + r'\b(?:setHistoryAnchor\w*|setFirstHistoryAnchors\w*)\(')),
    ('raiseHistoryAnchor', re.compile(_NOT_A_DECLARATION + r'\braiseHistoryAnchor\w*\(')),
    # A channel's anchor mirror, which Postbox reads as the higher of the two (`storedMessageHistoryAnchor`).
    ('withUpdatedSynchronizedUntilMessageId',
     re.compile(_NOT_A_DECLARATION + r'\bwithUpdatedSynchronizedUntilMessageId\(')),
    # A `ChannelState` built with a mirror: neither nil nor a copy of its own, nor the declarations.
    ('synchronizedUntilMessageId:', re.compile(
        r'(?<![\w.])(?<!let )(?<!var )synchronizedUntilMessageId:'
        r'(?!\s*(?:nil\b|self\.synchronizedUntilMessageId\b|Int32\b))')),
    # A thread's fill mark.
    ('raiseMessageHistoryThreadFillMark', re.compile(_NOT_A_DECLARATION + r'\braiseMessageHistoryThreadFillMark\(')),
    ('raiseHistoryThreadFillMark', re.compile(_NOT_A_DECLARATION + r'\braiseHistoryThreadFillMark\(')),
    # A history's start (the three history-start laws).
    ('markHistoryStart', re.compile(_NOT_A_DECLARATION + r'\bmarkHistoryStart\(')),
    # The account's own sent message that took its id in place.
    ('storeSentMessageInPlace', re.compile(_NOT_A_DECLARATION + r'\bstoreSentMessageInPlace\(')),
    # The interactive clear (the `deleteHistory` law).
    ('clearHistoryToTop', re.compile(_NOT_A_DECLARATION + r'\bclearHistoryToTop\(')),
)

MOVE_NAMES = tuple(name for name, _ in MOVES)

# A cheap byte-level prefilter: only files that name some move are stripped and counted.
_PREFILTER = re.compile(
    rb'closeHistoryRange|UpperHistoryBlock|InOrder|\.Fill\(|HistoryAnchor|SynchronizedUntilMessageId'
    rb'|synchronizedUntilMessageId|FillMark|markHistoryStart|storeSentMessageInPlace|clearHistoryToTop'
)


def is_in_scope(path):
    return (
        path.endswith('.swift')
        and path.split('/', 1)[0] in SCAN_ROOTS
        and not path.startswith(EXEMPT_PREFIXES)
        and not PostboxImportCheck.is_test_path(path)
    )


def candidate_paths(base_path, use_git=None):
    """Repository-relative paths of the in-scope Swift files present on disk (`git ls-files`, or a walk)."""
    if use_git is None:
        use_git = os.path.exists(os.path.join(base_path, '.git'))
    paths = PostboxImportCheck._git_paths(base_path) if use_git else None
    if paths is None:
        paths = PostboxImportCheck._walked_paths(base_path)
    return sorted(set(
        path for path in paths
        if is_in_scope(path) and os.path.isfile(os.path.join(base_path, path))
    ))


def count_moves(text):
    """{move: (count, 1-based line of the first call)} for the moves `text` calls."""
    code = PostboxImportCheck.strip_comments_and_strings(text)
    found = {}
    for name, pattern in MOVES:
        matches = list(pattern.finditer(code))
        if matches:
            found[name] = (len(matches), code.count('\n', 0, matches[0].start()) + 1)
    return found


def scan_tree(base_path, use_git=None):
    """{(move, path): (count, first line)} for every in-scope file that calls a claim-bearing move."""
    found = {}
    for path in candidate_paths(base_path, use_git=use_git):
        with open(os.path.join(base_path, path), 'rb') as f:
            data = f.read()
        if _PREFILTER.search(data) is None:
            continue
        for name, (count, line) in count_moves(data.decode('utf-8', 'replace')).items():
            found[(name, path)] = (count, line)
    return found


def census(base_path, use_git=None):
    """{(move, path): count}: what the tree calls."""
    return {key: count for key, (count, _) in scan_tree(base_path, use_git=use_git).items()}


def read_list(base_path):
    """([(line number, move, path, count)], [problems with the list's own lines])."""
    entries = []
    errors = []
    with open(os.path.join(base_path, LIST_PATH), encoding='utf-8') as f:
        for number, line in enumerate(f, start=1):
            entry = line.strip()
            if not entry or entry.startswith('#'):
                continue
            where = '{}:{}'.format(LIST_PATH, number)
            fields = entry.split()
            if len(fields) != 3 or not fields[2].isdigit():
                errors.append('{}: expected `<move> <path> <count>`, found `{}`.'.format(where, entry))
                continue
            move, path, count = fields[0], fields[1], int(fields[2])
            if move not in MOVE_NAMES:
                errors.append('{}: {} is not a claim-bearing move ({}); delete this line.'.format(
                    where, move, ', '.join(MOVE_NAMES)))
                continue
            entries.append((number, move, path, count))
    return entries, errors


UNLISTED = ('{path}:{line}: calls {move} {count} time(s), and {list} allows {allowed}. {move} claims part of a '
            'chat\'s history complete; a new claim must hold its precondition (TelegramCore\'s '
            'Sources/State/CLAUDE.md, "The census"). Use a move that claims nothing (`.Random`, `addHole`) or, '
            'deliberately and in review, raise the count in {list}.')
STALE = '{where}: {path} now calls {move} {count} time(s); lower the count to {count} (the list only shrinks).'
GONE = '{where}: {path} no longer calls {move}; delete this line.'


def check(base_path, use_git=None):
    """Every problem found, one printable line each. An empty list means the check passed."""
    try:
        entries, errors = read_list(base_path)
    except FileNotFoundError:
        return ['{} is missing.'.format(LIST_PATH)]

    listed = {}
    previous = None
    for number, move, path, count in entries:
        where = '{}:{}'.format(LIST_PATH, number)
        key = (move, path)
        if key in listed:
            errors.append('{}: {} {} is listed twice; delete this line.'.format(where, move, path))
            continue
        listed[key] = (count, number)
        if previous is not None and key < previous:
            errors.append('{}: {} {} is out of order; keep the entries sorted by move, then path.'.format(
                where, move, path))
        previous = key
        if not is_in_scope(path):
            errors.append('{}: {} is not checked (a test path, or Postbox); delete this line.'.format(where, path))

    found = scan_tree(base_path, use_git=use_git)
    for (move, path), (count, line) in sorted(found.items(), key=lambda item: (item[0][1], item[0][0])):
        allowed = listed.get((move, path), (0, None))[0]
        if count > allowed:
            errors.append(UNLISTED.format(path=path, line=line, move=move, count=count, list=LIST_PATH,
                                          allowed=allowed))

    for (move, path), (allowed, number) in sorted(listed.items(), key=lambda item: item[1][1]):
        if not is_in_scope(path):
            continue
        where = '{}:{}'.format(LIST_PATH, number)
        count = found.get((move, path), (0, None))[0]
        if count == 0:
            if os.path.isfile(os.path.join(base_path, path)):
                errors.append(GONE.format(where=where, path=path, move=move))
            else:
                errors.append('{}: {} no longer exists; delete this line.'.format(where, path))
        elif count < allowed:
            errors.append(STALE.format(where=where, path=path, move=move, count=count))
    return errors


def run(base_path, use_git=None):
    """Print any problems to stderr and return the exit status (0 means the check passed)."""
    errors = check(base_path, use_git=use_git)
    if not errors:
        return 0
    PostboxImportCheck._emit('ClaimCallersCheck: {} problem(s):'.format(len(errors)))
    for error in errors:
        PostboxImportCheck._emit('  ' + error)
    return 1


if __name__ == '__main__':
    arguments = sys.argv[1:]
    if arguments and arguments[0] == '--census':
        base = arguments[1] if len(arguments) > 1 else os.getcwd()
        for (move, path), count in sorted(census(base).items()):
            print('{} {} {}'.format(move, path, count))
        sys.exit(0)
    sys.exit(run(arguments[0] if arguments else os.getcwd()))
