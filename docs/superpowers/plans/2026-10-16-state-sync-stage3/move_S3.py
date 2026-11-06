#!/usr/bin/env python3
"""Stage 3, task S3: move the channel recovery tail of finalStateWithUpdatesAndServerTime into
Sync/SyncChannelRecovery.swift as finalStateWithChannelRecovery(...).

Usage: python3 move_S3.py <repo root> [--dry-run]

Runs after S2 (the tail already reads `channelRecovery`, and SyncChannelRecovery.swift exists with
ChannelRecoveryRequests). A pure move: the tail, from `var pollChannelSignals` to the last line before the
function's closing brace, goes verbatim (same indentation, same order) into a new top-level function appended to
SyncChannelRecovery.swift, and is replaced in UpdateInterpreter.swift by one `return` calling it. The function's
parameters carry the tail's names (`state updatedState:`), so not one moved line changes.

Checks before anything is written:
- the anchor line occurs exactly once and lies inside finalStateWithUpdatesAndServerTime, whose body is indented
  throughout (no column-0 line before its closing brace), and the tail ends with the `    }` closing the resolve
  chain;
- the tail names no local or parameter of the old function that the new one does not receive (a name that the
  new scope could silently bind to something else), and uses every parameter the new function declares;
- the new function's name is not declared anywhere in TelegramCore (Sources or Tests);
- the multiset of non-blank lines of both files before, plus the added lines (doc comment, signature, closing
  brace, call), equals the multiset after; the tail occurs exactly once, contiguously, in the target and its anchor
  no longer occurs in the source.
Prints OK and writes both files, or prints FAIL and writes nothing. Python 3 standard library only.
"""
import collections
import os
import re
import sys

SOURCE = 'submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift'
TARGET = 'submodules/TelegramCore/Sources/State/Sync/SyncChannelRecovery.swift'
MODULE_DIRS = ['submodules/TelegramCore/Sources', 'submodules/TelegramCore/Tests']

FUNCTION_HEAD = 'private func finalStateWithUpdatesAndServerTime('
ANCHOR = '    var pollChannelSignals: [Signal<(AccountMutableState, Bool, Int32?), NoError>] = []'
NEW_NAME = 'finalStateWithChannelRecovery'

DOC = [
    '/// Recovers the channels an update batch could not apply in place (`channelRecovery`), then resolves what the',
    '/// state references. On the push path (`shouldResetChannels` false) each channel is polled on its own branch of the',
    '/// state (`pollChannel`) and the branches are merged back in `channelRecovery.channelIds` order. On the difference',
    '/// path the channels are reset (`resetChannels`), inline, or after the difference through `asyncResetChannels`',
    '/// when the caller passes it. Then forum threads, associated messages, associated stories and missing chat infos',
    '/// are resolved, in that order.',
]
SIGNATURE = ('func ' + NEW_NAME + '(accountPeerId: PeerId, postbox: Postbox, network: Network, state updatedState: '
             'AccountMutableState, channelRecovery: ChannelRecoveryRequests, shouldPoll: Bool, missingUpdates: Bool, '
             'shouldResetChannels: Bool, asyncResetChannels: (([(peer: Peer, pts: Int32?)]) -> Void)?) -> '
             'Signal<AccountFinalState, NoError> {')
CALL = ('    return ' + NEW_NAME + '(accountPeerId: accountPeerId, postbox: postbox, network: network, state: '
        'updatedState, channelRecovery: channelRecovery, shouldPoll: shouldPoll, missingUpdates: missingUpdates, '
        'shouldResetChannels: shouldResetChannels, asyncResetChannels: asyncResetChannels)')

# Names the new function receives (each must occur in the tail) and names of the old function's scope that it does
# not receive (none may occur in the tail: in the new file they would be unbound, or bound to something else).
PASSED = ['accountPeerId', 'postbox', 'network', 'updatedState', 'channelRecovery', 'shouldPoll', 'missingUpdates',
          'shouldResetChannels', 'asyncResetChannels']
NOT_PASSED = ['updates', 'updatesDate', 'serverTime', 'currentTime', 'TypingDraftText', 'sortedUpdates',
              'channelsToPoll', 'missingUpdatesFromChannels', 'requestChannelPoll']


def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


def code_part(line):
    """The line without string literals and a trailing // comment (good enough for the name checks)."""
    line = re.sub(r'"(?:[^"\\]|\\.)*"', '""', line)
    index = line.find('//')
    return line if index < 0 else line[:index]


def mentions(lines, name):
    rx = re.compile(r'(?<![A-Za-z0-9_])' + re.escape(name) + r'(?![A-Za-z0-9_])')
    return [k for k, line in enumerate(lines) if rx.search(code_part(line))]


def significant(lines):
    return collections.Counter(line for line in lines if line.strip() != '')


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    source_path = os.path.join(root, SOURCE)
    target_path = os.path.join(root, TARGET)
    for path in (source_path, target_path):
        if not os.path.exists(path):
            fail('{} does not exist (run S1 and S2 first)'.format(os.path.relpath(path, root)))
    with open(source_path, encoding='utf-8') as f:
        source_text = f.read()
    with open(target_path, encoding='utf-8') as f:
        target_text = f.read()
    if not source_text.endswith('\n') or not target_text.endswith('\n'):
        fail('a file does not end with a newline')
    source = source_text[:-1].split('\n')
    target = target_text[:-1].split('\n')

    if 'struct ChannelRecoveryRequests {' not in target:
        fail('{} does not declare ChannelRecoveryRequests (S2 not applied?)'.format(TARGET))

    heads = [k for k, line in enumerate(source) if line.startswith(FUNCTION_HEAD)]
    if len(heads) != 1:
        fail('{} found {} times'.format(FUNCTION_HEAD, len(heads)))
    head = heads[0]
    end = None
    for k in range(head + 1, len(source)):
        if source[k] == '}':
            end = k
            break
        if source[k] != '' and not source[k].startswith(' '):
            fail('column-0 line {} inside the function: {!r}'.format(k + 1, source[k][:80]))
    if end is None:
        fail('no closing brace for the function')

    anchors = [k for k, line in enumerate(source) if line == ANCHOR]
    if len(anchors) != 1:
        fail('anchor found {} times'.format(len(anchors)))
    start = anchors[0]
    if not head < start < end:
        fail('anchor (line {}) is outside the function (lines {}-{})'.format(start + 1, head + 1, end + 1))
    tail = source[start:end]
    if tail[-1] != '    }':
        fail('the tail ends with {!r}, expected the resolve chain\'s closing "    }}"'.format(tail[-1]))
    if source[start - 1].strip() != '':
        fail('no blank line above the anchor')
    if not tail[1].startswith('    if channelRecovery.isEmpty {'):
        fail('the tail does not read channelRecovery (S2 not applied?): {!r}'.format(tail[1]))

    for name in PASSED:
        if not mentions(tail, name):
            fail('the tail does not use {}, which the new function receives'.format(name))
    for name in NOT_PASSED:
        hits = mentions(tail, name)
        if hits:
            fail('the tail uses {} (line {}), which the new function does not receive'.format(name, start + hits[0] + 1))
    # `state` is the old function's parameter; the new one binds only the label. Every use in the tail must be an
    # argument label (`state:`) or a closure/loop binding, never a free reference.
    for k in mentions(tail, 'state'):
        line = code_part(tail[k])
        free = re.sub(r'\bstate\s*:', '', line)
        free = re.sub(r'for \(state,', '', free)
        free = re.sub(r'finalState\.merge\(state\)', '', free)
        if re.search(r'(?<![A-Za-z0-9_.])state(?![A-Za-z0-9_])', free):
            fail('line {} may read the old `state` parameter: {!r}'.format(start + k + 1, tail[k].strip()[:100]))

    decl_rx = re.compile(r'^\s*(?:(?:public|internal|fileprivate|private)\s+)?func\s+' + NEW_NAME + r'\b')
    for module_dir in MODULE_DIRS:
        for dirpath, _, filenames in os.walk(os.path.join(root, module_dir)):
            for filename in filenames:
                if filename.endswith('.swift'):
                    path = os.path.join(dirpath, filename)
                    with open(path, encoding='utf-8', errors='replace') as f:
                        for number, line in enumerate(f, 1):
                            if decl_rx.match(line) or (NEW_NAME + '(') in line:
                                fail('{} already appears at {}:{}'.format(NEW_NAME, os.path.relpath(path, root), number))

    new_source = source[:start] + [CALL] + source[end:]
    added_target = [''] + DOC + [SIGNATURE] + tail + ['}']
    new_target = target + added_target

    before = significant(source) + significant(target)
    after = significant(new_source) + significant(new_target)
    added = significant(DOC + [SIGNATURE, '}', CALL])
    if before + added != after:
        missing = (before + added) - after
        extra = after - (before + added)
        fail('line multisets differ: missing {} extra {}'.format(dict(missing), dict(extra)))
    tail_text = '\n'.join(tail)
    joined_target = '\n'.join(new_target)
    if joined_target.count(tail_text) != 1:
        fail('the tail occurs {} times in the target'.format(joined_target.count(tail_text)))
    if ANCHOR in new_source or '\n'.join(new_source).count(CALL) != 1:
        fail('the source still holds the anchor, or the call is not there exactly once')

    print('verified: {} tail lines ({} non-blank) moved from {}:{}-{} to {}'.format(
        len(tail), sum(significant(tail).values()), SOURCE, start + 1, end, TARGET))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(source_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(new_source) + '\n')
    with open(target_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(new_target) + '\n')
    print('OK')


if __name__ == '__main__':
    main()
