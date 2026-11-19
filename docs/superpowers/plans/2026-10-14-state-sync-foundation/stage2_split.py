#!/usr/bin/env python3
"""Stage 2 of the state-sync refactor: split AccountStateManagementUtils.swift into Sources/State/Sync/*.swift.

Usage: python3 stage2_split.py <worktree root> [--dry-run]

A pure move. Every top-level declaration (with the `///`, `//` and `@` lines directly above it) goes, verbatim and in
its original relative order, to the file its NAME maps to. The only rewrite: a `private`/`fileprivate` top-level
declaration referenced from another target file loses that modifier (becomes internal). The set of such promotions is
computed and must equal EXPECTED_PROMOTIONS, so a change in the call graph stops the script instead of silently
widening access. Each promoted name must not be declared anywhere else in TelegramCore (Sources or Tests): Swift has
no access-based shadowing inside a module, so a same-signature `private` copy elsewhere would turn its file's calls
ambiguous.

Checks before anything is written: every declaration is mapped; nothing non-blank sits between declarations except
imports and attached comments; no target file exists; the multiset of non-blank, non-import lines (promoted lines
compared without the removed modifier) is identical before and after; each declaration's text occurs exactly once,
contiguously, in the output. Then the new files are written and the original is deleted.

Python 3 standard library only.
"""
import collections
import os
import re
import sys

SOURCE = 'submodules/TelegramCore/Sources/State/AccountStateManagementUtils.swift'
TARGET_DIR = 'submodules/TelegramCore/Sources/State/Sync'
MODULE_DIRS = ['submodules/TelegramCore/Sources', 'submodules/TelegramCore/Tests']

# Target file -> top-level declaration names (all overloads of a name go together). Order of keys = order the files
# are reported in; order inside a file = original order. `reactionGeneratedEvent` sits at the top of the source but is
# called only from replayFinalState, so it goes with the replay (and stays private). SyncChannelRecovery.swift is not
# created at this stage: the post-switch channel recovery code (171825ce49 lines 2077-2150) is the tail of
# finalStateWithUpdatesAndServerTime and only becomes separable in stage 3.
MAPPING = collections.OrderedDict([
    ('SyncSnapshot.swift', [
        'peerIdsFromUpdateGroups', 'activeChannelsFromUpdateGroups', 'associatedMessageIdsFromUpdateGroups',
        'peerIdsRequiringLocalChatStateFromUpdates', 'peerIdsRequiringLocalChatStateFromUpdateGroups',
        'locallyGeneratedMessageTimestampsFromUpdateGroups', 'associatedStoredStories', 'peerIdsFromDifference',
        'activeChannelsFromDifference', 'associatedMessageIdsFromDifference',
        'peerIdsRequiringLocalChatStateFromDifference', 'locallyGeneratedMessageTimestampsFromDifference',
        'shouldUseStoredPeerChatInfoForPeerWithoutValidInclusion', 'initialStateWithPeerIds',
        'initialStateWithUpdateGroups', 'initialStateWithDifference',
    ]),
    ('SyncSequencing.swift', ['finalStateWithUpdateGroups']),
    ('SyncDifference.swift', ['finalStateWithDifference']),
    ('UpdateInterpreter.swift', ['sortedUpdates', 'finalStateWithUpdates', 'finalStateWithUpdatesAndServerTime']),
    ('SyncResolve.swift', [
        'FetchedForumThreads', 'resolveForumThreads', 'resolveStories', 'resolveAssociatedStories',
        'extractEmojiFileIds', 'messagesFromOperations', 'reactionsFromState', 'resolveAssociatedMessages',
        'resolveMissingPeerChatInfos',
    ]),
    ('ChannelPolling.swift', ['pollChannelOnce', 'standalonePollChannelOnce', 'keepPollingChannel', 'resetChannels', 'pollChannel']),
    ('StateReplay.swift', [
        'reactionGeneratedEvent', 'verifyTransaction', 'OptimizeAddMessagesState', 'optimizedOperations',
        'recordPeerActivityTimestamp', 'upsertEphemeralReplacement', 'deleteEphemeralMessages', 'recordUpdatedWebpage',
        'replayFinalState',
    ]),
])

# private -> internal, because a caller lands in another file (callee file <- caller files):
#   finalStateWithUpdates        UpdateInterpreter <- SyncSequencing, SyncDifference
#   pollChannel                  ChannelPolling    <- UpdateInterpreter
#   resolveAssociatedMessages    SyncResolve       <- UpdateInterpreter, ChannelPolling
#   resolveMissingPeerChatInfos  SyncResolve       <- UpdateInterpreter, ChannelPolling
EXPECTED_PROMOTIONS = {'finalStateWithUpdates', 'pollChannel', 'resolveAssociatedMessages', 'resolveMissingPeerChatInfos'}

IMPORT_RE = re.compile(r'^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+\w+')
DECL_RE = re.compile(
    r'^(?P<mods>(?:(?:public|package|internal|fileprivate|private|final|indirect)\s+)*)'
    r'(?P<kind>func|class|struct|enum|extension|protocol|typealias|let|var|actor)\s+'
    r'(?P<name>[A-Za-z_][A-Za-z0-9_]*)'
)
ATTACHED_RE = re.compile(r'^(?://|@)')
BLOCK_KINDS = ('func', 'class', 'struct', 'enum', 'extension', 'protocol', 'actor')
ACCESS_PREFIX_RE = re.compile(r'^(?:private|fileprivate)\s+')


def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


def parse(lines):
    """Returns (imports, decls). A decl is a dict with name, kind, mods, lead, start, end (0-based, inclusive)."""
    imports = []
    decls = []
    n = len(lines)
    i = 0
    pending = []  # indices of attached comment/attribute lines waiting for a decl
    while i < n:
        line = lines[i]
        if line.strip() == '':
            if pending:
                fail('free-standing comment at line {} (blank line before the next declaration); attach or map it by hand'.format(pending[0] + 1))
            i += 1
            continue
        if IMPORT_RE.match(line):
            if pending:
                fail('comment directly above an import at line {}'.format(i + 1))
            imports.append(line)
            i += 1
            continue
        m = DECL_RE.match(line)
        if m:
            kind = m.group('kind')
            single_line = ('{' in line and line.count('{') == line.count('}')) or (kind not in BLOCK_KINDS and '{' not in line)
            if single_line:
                end = i
            else:
                j = i + 1
                while j < n and not re.match(r'^\}\s*$', lines[j]):
                    if DECL_RE.match(lines[j]) or IMPORT_RE.match(lines[j]):
                        fail('line {} looks like a top-level declaration inside {} (line {})'.format(j + 1, m.group('name'), i + 1))
                    j += 1
                if j >= n:
                    fail('no closing brace for {} (line {})'.format(m.group('name'), i + 1))
                end = j
            lead = pending[0] if pending else i
            decls.append(dict(name=m.group('name'), kind=kind, mods=m.group('mods').split(), lead=lead, start=i, end=end))
            pending = []
            i = end + 1
            continue
        if ATTACHED_RE.match(line) and not line.startswith(' '):
            pending.append(i)
            i += 1
            continue
        fail('unrecognised top-level line {}: {!r}'.format(i + 1, line[:100]))
    if pending:
        fail('comment/attribute lines {} are not attached to any declaration'.format([k + 1 for k in pending]))
    return imports, decls


def code_part(line):
    """The line without a trailing // comment (good enough for reference search; string contents may give a false
    positive, which only shows up as an unexpected promotion and stops the script)."""
    index = line.find('//')
    return line if index < 0 else line[:index]


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    source_path = os.path.join(root, SOURCE)
    target_dir = os.path.join(root, TARGET_DIR)
    with open(source_path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('source does not end with a newline')
    lines = text[:-1].split('\n')

    imports, decls = parse(lines)
    if not imports:
        fail('no imports found')

    target_of = {}
    for target, names in MAPPING.items():
        for name in names:
            if name in target_of:
                fail('{} mapped twice'.format(name))
            target_of[name] = target
    unmapped = sorted(set(d['name'] for d in decls if d['name'] not in target_of))
    if unmapped:
        fail('unmapped top-level declarations: {}'.format(unmapped))
    present = set(d['name'] for d in decls)
    for name in sorted(set(target_of) - present):
        print('note: mapped name not present in source (deleted earlier?): {}'.format(name))

    # Which private top-level names are referenced from another target file?
    promotions = set()
    cross_refs = collections.defaultdict(set)
    for name in sorted(present):
        rx = re.compile(r'(?<![A-Za-z0-9_.])' + re.escape(name) + r'(?![A-Za-z0-9_])')
        for d in decls:
            for k in range(d['start'], d['end'] + 1):
                if d['name'] == name and k == d['start']:
                    continue
                if rx.search(code_part(lines[k])):
                    if target_of[d['name']] != target_of[name]:
                        cross_refs[name].add(target_of[d['name']])
                    break
    for name, files in sorted(cross_refs.items()):
        mods = next(d['mods'] for d in decls if d['name'] == name)
        if 'private' in mods or 'fileprivate' in mods:
            promotions.add(name)
        print('cross-file reference: {} ({}) <- {}'.format(name, target_of[name], ', '.join(sorted(files))))
    if promotions != EXPECTED_PROMOTIONS:
        fail('promotions {} differ from EXPECTED_PROMOTIONS {}; review the call graph'.format(sorted(promotions), sorted(EXPECTED_PROMOTIONS)))

    # A promoted name must not be declared anywhere else in the module.
    decl_rx = {name: re.compile(r'^\s*(?:@\w+\s+)*(?:(?:public|package|internal|fileprivate|private|final|static|class|override|mutating)\s+)*(?:func|class|struct|enum|protocol|typealias|let|var)\s+' + re.escape(name) + r'\b') for name in promotions}
    for module_dir in MODULE_DIRS:
        for dirpath, _, filenames in os.walk(os.path.join(root, module_dir)):
            for filename in filenames:
                if not filename.endswith('.swift'):
                    continue
                path = os.path.join(dirpath, filename)
                if os.path.abspath(path) == os.path.abspath(source_path):
                    continue
                with open(path, encoding='utf-8', errors='replace') as f:
                    for number, other in enumerate(f, 1):
                        for name, rx in decl_rx.items():
                            if rx.match(other):
                                fail('promoted name {} is also declared at {}:{}'.format(name, os.path.relpath(path, root), number))

    # Build each target file.
    outputs = collections.OrderedDict((target, []) for target in MAPPING)
    rewritten = {}  # line index -> new text
    for d in decls:
        block = lines[d['lead']:d['end'] + 1]
        if d['name'] in promotions:
            offset = d['start'] - d['lead']
            new_first = ACCESS_PREFIX_RE.sub('', block[offset], count=1)
            if new_first == block[offset]:
                fail('could not drop the access modifier of {}'.format(d['name']))
            block = block[:offset] + [new_first] + block[offset + 1:]
            rewritten[d['start']] = new_first
            print('promoted: {} ({}): {!r} -> {!r}'.format(d['name'], target_of[d['name']], lines[d['start']][:60], new_first[:60]))
        d['block'] = block
        outputs[target_of[d['name']]].append(block)
    for target in list(outputs):
        if not outputs[target]:
            print('note: {} would be empty; not created'.format(target))
            del outputs[target]

    contents = collections.OrderedDict()
    for target, blocks in outputs.items():
        body = '\n\n'.join('\n'.join(block) for block in blocks)
        contents[target] = '\n'.join(imports) + '\n\n' + body + '\n'

    # Verification 1: multiset of non-blank, non-import lines.
    def significant(seq):
        return [l for l in seq if l.strip() != '' and not IMPORT_RE.match(l)]
    before = collections.Counter(significant(rewritten.get(k, l) for k, l in enumerate(lines)))
    after = collections.Counter()
    for content in contents.values():
        after.update(significant(content[:-1].split('\n')))
    if before != after:
        missing = before - after
        extra = after - before
        fail('line multisets differ; missing {} lines, extra {} lines; e.g. missing {!r} extra {!r}'.format(
            sum(missing.values()), sum(extra.values()), next(iter(missing), None), next(iter(extra), None)))
    # Verification 2: every declaration's text occurs exactly once, contiguously, in the output.
    joined = '\n'.join(contents.values())
    for d in decls:
        block_text = '\n'.join(d['block'])
        count = joined.count(block_text)
        if count != 1 and not (count > 1 and len(d['block']) == 1):
            fail('declaration {} (line {}) occurs {} times in the output'.format(d['name'], d['start'] + 1, count))
    # Verification 3: every output file carries the original imports, in order.
    for target, content in contents.items():
        if not content.startswith('\n'.join(imports) + '\n\n'):
            fail('{} lost its imports'.format(target))

    print('verified: {} declarations, {} significant lines, {} files'.format(len(decls), sum(before.values()), len(contents)))
    for target, content in contents.items():
        print('  {:<26} {:>5} lines'.format(target, content.count('\n')))

    if dry_run:
        print('dry run: nothing written')
        return
    for target in contents:
        if os.path.exists(os.path.join(target_dir, target)):
            fail('{} already exists'.format(os.path.join(TARGET_DIR, target)))
    os.makedirs(target_dir, exist_ok=True)
    for target, content in contents.items():
        with open(os.path.join(target_dir, target), 'w', encoding='utf-8') as f:
            f.write(content)
    os.remove(source_path)
    print('wrote {} files to {}, deleted {}'.format(len(contents), TARGET_DIR, SOURCE))
    print('next: git add -A {} && git diff --cached -M --color-moved=dimmed-zebra --stat'.format(os.path.dirname(SOURCE)))


if __name__ == '__main__':
    main()
