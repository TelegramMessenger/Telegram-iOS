#!/usr/bin/env python3
"""Stage 5, task F1: finalize's steps become named methods in StateReplay+Finalize.swift.

Usage: python3 move_F1.py <repo root> [--dry-run]

Runs on the tree after C1 (and after M1 and B1, which do not touch `finalize()`). It finds everything by structure
and by exact text, never by line number:
  - in StateReplay.swift, the top-level `final class ReplayContext {` (once) and, at depth 1 inside it, the one
    `    func finalize() {` directly under C1's doc line (FINALIZE_DOC_C1); its body by brace depth;
  - in that body, the 24 steps of design section 4 (STEPS): each starts at its exact stripped first line, found once
    among the body's top-level lines (depth 2), in this order, and runs to the last non-blank line before the next
    step's first line (the last one to the body's end).

What it writes, design 1.7:
  - StateReplay.swift: C1's doc line and `finalize()`'s body are replaced by FINALIZE_DOC and the 24 calls
    `self.<step>()`, with FIRE_AND_FORGET_COMMENT above `self.applyLangPackDifferences()`; nothing else changes;
  - StateReplay+Finalize.swift (new): StateReplay.swift's import block, '', FILE_DOC, `extension ReplayContext {`,
    the 24 methods in order separated by a line of four spaces ('    '), `}`. A method is its `///` line(s) (a doc
    whose `    /// ` line would pass 120 columns wraps into two lines at a word boundary, the first as long as fits),
    `    func <step>() {`, the step's lines unchanged (at 8 before and after; blank lines inside a step are ''), `    }`.
    Blank lines between steps are dropped.

Checks before anything is written: the structure above; the body's first non-blank line is step 1's first line; each
step is a sequence of complete statements (it starts at depth 2, never goes below it, ends at depth 2, and its
parentheses and brackets balance); every non-blank step line is indented by at least 8; no top-level `defer` or
`guard` (their scope is the rest of `finalize()`); no `return` outside closures, no `fallthrough`, no unlabelled
`break`/`continue` without an enclosing loop or switch inside its step, and every labelled one names a label of its own
step; the names declared at a step's top level are exactly `resetForumTopicResults` (step 2) and `keepArchivedUnmuted`
(step 12), and no other step names them; per step, the closures reading a member of ReplayContext (its 61 stored
properties, every method of the class and of its extensions, and the 24 step names), as a multiset of (stripped
opening line, member names), are exactly design table D rows 4-10 (STEP_CLOSURE_READS) and nothing else; no step name
occurs as an identifier (bare or after a dot) in the code of StateReplay.swift or of any file extending ReplayContext;
the new file does not exist. Then, on the output: both files' braces balance; `finalize()` is exactly FINALIZE_TEXT;
each step occurs once, contiguously, framed by its doc, header and closing brace; each method is declared once and
called once; the multiset of non-blank stripped lines is unchanged once the generated lines and C1's doc line are
accounted for; the text before and after `finalize()` is unchanged. A second run is refused (StateReplay+Finalize.swift
exists, or `finalize()` already starts with `self.addHolesFromPreviousState()`).

Python 3 standard library only.
"""
import collections
import glob
import os
import re
import sys

TARGET = 'submodules/TelegramCore/Sources/State/Sync/StateReplay.swift'
NEW_FILE = 'submodules/TelegramCore/Sources/State/Sync/StateReplay+Finalize.swift'
SYNC_DIR = 'submodules/TelegramCore/Sources/State/Sync'
CLASS_LINE = 'final class ReplayContext {'
EXTENSION_LINE = 'extension ReplayContext {'
FINALIZE_LINE = '    func finalize() {'
FINALIZE_DOC_C1 = '    /// The steps after every operation: the tail of `replayFinalState`, statement for statement.'
IMPORT_BLOCK = [
    'import Foundation',
    'import Postbox',
    'import SwiftSignalKit',
    'internal import TelegramApi',
    'import MtProtoKit',
    'import EncryptionProvider',
]
STORED_PROPERTIES = 61

# Design section 4: (exact stripped first line, method, `///` text), in order.
STEPS = [
    ('for messageId in holesFromPreviousStateMessageIds {', 'addHolesFromPreviousState',
     "Adds each previous-state hole, from its start to just below the batch's top message there (to the end when the batch added none), and in the pinned tag from 1."),  # 1, base :1988-2004
    ('var resetForumTopicResults: [LoadMessageHistoryThreadsResult] = []', 'applyForumTopicListResets',
     "For each forum whose topic list was reset: re-opens every stored thread's history, then stores the reloaded topics, or clears the forum's thread state when the reload failed."),  # 2, base :2006-2026
    ('for (threadKey, difference) in messageThreadStatsDifferences {', 'applyMessageThreadStatsDifferences',
     "Applies each thread's reply-count change collected by the operations."),  # 3, base :2028-2030
    ('if !peerActivityTimestamps.isEmpty {', 'applyPeerActivityTimestamps',
     'Updates the last activity of the peers the replay saw active (authors of incoming messages, readers of outgoing ones).'),  # 4, base :2032-2034
    ('if !stickerPackOperations.isEmpty {', 'applyStickerPackOperations',
     'Applies the installed sticker pack operations in order, or queues a sync of each namespace it cannot apply them to.'),  # 5, base :2036-2213
    ('if !recentlyUsedStickers.isEmpty {', 'addRecentlyUsedStickers',
     'Moves the stickers the account sent to the top of the recent stickers, oldest first.'),  # 6, base :2215-2224
    ('if !slowModeLastMessageTimeouts.isEmpty {', 'applySlowModeTimeouts',
     'Stores, for each slow-mode group the account sent to without admin rights, until when it may send again.'),  # 7, base :2226-2251
    ('if syncRecentGifs {', 'applyRecentGifs',
     'Queues a saved-GIFs sync when one was asked for, or else moves the GIFs the account sent to the top of the recent GIFs.'),  # 8, base :2253-2266
    ('for peerId in recentlyUsedGuestChatBots {', 'addRecentlyUsedGuestChatBots',
     'Records the authors of incoming guest-chat messages to the account as recently used inline bots.'),  # 9, base :2268-2270
    ('for groupId in invalidateGroupStats {', 'invalidatePeerGroupStats',
     'Marks the peer groups whose message stats changed for synchronization.'),  # 10, base :2272-2274
    ('for chatPeerId in updatedSecretChatTypingActivities {', 'addSecretChatTypingActivities',
     "Turns each secret chat's typing notification into a typing activity of the chat's peer."),  # 11, base :2276-2286
    ('let keepArchivedUnmuted = fetchGlobalPrivacySettings(transaction: transaction).keepArchivedUnmuted', 'processAddedSecretMessages',
     "Reads the archive privacy setting, then decrypts each secret chat's queued messages until its keychain stops changing, unarchiving a chat that gets one unless archived chats stay muted."),  # 12, base :2290-2325
    ('for (chatPeerId, authorId) in addedSecretMessageAuthorIds {', 'clearTypingOfSecretMessageAuthors',
     'Clears the typing activity of each author of a decrypted secret message.'),  # 13, base :2327-2334
    ('if !pollLangPacks.isEmpty {', 'applyLangPackDifferences',
     'Fire-and-forget: queues a localization sync when a pack must be polled; otherwise applies the differences, oldest first, in an account-manager transaction.'),  # 14, base :2336-2369
    ('if !updatedThemes.isEmpty {', 'applyUpdatedThemes',
     'Stores the updated cloud themes and, fire-and-forget in an account-manager transaction, the current theme when it is one of them.'),  # 15, base :2371-2398
    ('if !webBrowserSettingsUpdates.isEmpty {', 'applyWebBrowserSettingsUpdates',
     'Applies the in-app browser settings changes in order.'),  # 16, base :2400-2408
    ('if !updatedWallpapers.isEmpty {', 'applyUpdatedWallpapers',
     "Stores each peer's updated wallpaper in its cached user data."),  # 17, base :2410-2422
    ('addedIncomingMessageIds.append(contentsOf: addedSecretMessageIds)', 'addSecretMessagesToIncomingIds',
     'Adds the decrypted secret messages to the incoming messages the result reports.'),  # 18, base :2424
    ('for id in mappedWalletMessageIds {', 'reconcileWalletTransferMessages',
     'Reconciles each pending wallet transfer whose message id the final state resolved.'),  # 19, base :2426-2430
    ('for (uniqueId, messageIdValue) in finalState.state.updatedOutgoingUniqueMessageIds {', 'deletePossiblyDeliveredMessages',
     'Deletes for everyone the confirmed outgoing messages the caller asked to remove if possibly delivered.'),  # 20, base :2432-2437
    ('if syncChatListFilters {', 'requestChatListFiltersSyncIfNeeded',
     'Requests a chat folder sync when an operation asked for one or could not apply a folder change.'),  # 21, base :2439-2441
    ('for update in storyUpdates {', 'synchronizeStoriesOfFeedPeers',
     'Queues a stories sync for each peer with an added story that the feed shows: a contact or member, neither hidden nor filtered.'),  # 22, base :2443-2467
    ('if let updatedStarsReactionsDefaultPrivacy {', 'applyStarsReactionsDefaultPrivacy',
     'Stores the paid-reaction default privacy when an operation changed it.'),  # 23, base :2469-2471
    ('if !liveTypingDraftUpdates.isEmpty {', 'applyLiveTypingDraftUpdates',
     "Applies the live typing drafts: a real message cancels its chat's draft, the latest update replaces it, a stop ends it."),  # 24, base :2473-2589
]
# The names declared at a step's top level (design 4: "Steps 2 and 12 hold finalize's two remaining top-level locals").
STEP_LOCALS = {'applyForumTopicListResets': ['resetForumTopicResults'], 'processAddedSecretMessages': ['keepArchivedUnmuted']}
# Design table D rows 4-10, by step: (stripped opening line, member names read).
STEP_CLOSURE_READS = {
    'applyLangPackDifferences': [
        ('let _ = (accountManager.transaction { [langPackDifferences = self.langPackDifferences, postbox = self.postbox] transaction -> Void in', ['langPackDifferences', 'postbox', 'transaction']),
        ('let _ = (postbox.transaction { transaction -> Void in', ['transaction']),
    ],
    'applyUpdatedThemes': [
        ('let themes = entries.map { entry -> TelegramTheme in', ['updatedThemes']),
        ('let _ = accountManager.transaction { [updatedThemes = self.updatedThemes] transaction in', ['transaction', 'updatedThemes']),
        ('transaction.updateSharedData(SharedDataKeys.themeSettings, { current in', ['updatedThemes']),
    ],
    'applyWebBrowserSettingsUpdates': [
        ('transaction.updatePreferencesEntry(key: PreferencesKeys.webBrowserSettings, { current in', ['webBrowserSettingsUpdates']),
    ],
    'applyLiveTypingDraftUpdates': [
        ('transaction.combineTypingDrafts(locations: Set(liveTypingDraftUpdates.keys), update: { key, current in', ['liveTypingDraftUpdates', 'transaction']),
    ],
}
FIRE_AND_FORGET_STEP = 'applyLangPackDifferences'
FIRE_AND_FORGET_COMMENT = '        // Fire-and-forget: each may start an account-manager transaction that runs after this one.'
FINALIZE_DOC = [
    '    /// The steps after every operation, in the order they ran as the tail of `replayFinalState`; each is a method in',
    '    /// `StateReplay+Finalize.swift`.',
    '    ///',
    '    /// Fire-and-forget: work the replay starts inside the transaction that runs after it, on another queue, and is',
    '    /// never waited for. Here, `applyLangPackDifferences` and `applyUpdatedThemes` start an account-manager',
    '    /// transaction each (the first may queue a Postbox transaction from there); among the content operations,',
    '    /// `applyDeleteMessagesWithGlobalIds` and `applyUpdateMinAvailableMessage` start `MediaBox.removeCachedResources`.',
]
# Design 1.7, exact text of `finalize()` after F1 (the generated text is checked against it).
FINALIZE_TEXT = '\n'.join(FINALIZE_DOC) + '''
    func finalize() {
        self.addHolesFromPreviousState()
        self.applyForumTopicListResets()
        self.applyMessageThreadStatsDifferences()
        self.applyPeerActivityTimestamps()
        self.applyStickerPackOperations()
        self.addRecentlyUsedStickers()
        self.applySlowModeTimeouts()
        self.applyRecentGifs()
        self.addRecentlyUsedGuestChatBots()
        self.invalidatePeerGroupStats()
        self.addSecretChatTypingActivities()
        self.processAddedSecretMessages()
        self.clearTypingOfSecretMessageAuthors()
        // Fire-and-forget: each may start an account-manager transaction that runs after this one.
        self.applyLangPackDifferences()
        self.applyUpdatedThemes()
        self.applyWebBrowserSettingsUpdates()
        self.applyUpdatedWallpapers()
        self.addSecretMessagesToIncomingIds()
        self.reconcileWalletTransferMessages()
        self.deletePossiblyDeliveredMessages()
        self.requestChatListFiltersSyncIfNeeded()
        self.synchronizeStoriesOfFeedPeers()
        self.applyStarsReactionsDefaultPrivacy()
        self.applyLiveTypingDraftUpdates()
    }'''
FILE_DOC = '/// The steps of `ReplayContext.finalize`, after every operation, in its order.'
METHOD_SEPARATOR = '    '
MAX_COLUMNS = 120


def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


# ---- Shared with move_C1.py (design 5.4's classifier and the scanners it uses), copied verbatim. ----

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


def code_lines_of(lines):
    return code_only('\n'.join(lines) + '\n')[:-1].split('\n')


def depths(code_lines, what):
    before, after = [], []
    depth = 0
    for line in code_lines:
        before.append(depth)
        depth += line.count('{') - line.count('}')
        if depth < 0:
            fail('{}: brace depth below zero'.format(what))
        after.append(depth)
    if depth != 0:
        fail('{}: braces do not balance'.format(what))
    return before, after


def closing_line(start, depth_after, code_lines):
    """The line closing the block opened on `start`: the first later line whose depth after is one less than
    `start`'s. It must be a bare `}`."""
    target = depth_after[start] - 1
    for j in range(start + 1, len(code_lines)):
        if depth_after[j] == target:
            if code_lines[j].strip() != '}':
                fail('block opened at line {} closes on a line that is not a bare brace: line {}'.format(start + 1, j + 1))
            return j
    fail('no closing brace for line {}'.format(start + 1))


def identifier_re(name):
    return re.compile(r'(?<![\w.$])' + re.escape(name) + r'(?!\w)')


IDENTIFIER_RE = re.compile(r'(?<![\w.$])([A-Za-z_]\w*)(?!\w)')
LABEL_DECL_RE = re.compile(r'(?<![\w.$])(\w+):\s*(?:for|while|repeat|switch|do|if)\b')
TRANSFER_RE = re.compile(r'(?<![\w.$])(break|continue|fallthrough|return)(?!\w)(?:[ \t]+(\w+))?')
BLOCK_KEYWORDS = ('if', 'guard', 'else', 'for', 'while', 'repeat', 'switch', 'do', 'catch', 'defer')
DECLARATION_KEYWORDS = ('func', 'init', 'enum', 'struct', 'class', 'final', 'extension', 'protocol', 'deinit')
LABEL_PREFIX_RE = re.compile(r'^\w+:\s*(?=(for|while|repeat|switch|do|if)\b)')


def classify_braces(code_lines):
    """Design 5.4: stage 3's brace classifier with its two fixes (a statement label before a keyword is skipped; a
    `{` at parenthesis depth 0 on a line that starts with `)` takes the kind of the statement that opened the group it
    closes), plus 'decl' for the braces of declarations (func, init, types), which are not closures. Returns, per
    line, the stack of open kinds at its start and the (column, stack after) event of each brace."""
    stack = []
    paren = 0
    saved = []
    starts = []
    events = []
    group_word = None
    saved_group = []
    for line in code_lines:
        starts.append(list(stack))
        line_events = []
        for col, ch in enumerate(line):
            if ch in '([':
                if paren == 0:
                    pre = line.strip()
                    while pre.startswith('}'):
                        pre = pre[1:].strip()
                    pre = LABEL_PREFIX_RE.sub('', pre)
                    w = re.match(r'^(\w+)', pre)
                    group_word = w.group(1) if w else ''
                paren += 1
            elif ch in ')]':
                paren -= 1
            elif ch == '{':
                if paren > 0:
                    kind = 'closure'
                else:
                    prefix = line[:col].strip()
                    while prefix.startswith('}'):
                        prefix = prefix[1:].strip()
                    if prefix.startswith(')') and group_word is not None:
                        word = group_word
                    else:
                        prefix = LABEL_PREFIX_RE.sub('', prefix)
                        w = re.match(r'^(\w+)', prefix)
                        word = w.group(1) if w else ''
                    if word in ('for', 'while', 'repeat'):
                        kind = 'loop'
                    elif word == 'switch':
                        kind = 'switch'
                    elif word in BLOCK_KEYWORDS:
                        kind = 'block'
                    elif word in DECLARATION_KEYWORDS:
                        kind = 'decl'
                    else:
                        kind = 'closure'
                stack.append(kind)
                saved.append(paren)
                saved_group.append(group_word)
                paren = 0
                group_word = None
                line_events.append((col, list(stack)))
            elif ch == '}':
                if not stack:
                    fail('brace classification underflow')
                stack.pop()
                paren = saved.pop()
                group_word = saved_group.pop()
                line_events.append((col, list(stack)))
        events.append(line_events)
    return starts, events


def stack_at(starts, events, line_index, col):
    stack = starts[line_index]
    for event_col, event_stack in events[line_index]:
        if event_col < col:
            stack = event_stack
        else:
            break
    return stack


def closures_reading(code_lines, plain_lines, members):
    """(stripped opening line, sorted member names) for each closure whose braces hold a member name as a bare
    identifier; a nested closure's names count for it and for every enclosing closure."""
    starts, events = classify_braces(code_lines)
    found = []
    member_set = set(members)
    for li, line_events in enumerate(events):
        previous = starts[li]
        for col, stack in line_events:
            if len(stack) > len(previous) and stack[-1] == 'closure':
                depth = len(stack)
                end = None
                for lj in range(li, len(code_lines)):
                    for c2, s2 in events[lj]:
                        if lj == li and c2 <= col:
                            continue
                        if len(s2) < depth:
                            end = (lj, c2)
                            break
                    if end:
                        break
                if end is None:
                    fail('unclosed closure at moved line {}'.format(li + 1))
                names = set()
                for lk in range(li, end[0] + 1):
                    for m in IDENTIFIER_RE.finditer(code_lines[lk]):
                        if lk == li and m.start() <= col:
                            continue
                        if lk == end[0] and m.start() >= end[1]:
                            continue
                        if m.group(1) in member_set:
                            names.add(m.group(1))
                if names:
                    found.append((plain_lines[li].strip(), tuple(sorted(names))))
            previous = stack
    return found


def transfers(code_lines, region, top_kinds):
    """Checks every break/continue/fallthrough/return of a moved region. `top_kinds` is the number of enclosing
    kinds the region itself opens (1 for the content loop, whose `for` is its first line; 0 for the steps)."""
    starts, events = classify_braces(code_lines)
    code = '\n'.join(code_lines)
    labels = set(LABEL_DECL_RE.findall(code))
    returns = []
    for li, line in enumerate(code_lines):
        for m in TRANSFER_RE.finditer(line):
            keyword, label = m.group(1), m.group(2)
            stack = stack_at(starts, events, li, m.start())
            if 'closure' in stack:
                continue
            if keyword == 'fallthrough':
                fail('{}: `fallthrough` at moved line {}'.format(region, li + 1))
            if keyword == 'return':
                returns.append((li, m.start()))
                continue
            if label and keyword in ('break', 'continue'):
                if label not in labels:
                    fail('{}: `{} {}` at moved line {} names a label outside the region'.format(region, keyword, label, li + 1))
                continue
            targets = [i for i, kind in enumerate(stack) if kind == 'loop' or (keyword == 'break' and kind == 'switch')]
            if not targets:
                fail('{}: `{}` at moved line {} has no enclosing loop or switch in the region'.format(region, keyword, li + 1))
            if targets[-1] < top_kinds:
                fail('{}: `{}` at moved line {} binds to the replay\'s own loop'.format(region, keyword, li + 1))
    return returns


def significant(lines):
    return [l.strip() for l in lines if l.strip() != '']


def contiguous_count(haystack, needle):
    return sum(1 for j in range(len(haystack) - len(needle) + 1) if haystack[j:j + len(needle)] == needle)


# ---- F1 ----

ANY_IDENTIFIER_RE = '(?<![\\w$]){}(?!\\w)'
TOP_DECL_RE = re.compile(r'^(?:let|var)\s+(\w+)')
TOP_TUPLE_DECL_RE = re.compile(r'^(?:let|var)\s*\(')
TOP_TYPE_OR_FUNC_RE = re.compile(r'^(?:(?:final|private|fileprivate)\s+)*(?:func|struct|enum|class)\s+(\w+)')


def read_lines(path):
    with open(path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('{} does not end with a newline'.format(path))
    return text, text[:-1].split('\n')


def wrap_doc(text):
    """The `///` line(s) of a method at indentation 4: one line when it fits in MAX_COLUMNS, else two, split at the
    last space that keeps the first within MAX_COLUMNS (design 4: the words are fixed)."""
    prefix = '    /// '
    if len(prefix + text) <= MAX_COLUMNS:
        return [prefix + text]
    cut = text.rfind(' ', 0, MAX_COLUMNS - len(prefix) + 1)
    if cut <= 0:
        fail('cannot wrap the doc {!r}'.format(text))
    first, second = prefix + text[:cut], prefix + text[cut + 1:]
    if len(second) > MAX_COLUMNS:
        fail('the doc {!r} needs more than two lines'.format(text))
    return [first, second]


def context_files(root, target_path):
    """StateReplay.swift and every other Sync file that extends ReplayContext, with their code-only lines."""
    files = []
    for path in sorted(glob.glob(os.path.join(root, SYNC_DIR, '*.swift'))):
        text, lines = read_lines(path)
        code = code_only(text)[:-1].split('\n')
        if os.path.abspath(path) == os.path.abspath(target_path) or any(c.strip() == EXTENSION_LINE for c in code):
            files.append((path, lines, code))
    return files


def members_of(files, target_path):
    """The stored properties of ReplayContext's class (depth 1 `let`/`var`) and every method of the class and of
    its extensions (depth 1 `func`)."""
    stored, methods = [], []
    for path, lines, code in files:
        before, after = depths(code, path)
        is_target = os.path.abspath(path) == os.path.abspath(target_path)
        opener = CLASS_LINE if is_target else EXTENSION_LINE
        tops = [k for k, c in enumerate(code) if before[k] == 0 and c.strip() == opener]
        for top in tops:
            close = closing_line(top, after, code)
            for k in range(top + 1, close):
                if before[k] != 1:
                    continue
                stripped = code[k].strip()
                m = re.match(r'^(?:let|var)\s+(\w+)', stripped)
                if m and is_target:
                    stored.append(m.group(1))
                m = re.match(r'^(?:(?:final|private|fileprivate|mutating)\s+)*func\s+(\w+)', stripped)
                if m:
                    methods.append(m.group(1))
    return stored, methods


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    path = os.path.join(root, TARGET)
    new_path = os.path.join(root, NEW_FILE)
    if not os.path.exists(path):
        fail('{} not found under {}'.format(TARGET, root))
    if os.path.exists(new_path):
        fail('{} already exists (F1 already applied?)'.format(NEW_FILE))
    text, lines = read_lines(path)
    code = code_only(text)[:-1].split('\n')
    before, after = depths(code, TARGET)

    # The class and finalize().
    classes = [k for k, c in enumerate(code) if before[k] == 0 and c.strip() == CLASS_LINE]
    if len(classes) != 1:
        fail('expected one top-level `{}` in {} (found {}; run C1 first)'.format(CLASS_LINE, TARGET, len(classes)))
    class_line = classes[0]
    class_close = closing_line(class_line, after, code)
    headers = [k for k, l in enumerate(lines) if l == FINALIZE_LINE]
    if len(headers) != 1 or not (class_line < headers[0] < class_close) or before[headers[0]] != 1 or after[headers[0]] != 2:
        fail('expected one `{}` at depth 1 inside ReplayContext'.format(FINALIZE_LINE.strip()))
    header = headers[0]
    close = closing_line(header, after, code)
    body = list(range(header + 1, close))
    nonblank = [k for k in body if lines[k].strip() != '']
    if nonblank and lines[nonblank[0]].strip() == 'self.' + STEPS[0][1] + '()':
        fail('finalize() already calls its steps (F1 already applied?)')
    if lines[header - 1] != FINALIZE_DOC_C1:
        fail('the line above `{}` is not C1\'s doc line {!r}'.format(FINALIZE_LINE.strip(), FINALIZE_DOC_C1))
    if lines[header - 2].lstrip().startswith('///'):
        fail('finalize()\'s doc is longer than C1\'s one line')
    if not nonblank or lines[nonblank[0]].strip() != STEPS[0][0]:
        fail('finalize()\'s first statement is not step 1\'s first line')

    # The steps.
    starts = []
    for first, name, _ in STEPS:
        hits = [k for k in body if before[k] == 2 and lines[k].strip() == first]
        if len(hits) != 1:
            fail('step {}: its first line occurs {} times at finalize()\'s top level (expected 1): {!r}'.format(name, len(hits), first))
        if starts and hits[0] <= starts[-1]:
            fail('step {} is out of order'.format(name))
        starts.append(hits[0])
    steps = []
    for index, (first, name, doc) in enumerate(STEPS):
        end_limit = starts[index + 1] if index + 1 < len(starts) else close
        last = max(k for k in range(starts[index], end_limit) if lines[k].strip() != '')
        step_lines = ['' if lines[k].strip() == '' else lines[k] for k in range(starts[index], last + 1)]
        for k in range(starts[index], last + 1):
            if before[k] < 2:
                fail('step {}: line {} is outside finalize()\'s body'.format(name, k + 1))
        if after[last] != 2:
            fail('step {}: its braces do not balance'.format(name))
        step_code = code[starts[index]:last + 1]
        joined = '\n'.join(step_code)
        if joined.count('(') != joined.count(')') or joined.count('[') != joined.count(']'):
            fail('step {}: its parentheses or brackets do not balance'.format(name))
        for line in step_lines:
            if line != '' and not line.startswith('        '):
                fail('step {}: a line is indented by less than 8: {!r}'.format(name, line))
        top_decls = []
        for k in range(starts[index], last + 1):
            if before[k] != 2 or code[k].strip() == '':
                continue
            stripped = code[k].strip()
            if re.match(r'^(defer|guard)\b', stripped):
                fail('step {}: a top-level `{}` at line {}'.format(name, stripped.split()[0], k + 1))
            if TOP_TUPLE_DECL_RE.match(stripped):
                fail('step {}: a top-level tuple declaration at line {} (not supported)'.format(name, k + 1))
            m = TOP_DECL_RE.match(stripped) or TOP_TYPE_OR_FUNC_RE.match(stripped)
            if m:
                top_decls.append(m.group(1))
        if top_decls != STEP_LOCALS.get(name, []):
            fail('step {}: its top-level declarations are {} (expected {})'.format(name, top_decls, STEP_LOCALS.get(name, [])))
        returns = transfers(code_lines_of(step_lines), 'step ' + name, 0)
        if returns:
            fail('step {}: a `return` outside closures at its line {}'.format(name, returns[0][0] + 1))
        steps.append((name, doc, step_lines, step_code))
    covered = set()
    for index in range(len(STEPS)):
        end_limit = starts[index + 1] if index + 1 < len(starts) else close
        covered.update(range(starts[index], end_limit))
    if any(k not in covered for k in nonblank):
        fail('a non-blank line of finalize() is in no step')

    # A step's top-level names are read by no other step.
    for name, locals_ in STEP_LOCALS.items():
        for local in locals_:
            rx = identifier_re(local)
            for other, _, _, other_code in steps:
                if other != name and any(rx.search(line) for line in other_code):
                    fail('{}, declared at the top level of step {}, is named in step {}'.format(local, name, other))

    # Members of ReplayContext; the step names are new to its text.
    files = context_files(root, path)
    stored, methods = members_of(files, path)
    if len(stored) != STORED_PROPERTIES or len(set(stored)) != STORED_PROPERTIES:
        fail('ReplayContext declares {} stored properties (expected {} distinct)'.format(len(stored), STORED_PROPERTIES))
    step_names = [s[1] for s in STEPS]
    if len(set(step_names)) != len(step_names):
        fail('the step names are not unique')
    for name in step_names:
        rx = re.compile(ANY_IDENTIFIER_RE.format(re.escape(name)))
        for file_path, _, file_code in files:
            hits = [k + 1 for k, line in enumerate(file_code) if rx.search(line)]
            if hits:
                fail('the step name {} already occurs in {} (line {})'.format(name, os.path.relpath(file_path, root), hits[0]))
    members = stored + methods + step_names

    # The closure-read check (design 5.4), per step.
    reads_total = 0
    for name, _, step_lines, _ in steps:
        reads = collections.Counter(closures_reading(code_lines_of(step_lines), step_lines, members))
        expected = collections.Counter((line, tuple(sorted(names))) for line, names in STEP_CLOSURE_READS.get(name, []))
        if reads != expected:
            fail('step {}: the closures reading members are not table D\'s: missing {}, extra {}'.format(
                name, dict(expected - reads), dict(reads - expected)))
        reads_total += sum(reads.values())

    # The import block.
    first_blank = lines.index('')
    if lines[:first_blank] != IMPORT_BLOCK:
        fail('StateReplay.swift\'s import block is not the expected six lines')

    # Generate.
    gen = []

    def g(line):
        gen.append(line)
        return line

    calls = []
    for name in step_names:
        if name == FIRE_AND_FORGET_STEP:
            calls.append(g(FIRE_AND_FORGET_COMMENT))
        calls.append(g('        self.{}()'.format(name)))
    finalize_lines = [g(l) for l in FINALIZE_DOC] + [FINALIZE_LINE] + calls + ['    }']
    if '\n'.join(finalize_lines) != FINALIZE_TEXT:
        fail('the generated finalize() differs from the design\'s text')
    new_lines = lines[:header - 1] + finalize_lines + lines[close + 1:]
    new_text = '\n'.join(new_lines) + '\n'

    file_lines = [g(l) for l in IMPORT_BLOCK] + ['', g(FILE_DOC), g(EXTENSION_LINE)]
    method_frames = []
    for index, (name, doc, step_lines, _) in enumerate(steps):
        if index > 0:
            file_lines.append(METHOD_SEPARATOR)
        doc_lines = [g(l) for l in wrap_doc(doc)]
        frame = doc_lines + [g('    func {}() {{'.format(name))] + step_lines + [g('    }')]
        method_frames.append(frame)
        file_lines += frame
    file_lines.append(g('}'))
    file_text = '\n'.join(file_lines) + '\n'

    # Checks on the output.
    new_code = code_only(new_text)[:-1].split('\n')
    depths(new_code, TARGET + ' (new)')
    file_code = code_only(file_text)[:-1].split('\n')
    fb, fa = depths(file_code, NEW_FILE)
    top_level = [k for k, c in enumerate(file_code) if fb[k] == 0 and c.strip() != '']
    extension_index = file_lines.index(EXTENSION_LINE)
    if top_level != list(range(len(IMPORT_BLOCK))) + [extension_index] or closing_line(extension_index, fa, file_code) != len(file_lines) - 1:
        fail('the new file is not the import block and one extension of ReplayContext')
    for name, frame in zip(step_names, method_frames):
        if contiguous_count(file_lines, frame) != 1:
            fail('step {} does not occur exactly once, contiguously, framed by its method'.format(name))
        declared = sum(1 for l in file_lines if l == '    func {}() {{'.format(name))
        called = sum(1 for l in new_lines if l.strip() == 'self.{}()'.format(name))
        if declared != 1 or called != 1:
            fail('step {} is declared {} times and called {} times (expected once each)'.format(name, declared, called))
    for line in file_lines:
        if len(line) > MAX_COLUMNS and line.lstrip().startswith('///'):
            fail('a generated doc line passes {} columns: {!r}'.format(MAX_COLUMNS, line))
    old = collections.Counter(significant(lines[header - 1:close + 1]))
    old[FINALIZE_DOC_C1.strip()] -= 1
    old = +old
    new = collections.Counter(significant(finalize_lines + file_lines))
    new.subtract(collections.Counter(significant(gen)))
    if any(v < 0 for v in new.values()):
        fail('a generated line is missing from the output')
    new = +new
    if old != new:
        fail('the multiset of significant lines changed: missing {} extra {}'.format(list((old - new).items())[:5], list((new - old).items())[:5]))
    if new_lines[:header - 1] != lines[:header - 1] or new_lines[header - 1 + len(finalize_lines):] != lines[close + 1:]:
        fail('the text around finalize() changed')

    wrapped = [name for name, frame in zip(step_names, method_frames) if frame[1].lstrip().startswith('///')]
    print('verified: {} steps'.format(len(steps)))
    print('  moved: {} significant lines; step locals: {}; {} closures reading members, in {}; docs wrapped: {}'.format(
        sum(len(significant(s[2])) for s in steps),
        ', '.join('{} ({})'.format(l, n) for n, ls in STEP_LOCALS.items() for l in ls),
        reads_total, ', '.join(STEP_CLOSURE_READS), len(wrapped)))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(new_path, 'w', encoding='utf-8') as f:
        f.write(file_text)
    with open(path, 'w', encoding='utf-8') as f:
        f.write(new_text)
    print('OK: wrote {} and {}'.format(TARGET, NEW_FILE))


if __name__ == '__main__':
    main()
