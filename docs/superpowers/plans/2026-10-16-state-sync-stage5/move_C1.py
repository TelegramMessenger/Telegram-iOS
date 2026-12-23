#!/usr/bin/env python3
"""Stage 5, task C1: ReplayContext holds replayFinalState's locals; the loop, the tail and the result become its methods.

Usage: python3 move_C1.py <repo root> [--dry-run]

Runs on the tree after P1 (move_P1.py and P1's JSON edits). It finds everything by structure and by exact text,
never by line number, in StateReplay.swift:
  - the top-level `func replayFinalState(` (the last declaration of the file), its body by brace depth;
  - the verify statement (design 5.3: the body's first statement, an `if` starting `if policy.verifiesTransaction`
    whose block ends with `return nil`), copied as text;
  - then `let prepass = ReplayPrepass.prepare(...)` and P1's seven bindings (design 1.3), in that order;
  - then the DECLARATION region: 43 single-line `var`s (table C rows 1-43, in order), `enum LiveTypingDraftUpdate`,
    `struct PeerIdAndMessageNamespace`, `final class MessageThreadStatsRecord` and
    `func addMessageThreadStatsDifference(threadKey:...)`, and nothing else;
  - the content loop `for operation in optimizedOperations(finalState.state.operations) {` (once, at depth 1);
  - the TAIL after it: the FINALIZE steps, from `for messageId in holesFromPreviousStateMessageIds {`, holding the
    two depth-1 declarations of table C rows 44-45, and the RESULT, `return AccountReplayedFinalState(` to the
    function's closing brace.

What it writes (StateReplay.swift only), design 1.1 and 1.4:
  - the function's body becomes the verify statement, '', the `let prepass` line and the four lines of ENTRY;
  - after it, '' and `final class ReplayContext` with: the 9 inputs (table A, generated `let`s), the 7 prepass
    values (table B, generated declarations), the 45 accumulators (table C: the base declarations verbatim), each
    under its `///` line; the three local types verbatim; an `init` taking the inputs and the prepass; the local func
    verbatim, now a method; `applyContentOperations()` (the content loop), `finalize()` (the tail's steps, without
    the two declarations of rows 44-45) and `buildResult()` (the result), each moved verbatim, re-indented +4.
    Every whitespace-only line it writes is ''.
  - The only text that changes inside the moved lines is REWRITES (design ruling 4), each applied exactly once.

Checks before anything is written: the structure above; the inputs are the signature's parameters with their types
(all but `auxiliaryMethods`), and the prepass values are ReplayPrepass's fields with their types; member names are
unique and none is referenced in the function before its declaration; every accumulator's initial value is pure
(`[]`, `[:]`, `Set<T>()`, `false`, or none for an optional); no `return` outside closures in the loop or the steps,
and only the result's own `return` there; no unlabelled `break`/`continue` binds to the content loop or leaves the
steps, every labelled one names a label of its own region, no `fallthrough`; the switch's 86 labels are unchanged and
in order (depth 4 in the new method); the generated method names occur nowhere in the moved text; the closure-read
check (design 5.4): the closures in the moved text that read a member, as a multiset of (stripped opening line, set
of member names), are exactly table D's 12 rows; the multiset of non-blank lines, compared stripped, is identical once
the generated lines, the seven bindings and the three rewrites are accounted for; each moved block occurs verbatim
(re-indented) and contiguously, once; the output's braces balance. A second run is refused (`final class
ReplayContext {` exists).

Python 3 standard library only.
"""
import collections
import os
import re
import sys

TARGET = 'submodules/TelegramCore/Sources/State/Sync/StateReplay.swift'
PREPASS_FILE = 'submodules/TelegramCore/Sources/State/Sync/StateReplayPrepass.swift'
FUNCTION_LINE = 'func replayFinalState('
LOOP_LINE = 'for operation in optimizedOperations(finalState.state.operations) {'
VERIFY_PREFIX = 'if policy.verifiesTransaction'
PREPARE_CALL = 'let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: finalState)'
FINALIZE_FIRST = 'for messageId in holesFromPreviousStateMessageIds {'
RESULT_FIRST = 'return AccountReplayedFinalState('
CLASS_LINE = 'final class ReplayContext {'
UNREAD_PARAMETER = 'auxiliaryMethods'

# Table A: the inputs (name, generated declaration, `///` line), in the signature's order.
TABLE_A = [
    ('accountManager', 'let accountManager: AccountManager<TelegramAccountManagerTypes>', 'Input. `finalize` starts its language-pack and theme transactions on it.'),
    ('postbox', 'let postbox: Postbox', 'Input. The language-pack fallback transaction and the possibly-delivered deletions use it.'),
    ('accountPeerId', 'let accountPeerId: PeerId', "Input. The account's own peer, which several operations and steps treat apart."),
    ('mediaBox', 'let mediaBox: MediaBox', 'Input. Deletions remove cached resources from it; secret chats store media in it.'),
    ('encryptionProvider', 'let encryptionProvider: EncryptionProvider', 'Input. Secret chats only: updating one and decrypting its added messages.'),
    ('transaction', 'let transaction: Transaction', 'Input. The one Postbox transaction every read and write of the replay goes through.'),
    ('finalState', 'let finalState: AccountFinalState', "Input. The replayed final state: operations, side tables read by cases and steps, and the result's state."),
    ('removePossiblyDeliveredMessagesUniqueIds', 'let removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId]', 'Input. Read by `finalize`: confirmed outgoing messages to delete if possibly delivered.'),
    ('policy', 'let policy: ReplayPolicy', 'Input. `.UpdateState` keeps the stored date when it says so (`keepsStoredDate`).'),
]
# Table B: the prepass values (name, generated declaration, `///` line), in P1's binding order.
TABLE_B = [
    ('peerActivityTimestamps', 'var peerActivityTimestamps: [PeerId: Int32]', "Prepass, then `.ReadOutbox`. Persisted by `finalize` as the peers' last activity."),
    ('holesFromPreviousStateMessageIds', 'let holesFromPreviousStateMessageIds: [MessageId]', 'Prepass. Persisted by `finalize`: where each previous-state hole starts.'),
    ('readInboxCloudMessageIds', 'let readInboxCloudMessageIds: [PeerId: Int32]', "Prepass. Consulted by `.AddMessages`: a thread's unread count moves only above a known read maximum."),
    ('addedConferenceInvitationMessagesIds', 'let addedConferenceInvitationMessagesIds: [MessageId]', 'Prepass. Event: the added incoming messages that invite to a conference call.'),
    ('wasScheduledMessageIds', 'let wasScheduledMessageIds: [MessageId]', 'Prepass. Event: sent scheduled messages that were not stored before the replay.'),
    ('addedIncomingMessageIds', 'var addedIncomingMessageIds: [MessageId]', 'Prepass, then `finalize` (decrypted secret messages). Event: incoming messages new to Postbox.'),
    ('mappedWalletMessageIds', 'let mappedWalletMessageIds: [MessageId]', 'Prepass. Persisted by `finalize`: the pending wallet transfers to reconcile.'),
]
# Table C: the accumulators (name, `///` line), in this order; the declaration is the function's line, verbatim.
TABLE_C = [
    ('peerIdsWithAddedSecretMessages', 'Persisted by `finalize`: the secret chats whose queued encrypted messages it decrypts.'),  # 1, base :345
    ('updatedTypingActivities', "Event: typing activity. `finalize` adds the secret chats' typing and clears their authors'."),  # 2, base :347
    ('updatedIncomingThreadReadStates', "Event: each thread's highest incoming read id."),  # 3, base :348
    ('updatedOutgoingThreadReadStates', "Event: each thread's highest outgoing read id."),  # 4, base :349
    ('updatedSecretChatTypingActivities', "Turned into typing activities by `finalize`, which reads each secret chat's peer."),  # 5, base :350
    ('updatedWebpages', 'Event: web pages updated, or resolved to empty (a nil value).'),  # 6, base :351
    ('updatedCalls', 'Event.'),  # 7, base :352
    ('addedCallSignalingData', 'Event.'),  # 8, base :353
    ('updatedGroupCallParticipants', 'Event.'),  # 9, base :354
    ('groupCallMessageUpdates', 'Event.'),  # 10, base :355
    ('storyUpdates', "Event. Also read by `finalize`: an added story may queue its peer's stories for sync."),  # 11, base :356
    ('stickerPackOperations', 'Persisted by `finalize`, in order, or as a sync of the namespaces it cannot apply.'),  # 12, base :357
    ('recentlyUsedStickers', 'Persisted by `finalize`: the recent stickers; each keeps its latest message.'),  # 13, base :358
    ('slowModeLastMessageTimeouts', 'Persisted by `finalize`: until when each slow-mode group allows the next message.'),  # 14, base :359
    ('recentlyUsedGifs', 'Persisted by `finalize`: the recent GIFs, unless `syncRecentGifs`.'),  # 15, base :360
    ('syncRecentGifs', 'Persisted by `finalize`: a saved-GIFs sync instead of adding to the recent GIFs.'),  # 16, base :361
    ('langPackDifferences', 'Applied by `finalize` in an account-manager transaction (fire-and-forget), unless a pack is polled.'),  # 17, base :362
    ('pollLangPacks', 'Read by `finalize`: any entry queues a localization sync instead of applying the differences.'),  # 18, base :363
    ('updatedThemes', 'Persisted by `finalize`, and the current theme in an account-manager transaction (fire-and-forget).'),  # 19, base :364
    ('updatedWallpapers', "Persisted by `finalize`: each peer's wallpaper in its cached data."),  # 20, base :365
    ('delayNotificatonsUntil', "Event: the account's own presence delays notifications until then."),  # 21, base :366
    ('syncChatListFilters', 'Consulted by later chat-folder operations, which stop applying; `finalize` then requests a sync.'),  # 22, base :368
    ('deletedMessageIds', 'Event, also recorded by `FinalStateReplayer.applyReplay` in `messagesRemovedContext`.'),  # 23, base :369
    ('updateConfig', 'Event.'),  # 24, base :370
    ('updatedStarsBalance', 'Event.'),  # 25, base :371
    ('updatedTonBalance', 'Event.'),  # 26, base :372
    ('walletTransferApiUpdates', 'Event, mapped to `WalletTransferUpdate`s by `buildResult`.'),  # 27, base :373
    ('walletTonConnectEventBatch', 'Event: what `walletTonConnectEvents(operation:)` finds in every operation.'),  # 28, base :374
    ('updatedWalletState', 'Event.'),  # 29, base :375
    ('updatedStarsRevenueStatus', 'Event.'),  # 30, base :376
    ('updatedStarsReactionsDefaultPrivacy', 'Persisted by `finalize`.'),  # 31, base :377
    ('reportMessageDelivery', 'Event.'),  # 32, base :378
    ('updatedStarGiftAuctionState', 'Event.'),  # 33, base :379
    ('updatedStarGiftAuctionMyState', 'Event.'),  # 34, base :380
    ('updatedEmojiGameInfo', 'Event.'),  # 35, base :381
    ('recentlyUsedGuestChatBots', 'Persisted by `finalize` as recently used inline bots.'),  # 36, base :382
    ('webBrowserSettingsUpdates', 'Persisted by `finalize`, applied in order to the web browser settings.'),  # 37, base :383
    ('liveTypingDraftUpdates', 'Consulted by later `.AddMessages` (a message cancels its draft); persisted by `finalize`.'),  # 38, base :450
    ('addedReactionEvents', "Event: new reactions to the account's messages in private chats."),  # 39, base :525
    ('invalidateGroupStats', 'Persisted by `finalize`: the peer groups whose message stats are synchronized again.'),  # 40, base :544
    ('topUpperHistoryBlockMessages', "Read by `finalize`: each previous-state hole ends below the batch's top message there."),  # 41, base :551
    ('messageThreadStatsDifferences', "Persisted by `finalize`: each thread's reply-count change (`addMessageThreadStatsDifference`)."),  # 42, base :557
    ('isPremiumUpdated', 'Event.'),  # 43, base :574
    ('addedSecretMessageIds', "Filled by `finalize`'s decryption; added to `addedIncomingMessageIds`."),  # 44, base :2288
    ('addedSecretMessageAuthorIds', "Filled by `finalize`'s decryption; each author's typing is cleared."),  # 45, base :2289
]
PROLOGUE_ACCUMULATORS = 43
# Rows 44-45 as they stand in the tail (design: "the declaration is the base line, verbatim").
TAIL_DECLARATIONS = [
    'var addedSecretMessageIds: [MessageId] = []',
    'var addedSecretMessageAuthorIds: [PeerId: PeerId] = [:]',
]
# The local types (first stripped line) and the local func (first stripped line's prefix), in the class's order.
LOCAL_TYPES = [
    ('LiveTypingDraftUpdate', 'enum LiveTypingDraftUpdate {'),
    ('PeerIdAndMessageNamespace', 'struct PeerIdAndMessageNamespace: Hashable {'),
    ('MessageThreadStatsRecord', 'final class MessageThreadStatsRecord {'),
]
LOCAL_FUNC = ('addMessageThreadStatsDifference', 'func addMessageThreadStatsDifference(threadKey:')
# Design ruling 4: (stripped old line, stripped new line), each applied exactly once in the moved text.
REWRITES = [
    ('addMessageThreadStatsDifference(threadKey: id, remove: remove, addedMessagePeer: nil, addedMessageId: nil, isOutgoing: false)',
     'self.addMessageThreadStatsDifference(threadKey: id, remove: remove, addedMessagePeer: nil, addedMessageId: nil, isOutgoing: false)'),
    ('let _ = (accountManager.transaction { transaction -> Void in',
     'let _ = (accountManager.transaction { [langPackDifferences = self.langPackDifferences, postbox = self.postbox] transaction -> Void in'),
    ('let _ = accountManager.transaction { transaction in',
     'let _ = accountManager.transaction { [updatedThemes = self.updatedThemes] transaction in'),
]
# Table D: every closure in the moved text (after the rewrites) that reads a member: (stripped opening line, members).
TABLE_D = [
    ('transaction.updateMessage(id, update: { previousMessage in', ['transaction']),
    ('let _ = updateChatListFiltersState(transaction: transaction, { state in', ['syncChatListFilters']),
    ('let _ = updateChatListFiltersState(transaction: transaction, { state in', ['syncChatListFilters']),
    ('let _ = (accountManager.transaction { [langPackDifferences = self.langPackDifferences, postbox = self.postbox] transaction -> Void in', ['langPackDifferences', 'postbox', 'transaction']),
    ('let _ = (postbox.transaction { transaction -> Void in', ['transaction']),
    ('let themes = entries.map { entry -> TelegramTheme in', ['updatedThemes']),
    ('let _ = accountManager.transaction { [updatedThemes = self.updatedThemes] transaction in', ['transaction', 'updatedThemes']),
    ('transaction.updateSharedData(SharedDataKeys.themeSettings, { current in', ['updatedThemes']),
    ('transaction.updatePreferencesEntry(key: PreferencesKeys.webBrowserSettings, { current in', ['webBrowserSettingsUpdates']),
    ('transaction.combineTypingDrafts(locations: Set(liveTypingDraftUpdates.keys), update: { key, current in', ['liveTypingDraftUpdates', 'transaction']),
    ('walletTransferUpdates: walletTransferApiUpdates.compactMap { update in', ['transaction']),
    ('return .sentTransaction(WalletSentTransfer(apiTransfer: data), data.transaction.map {', ['transaction']),
]
EXPECTED_LABELS = 86
CLASS_DOC = [
    '/// One replay of a final state, inside one Postbox transaction (`replayFinalState`). It holds the replay\'s inputs,',
    '/// what the prepass found (`ReplayPrepass`) and every accumulator the operations fill: `finalize` persists some of',
    '/// them and `buildResult` hands the rest on as events. Its stored properties were the locals of `replayFinalState`;',
    '/// each says who reads it.',
    '///',
    '/// A class, not a struct: an operation\'s closure that escapes (`_internal_deleteMessages`\' thread-stats callback, an',
    '/// optional and therefore escaping parameter) updates an accumulator, which a `mutating` struct method cannot allow.',
    '/// The two closures that outlive the transaction (`finalize`\'s account-manager transactions) capture copies of the',
    '/// values they read, never the context, so nothing keeps it, or its transaction, after `replayFinalState` returns.',
    '/// Used once, synchronously, inside the transaction.',
]
MARK_INPUTS = '    // MARK: - Inputs'
MARK_PREPASS = '    // MARK: - From the prepass'
MARK_ACCUMULATORS = '    // MARK: - Accumulators'
MARK_TYPES = '    // MARK: - Local types'
INIT_DOC = '    /// Takes the replay\'s inputs and the prepass\'s results; every accumulator starts empty.'
INIT_LINE = '    init(accountManager: AccountManager<TelegramAccountManagerTypes>, postbox: Postbox, accountPeerId: PeerId, mediaBox: MediaBox, encryptionProvider: EncryptionProvider, transaction: Transaction, finalState: AccountFinalState, removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId], policy: ReplayPolicy, prepass: ReplayPrepass) {'
APPLY_DOC = [
    '    /// Applies the final state\'s operations in the order `optimizedOperations` batches them. The switch is the',
    '    /// operation loop of `replayFinalState`, case for case.',
]
APPLY_LINE = '    func applyContentOperations() {'
FINALIZE_DOC = ['    /// The steps after every operation: the tail of `replayFinalState`, statement for statement.']
FINALIZE_LINE = '    func finalize() {'
RESULT_DOC = [
    '    /// The replay\'s result: the final state and the events that the operations and `finalize` collected. Built last,',
    '    /// inside the transaction: its wallet transfer events read it (`WalletTransaction(apiTransaction:transaction:)`).',
]
RESULT_LINE = '    func buildResult() -> AccountReplayedFinalState {'
GENERATED_METHODS = ['applyContentOperations', 'finalize', 'buildResult']
ENTRY = [
    '    let context = ReplayContext(accountManager: accountManager, postbox: postbox, accountPeerId: accountPeerId, mediaBox: mediaBox, encryptionProvider: encryptionProvider, transaction: transaction, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, policy: policy, prepass: prepass)',
    '    context.applyContentOperations()',
    '    context.finalize()',
    '    return context.buildResult()',
]
PURE_INITIALIZERS = ('[]', '[:]', 'false')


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
VAR_RE = re.compile(r'^var\s+(\w+)')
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


def blank_out(line):
    return '' if line.strip() == '' else line


def shifted(lines, by):
    return ['' if l.strip() == '' else ' ' * by + l for l in lines]


def contiguous_count(haystack, needle):
    return sum(1 for j in range(len(haystack) - len(needle) + 1) if haystack[j:j + len(needle)] == needle)


def find_function(lines, code, before, after):
    starts = [k for k, c in enumerate(code) if before[k] == 0 and c.strip() == FUNCTION_LINE]
    if len(starts) != 1:
        fail('expected one top-level `{}` in {} (found {})'.format(FUNCTION_LINE, TARGET, len(starts)))
    start = starts[0]
    open_line = None
    for k in range(start, len(code)):
        if after[k] == 1:
            open_line = k
            break
        if after[k] != 0:
            fail('unexpected brace depth in the signature of replayFinalState')
    if open_line is None or not code[open_line].rstrip().endswith('{'):
        fail('replayFinalState: no body found')
    return start, open_line, closing_line(open_line, after, code)


def parameters(lines, start, open_line):
    params = collections.OrderedDict()
    for k in range(start + 1, open_line):
        m = re.match(r'^\s*(\w+):\s*(.+?),?\s*$', lines[k])
        if not m:
            fail('cannot read the parameter on line {}: {!r}'.format(k + 1, lines[k]))
        params[m.group(1)] = m.group(2)
    if lines[open_line].strip() != ') -> AccountReplayedFinalState? {':
        fail('unexpected end of the signature: {!r}'.format(lines[open_line]))
    return params


def verify_statement(lines, code, before, after, body):
    first = next((k for k in body if lines[k].strip() != ''), None)
    if first is None or not lines[first].strip().startswith(VERIFY_PREFIX) or before[first] != 1 or after[first] != 2:
        fail('the first statement of replayFinalState is not an `{} ... {{` block'.format(VERIFY_PREFIX))
    last = closing_line(first, after, code)
    inner = [k for k in range(first + 1, last) if lines[k].strip() != '']
    if not inner or lines[inner[-1]].strip() != 'return nil' or before[inner[-1]] != 2:
        fail('the verify block does not end with `return nil` (design 1.1)')
    return first, last


def declared_type(declaration):
    m = re.match(r'^(let|var) (\w+): (.+)$', declaration)
    if not m:
        fail('cannot read the declaration {!r}'.format(declaration))
    return m.group(1), m.group(2), m.group(3)


def pure_accumulator(stripped):
    m = re.match(r'^var\s+(\w+)\s*(?::\s*([^=]+?))?\s*(?:=\s*(.+))?$', stripped)
    if not m:
        return False
    type_text, initial = m.group(2), m.group(3)
    if initial is None:
        return type_text is not None and type_text.strip().endswith('?')
    return initial in PURE_INITIALIZERS or re.match(r'^Set<[\w.]+>\(\)$', initial) is not None


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    path = os.path.join(root, TARGET)
    if not os.path.exists(path):
        fail('{} not found under {}'.format(TARGET, root))
    with open(path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('{} does not end with a newline'.format(TARGET))
    lines = text[:-1].split('\n')
    code = code_only(text)[:-1].split('\n')
    if any(c.strip() == CLASS_LINE for c in code):
        fail('`{}` already exists (C1 already applied?)'.format(CLASS_LINE))
    before, after = depths(code, TARGET)
    start, open_line, close = find_function(lines, code, before, after)
    if close != len(lines) - 1:
        fail('replayFinalState is not the last declaration of {}'.format(TARGET))

    # Inputs: the signature's parameters but auxiliaryMethods, with table A's types.
    params = parameters(lines, start, open_line)
    if [p for p in params if p != UNREAD_PARAMETER] != [a[0] for a in TABLE_A]:
        fail('the parameters {} are not table A\'s inputs plus {}'.format(list(params), UNREAD_PARAMETER))
    for name, declaration, _ in TABLE_A:
        keyword, dname, type_text = declared_type(declaration)
        if keyword != 'let' or dname != name or params[name] != type_text:
            fail('input {}: the signature says {!r}, table A {!r}'.format(name, params[name], declaration))

    # The prepass values: ReplayPrepass's fields, with table B's types.
    prepass_path = os.path.join(root, PREPASS_FILE)
    if not os.path.exists(prepass_path):
        fail('{} not found (run P1 first)'.format(PREPASS_FILE))
    with open(prepass_path, encoding='utf-8') as f:
        prepass_lines = f.read().split('\n')
    fields = collections.OrderedDict()
    for line in prepass_lines:
        m = re.match(r'^    let (\w+): (.+)$', line)
        if m:
            fields[m.group(1)] = m.group(2)
    if list(fields) != [b[0] for b in TABLE_B]:
        fail('ReplayPrepass\'s fields are {} (expected table B\'s {})'.format(list(fields), [b[0] for b in TABLE_B]))
    for name, declaration, _ in TABLE_B:
        _, dname, type_text = declared_type(declaration)
        if dname != name or fields[name] != type_text:
            fail('prepass value {}: ReplayPrepass says {!r}, table B {!r}'.format(name, fields[name], declaration))

    body = list(range(open_line + 1, close))
    verify_first, verify_last = verify_statement(lines, code, before, after, body)
    nonblank = [k for k in body if lines[k].strip() != '' and k > verify_last]
    if not nonblank or lines[nonblank[0]].strip() != PREPARE_CALL or before[nonblank[0]] != 1:
        fail('the verify statement is not followed by `{}` (run P1 first)'.format(PREPARE_CALL))
    prepare_line = nonblank[0]
    binding_lines = list(range(prepare_line + 1, prepare_line + 1 + len(TABLE_B)))
    for k, (name, declaration, _) in zip(binding_lines, TABLE_B):
        keyword = declaration.split()[0]
        if lines[k] != '    {} {} = prepass.{}'.format(keyword, name, name):
            fail('line {} is not P1\'s binding of {}: {!r}'.format(k + 1, name, lines[k]))

    loops = [k for k in body if before[k] == 1 and lines[k].strip() == LOOP_LINE]
    if len(loops) != 1:
        fail('expected one `{}` at depth 1 in replayFinalState (found {})'.format(LOOP_LINE, len(loops)))
    loop = loops[0]
    loop_close = closing_line(loop, after, code)

    # The declaration region.
    region = list(range(binding_lines[-1] + 1, loop))
    accumulators = []
    blocks = collections.OrderedDict()
    k = 0
    while k < len(region):
        line_index = region[k]
        stripped = lines[line_index].strip()
        if stripped == '':
            k += 1
            continue
        if before[line_index] != 1:
            fail('declaration region line {} is not at depth 1'.format(line_index + 1))
        m = VAR_RE.match(stripped)
        if m and after[line_index] == 1:
            if not pure_accumulator(stripped):
                fail('the accumulator at line {} has an initial value that is not pure: {!r}'.format(line_index + 1, stripped))
            accumulators.append((line_index, m.group(1), lines[line_index]))
            k += 1
            continue
        kind = None
        for name, first in LOCAL_TYPES:
            if stripped == first:
                kind = name
        if stripped.startswith(LOCAL_FUNC[1]):
            kind = LOCAL_FUNC[0]
        if kind is None or after[line_index] != 2:
            fail('unexpected declaration-region line {}: {!r}'.format(line_index + 1, stripped))
        if kind in blocks:
            fail('{} is declared twice'.format(kind))
        end = closing_line(line_index, after, code)
        blocks[kind] = (line_index, end)
        while k < len(region) and region[k] <= end:
            k += 1
    if [a[1] for a in accumulators] != [c[0] for c in TABLE_C[:PROLOGUE_ACCUMULATORS]]:
        fail('the declaration region\'s vars are {} (expected table C rows 1-{})'.format([a[1] for a in accumulators], PROLOGUE_ACCUMULATORS))
    expected_blocks = [t[0] for t in LOCAL_TYPES] + [LOCAL_FUNC[0]]
    if sorted(blocks) != sorted(expected_blocks):
        fail('the declaration region\'s blocks are {} (expected {})'.format(list(blocks), expected_blocks))

    # The loop and its switch.
    loop_body = [k for k in range(loop + 1, loop_close) if lines[k].strip() != '']
    if lines[loop_body[0]].strip() != 'walletTonConnectEventBatch.append(contentsOf: walletTonConnectEvents(operation: operation))' \
            or lines[loop_body[1]].strip() != 'switch operation {':
        fail('the content loop does not start with the wallet events line and `switch operation {`')
    switch_line = loop_body[1]
    if closing_line(switch_line, after, code) != loop_body[-1]:
        fail('the content loop holds something after its switch')
    labels = []
    for k in range(switch_line + 1, loop_body[-1]):
        if before[k] == 3 and re.match(r'^(case\b.*|default):$', code[k].strip()):
            labels.append(lines[k].strip())
    if len(labels) != EXPECTED_LABELS or 'default:' in labels:
        fail('the switch has {} labels (expected {}, no default)'.format(len(labels), EXPECTED_LABELS))

    # The tail: the steps, then the result.
    tail = list(range(loop_close + 1, close))
    results = [k for k in tail if before[k] == 1 and lines[k].strip() == RESULT_FIRST]
    if len(results) != 1:
        fail('expected one `{}` at depth 1 after the loop'.format(RESULT_FIRST))
    result_first = results[0]
    result_end = max(k for k in tail if lines[k].strip() != '')
    paren = 0
    result_code = code[result_first:result_end + 1]
    for i, line in enumerate(result_code):
        paren += line.count('(') - line.count(')')
        if paren == 0 and i != len(result_code) - 1:
            fail('the result statement ends before the function does (line {})'.format(result_first + i + 1))
    if paren != 0 or lines[result_end].strip() != ')':
        fail('the result statement does not end at the function\'s last line')
    steps = [k for k in range(loop_close + 1, result_first)]
    while steps and lines[steps[0]].strip() == '':
        steps.pop(0)
    while steps and lines[steps[-1]].strip() == '':
        steps.pop()
    if not steps or lines[steps[0]].strip() != FINALIZE_FIRST:
        fail('the steps after the loop do not start with `{}`'.format(FINALIZE_FIRST))
    tail_declarations = []
    for expected in TAIL_DECLARATIONS:
        hits = [k for k in steps if before[k] == 1 and lines[k].strip() == expected]
        if len(hits) != 1 or after[hits[0]] != 1:
            fail('expected `{}` once at depth 1 in the steps'.format(expected))
        tail_declarations.append(hits[0])
    if tail_declarations[1] != tail_declarations[0] + 1:
        fail('the two declarations of table C rows 44-45 are not adjacent')
    for (line_index, name) in zip(tail_declarations, [c[0] for c in TABLE_C[PROLOGUE_ACCUMULATORS:]]):
        if VAR_RE.match(lines[line_index].strip()).group(1) != name or not pure_accumulator(lines[line_index].strip()):
            fail('line {} is not the pure declaration of {}'.format(line_index + 1, name))
    accumulators += [(k, VAR_RE.match(lines[k].strip()).group(1), lines[k]) for k in tail_declarations]
    finalize_indices = [k for k in steps if k not in tail_declarations]

    # Members: unique, and none referenced in the function before its declaration.
    members = [a[0] for a in TABLE_A] + [b[0] for b in TABLE_B] + [c[0] for c in TABLE_C]
    if len(members) != 61 or len(set(members)) != 61:
        fail('the 61 stored properties are not unique')
    all_names = members + [t[0] for t in LOCAL_TYPES] + [LOCAL_FUNC[0]]
    if len(set(all_names)) != len(all_names):
        fail('member and type names are not unique')
    declaration_line = {}
    for k, (name, _, _) in zip(binding_lines, TABLE_B):
        declaration_line[name] = k
    for k, name, _ in accumulators:
        declaration_line[name] = k
    for name, (first, _) in blocks.items():
        declaration_line[name] = first
    for name, k in declaration_line.items():
        rx = identifier_re(name)
        early = [j + 1 for j in range(open_line + 1, k) if rx.search(code[j])]
        if early:
            fail('{} is referenced before its declaration (line {}) at line(s) {}'.format(name, k + 1, early))

    # The moved text, with the rewrites.
    content_lines = [blank_out(l) for l in lines[loop:loop_close + 1]]
    finalize_lines = [blank_out(lines[k]) for k in range(steps[0], steps[-1] + 1) if k not in tail_declarations]
    result_lines = [blank_out(l) for l in lines[result_first:result_end + 1]]
    regions = [content_lines, finalize_lines, result_lines]
    applied = []
    for old, new in REWRITES:
        hits = [(r, i) for r, region_lines in enumerate(regions) for i, l in enumerate(region_lines) if l.strip() == old]
        if len(hits) != 1:
            fail('the rewrite of `{}` matches {} lines (expected 1)'.format(old, len(hits)))
        r, i = hits[0]
        line = regions[r][i]
        regions[r][i] = line[:len(line) - len(line.lstrip())] + new
        applied.append((('content', 'finalize', 'result')[r], old))

    # Control transfers.
    content_code = code_lines_of(content_lines)
    finalize_code = code_lines_of(finalize_lines)
    result_code = code_lines_of(result_lines)
    if transfers(content_code, 'the content loop', 1):
        fail('the content loop has a `return` outside closures')
    if transfers(finalize_code, 'the steps', 0):
        fail('the steps have a `return` outside closures')
    result_returns = transfers(result_code, 'the result', 0)
    if result_returns != [(0, len(result_lines[0]) - len(result_lines[0].lstrip()))]:
        fail('the result has a `return` outside closures other than its own')

    # The generated method names occur nowhere in the moved text.
    moved_code = code_lines_of([lines[k] for k in region]) + content_code + finalize_code + result_code
    for name in GENERATED_METHODS:
        rx = identifier_re(name)
        if any(rx.search(line) for line in moved_code):
            fail('the generated method name {} already occurs in the moved text'.format(name))

    # Build the class.
    gen = []  # generated lines, kept for the multiset check

    def g(line):
        gen.append(line)
        return line

    class_lines = [g(l) for l in CLASS_DOC] + [g(CLASS_LINE), g(MARK_INPUTS)]
    for name, declaration, doc in TABLE_A:
        class_lines += [g('    /// ' + doc), g('    ' + declaration)]
    class_lines += ['', g(MARK_PREPASS)]
    for name, declaration, doc in TABLE_B:
        class_lines += [g('    /// ' + doc), g('    ' + declaration)]
    class_lines += ['', g(MARK_ACCUMULATORS)]
    by_name = {name: line for _, name, line in accumulators}
    for name, doc in TABLE_C:
        if not by_name[name].startswith('    ') or by_name[name].startswith('     '):
            fail('the declaration of {} is not at indentation 4'.format(name))
        class_lines += [g('    /// ' + doc), by_name[name]]
    class_lines += ['', g(MARK_TYPES)]
    type_blocks = []
    for index, (name, _) in enumerate(LOCAL_TYPES):
        first, end = blocks[name]
        block = [blank_out(l) for l in lines[first:end + 1]]
        type_blocks.append(block)
        if index > 0:
            class_lines.append('')
        class_lines += block
    init_line = '    init({}, prepass: ReplayPrepass) {{'.format(', '.join('{}: {}'.format(a[0], declared_type(a[1])[2]) for a in TABLE_A))
    if init_line != INIT_LINE:
        fail('the generated init line differs from the design\'s')
    class_lines += ['', g(INIT_DOC), g(INIT_LINE)]
    for name, _, _ in TABLE_A:
        class_lines.append(g('        self.{0} = {0}'.format(name)))
    for name, _, _ in TABLE_B:
        class_lines.append(g('        self.{0} = prepass.{0}'.format(name)))
    class_lines.append(g('    }'))
    first, end = blocks[LOCAL_FUNC[0]]
    func_block = [blank_out(l) for l in lines[first:end + 1]]
    class_lines += [''] + func_block
    content_shifted = shifted(regions[0], 4)
    finalize_shifted = shifted(regions[1], 4)
    result_shifted = shifted(regions[2], 4)
    class_lines += [''] + [g(l) for l in APPLY_DOC] + [g(APPLY_LINE)] + content_shifted + [g('    }')]
    class_lines += [''] + [g(l) for l in FINALIZE_DOC] + [g(FINALIZE_LINE)] + finalize_shifted + [g('    }')]
    class_lines += [''] + [g(l) for l in RESULT_DOC] + [g(RESULT_LINE)] + result_shifted + [g('    }')]
    class_lines.append(g('}'))

    entry_call = ENTRY[0]
    expected_call = '    let context = ReplayContext({}, prepass: prepass)'.format(', '.join('{0}: {0}'.format(a[0]) for a in TABLE_A))
    if entry_call != expected_call:
        fail('the generated ReplayContext call differs from the design\'s')
    function_lines = (lines[start:verify_last + 1] + [''] + [lines[prepare_line]] + [g(l) for l in ENTRY] + ['}'])
    new_lines = lines[:start] + function_lines + [''] + class_lines
    new_text = '\n'.join(new_lines) + '\n'

    # Checks on the output.
    new_code = code_only(new_text)[:-1].split('\n')
    nb, na = depths(new_code, TARGET + ' (new)')
    class_starts = [k for k, c in enumerate(new_code) if nb[k] == 0 and c.strip() == CLASS_LINE]
    if len(class_starts) != 1:
        fail('the new file does not declare `{}` once'.format(CLASS_LINE))
    for doc, header in ((APPLY_DOC, APPLY_LINE), (FINALIZE_DOC, FINALIZE_LINE), (RESULT_DOC, RESULT_LINE)):
        hits = [k for k, l in enumerate(new_lines) if l == header and nb[k] == 1]
        if len(hits) != 1 or new_lines[hits[0] - len(doc):hits[0]] != doc:
            fail('`{}` is not declared once with its doc comment'.format(header.strip()))
    apply_line = [k for k, l in enumerate(new_lines) if l == APPLY_LINE][0]
    apply_close = closing_line(apply_line, na, new_code)
    new_labels = [new_lines[k].strip() for k in range(apply_line, apply_close)
                  if nb[k] == 4 and re.match(r'^(case\b.*|default):$', new_code[k].strip())]
    if new_labels != labels:
        fail('the switch\'s labels changed')
    for block, what in ((content_shifted, 'the content loop'), (finalize_shifted, 'the steps'), (result_shifted, 'the result'),
                        (func_block, LOCAL_FUNC[0])) + tuple((b, LOCAL_TYPES[i][0]) for i, b in enumerate(type_blocks)):
        if contiguous_count(new_lines, block) != 1:
            fail('{} does not occur exactly once, contiguously, in the new file'.format(what))

    # The closure-read check (design 5.4) on the three methods' bodies.
    reads = []
    for block in (content_shifted, finalize_shifted, result_shifted):
        reads += closures_reading(code_lines_of(block), block, members + [LOCAL_FUNC[0]])
    expected_reads = collections.Counter((line, tuple(sorted(names))) for line, names in TABLE_D)
    if collections.Counter(reads) != expected_reads:
        missing = expected_reads - collections.Counter(reads)
        extra = collections.Counter(reads) - expected_reads
        fail('the closures reading members are not table D\'s: missing {}, extra {}'.format(dict(missing), dict(extra)))

    # The multiset of significant lines.
    old = collections.Counter(significant(lines[start:close + 1]))
    old.subtract(collections.Counter(significant([lines[k] for k in binding_lines])))
    for o, n in REWRITES:
        old[o] -= 1
        old[n] += 1
    old = +old
    new = collections.Counter(significant(function_lines + class_lines))
    new.subtract(collections.Counter(significant(gen)))
    if any(v < 0 for v in new.values()):
        fail('a generated line is missing from the output')
    new = +new
    if old != new:
        fail('the multiset of significant lines changed: missing {} extra {}'.format(list((old - new).items())[:5], list((new - old).items())[:5]))
    if new_lines[:start] != lines[:start]:
        fail('the text before replayFinalState changed')

    print('verified: 61 stored properties (9 inputs, 7 from the prepass, 45 accumulators), 3 types, 1 method, '
          '{} labels, {} rewrites, {} closures reading members'.format(len(new_labels), len(applied), len(reads)))
    print('  moved: the content loop ({} significant lines), the steps ({}), the result ({}); rewrites in: {}'.format(
        len(significant(content_lines)), len(significant(finalize_lines)), len(significant(result_lines)),
        ', '.join(r for r, _ in applied)))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(path, 'w', encoding='utf-8') as f:
        f.write(new_text)
    print('OK: wrote {}'.format(TARGET))


if __name__ == '__main__':
    main()
