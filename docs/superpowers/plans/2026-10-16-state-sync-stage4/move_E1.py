#!/usr/bin/env python3
"""Stage 4, task E1: AccountStateManager's event outputs move into AccountStateEventHub (state-sync spec 3.4).

Usage: python3 move_E1.py <repo root> [--dry-run]

Runs on the tree after Q1 (and on c8f03248d4 itself: it anchors on nothing Q1 changes). Moves, from
Sources/State/AccountStateManager.swift into the new Sources/State/AccountStateEventHub.swift:
  - the five file-scope subscriber-context classes (`UpdatedWebpageSubscriberContext`, ...);
  - inside `Impl`: every event pipe, the three Atomic + Promise pairs, the six subscriber contexts, the two
    fire-and-forget disposables of the fan-out (`reportMessageDeliveryDisposable`, `updateEmojiGameInfoDisposable`)
    and the three inputs only the fan-out reads (`peerInputActivityManager`, `updateConfigRequested`,
    `isPremiumUpdated`), with their init assignments and deinit disposals;
  - every accessor of those (25 computed properties) and every function that only touches them (13 forwarded, 6
    private `notify*` removed);
  - the body of the `processEvents` case, minus the queue's own steps: the notification transaction and the
    synchronous fan-out (`dispatch(_:completed:)`), and the fan-out after the notification messages
    (`dispatchAfterNotificationMessages(_:)`).
Impl keeps `let eventHub`, built in its init, and a forwarder in place of every accessor and forwarded function, with
the declaration line verbatim, so AccountStateManager (the outer class) is not edited at all; the nine pipes it reads
straight from Impl get a `fileprivate var <name>Pipe` forwarder each. Impl also keeps isUpdating, the qts
acknowledgement (`appliedQtsPromise`, `appliedQtsDisposable`), `messagesRemovedContext` and `replayer`.

Rewrites (every other moved line is verbatim, dedented):
  - `public ` is dropped from the moved declaration lines: the hub is internal (the Impl forwarders keep it);
  - the nine pipes the outer class reads lose `fileprivate` (internal on the hub); the other two `fileprivate` pipes
    and `updateConfigRequested` / `isPremiumUpdated` become `private`;
  - in the fan-out after the notification messages, `strongSelf.` becomes `self.` (it was the body of a closure with
    `if let strongSelf = self`, it is a method of the hub now).
Glue inside Impl: the three `significantStateUpdateCompletedPipe.putNext(Void())` become
`eventHub.notifySignificantStateUpdateCompleted()`.

Checks before anything is written: the hub file does not exist and Impl has no `eventHub`; every expected unit is
found exactly once, at its expected indentation, in the expected region; nothing unexpected lives in the pipe region;
the multiset of moved non-blank lines (stripped, after the listed rewrites) equals the hub's lines minus the generated
ones, and the old file's lines minus the moved and glue lines plus the generated forwarders equal the new file's;
every moved unit occurs exactly once, contiguously, in the hub, in source order within its group; no moved member
name is left in the new AccountStateManager.swift except through `eventHub` and the forwarders' own names; braces
balance in both files. Prints OK and writes both files, or prints FAIL and writes nothing. Python 3 stdlib only.
"""
import collections
import os
import re
import sys

SOURCE = 'submodules/TelegramCore/Sources/State/AccountStateManager.swift'
TARGET = 'submodules/TelegramCore/Sources/State/AccountStateEventHub.swift'

CONTEXT_CLASSES = [
    'UpdatedWebpageSubscriberContext',
    'UpdatedStarsBalanceSubscriberContext',
    'UpdatedStarsRevenueStatusSubscriberContext',
    'UpdatedStarGiftAuctionStateSubscriberContext',
    'UpdatedStarGiftAuctionMyStateSubscriberContext',
]

# The pipe region of Impl: from REGION_START to the line before `        init(`.
REGION_START = '        private let notificationMessagesPipe = '

# Computed properties of the region; each becomes a forwarder `return self.eventHub.<name>` in Impl.
ACCESSORS = [
    'notificationMessages', 'reactionNotifications', 'displayAlerts', 'dismissBotWebViews', 'joinChatWebViewDecisions',
    'externallyUpdatedPeerIds', 'termsOfServiceUpdate', 'appUpdateInfo', 'contactBirthdays',
    'appliedIncomingReadMessages', 'significantStateUpdateCompleted', 'authorizationListUpdates',
    'threadReadStateUpdates', 'groupCallParticipantUpdates', 'groupCallMessageUpdates', 'deletedMessages',
    'storyUpdates', 'walletStateUpdates', 'botPreviewUpdates', 'forceSendPendingStarsReaction',
    'forceSendPendingPaidMessage', 'commitSendPendingPaidMessage', 'sentScheduledMessageIds',
    'starRefBotConnectionEvents', 'installedStickerPacksArchivedEvents',
]
# The `fileprivate` pipes AccountStateManager (the outer class) reads straight from Impl: internal on the hub, and
# Impl keeps a `fileprivate var` forwarder of the same name and type, so the outer class is not edited.
FORWARDED_PIPES = [
    'storyUpdatesPipe', 'walletTransferUpdatesPipe', 'walletTonConnectUpdatesPipe', 'botPreviewUpdatesPipe',
    'forceSendPendingStarsReactionPipe', 'forceSendPendingPaidMessagePipe', 'commitSendPendingPaidMessagePipe',
    'starRefBotConnectionEventsPipe', 'installedStickerPacksArchivedEventsPipe',
]
# The other stored members of the region that move.
MOVED_STORAGE = [
    'notificationMessagesPipe', 'reactionNotificationsPipe', 'displayAlertsPipe', 'dismissBotWebViewsPipe',
    'joinChatWebViewDecisionsPipe', 'externallyUpdatedPeerIdsPipe', 'termsOfServiceUpdateValue',
    'termsOfServiceUpdatePromise', 'appUpdateInfoValue', 'appUpdateInfoPromise', 'contactBirthdaysValue',
    'contactBirthdaysPromise', 'appliedIncomingReadMessagesPipe', 'significantStateUpdateCompletedPipe',
    'authorizationListUpdatesPipe', 'threadReadStateUpdatesPipe', 'groupCallParticipantUpdatesPipe',
    'groupCallMessageUpdatesPipe', 'deletedMessagesPipe', 'walletStateUpdatesPipe', 'sentScheduledMessageIdsPipe',
    'updatedWebpageContexts', 'updatedStarsBalanceContext', 'updatedTonBalanceContext',
    'updatedStarsRevenueStatusContext', 'updatedStarGiftAuctionStateContext', 'updatedStarGiftAuctionMyStateContext',
    'reportMessageDeliveryDisposable', 'updateEmojiGameInfoDisposable',
]
# Moved members that go to the hub's field block (its inputs), not to its pipe block.
MOVED_INPUTS = ['updateConfigRequested', 'isPremiumUpdated']
# Members of the region that stay in Impl, verbatim.
KEPT = ['messagesRemovedContext', 'replayer', 'appliedQtsPromise', 'appliedQtsDisposable']

INPUT_LINE = '        private let peerInputActivityManager: PeerInputActivityManager?'
INIT_MOVED = [
    '            self.peerInputActivityManager = peerInputActivityManager',
    '            self.updateConfigRequested = updateConfigRequested',
    '            self.isPremiumUpdated = isPremiumUpdated',
]
INIT_ANCHOR = '            self.messagesRemovedContext = messagesRemovedContext'
DEINIT_MOVED = [
    '            self.reportMessageDeliveryDisposable.dispose()',
    '            self.updateEmojiGameInfoDisposable.dispose()',
]

PROCESS_EVENTS_CASE = '            case let .processEvents(operationId, events):'
DEFERRED_FIRST = 'if !events.updatedTypingActivities.isEmpty {'
DEFERRED_LAST = 'strongSelf.callSessionManager?.addConferenceInvitationMessages(ids: events.addedConferenceInvitationMessagesIds.map { ($0, nil) })'
DEFERRED_FOLLOWER = 'if let updatedQts = events.updatedQts {'
START_FIRST = '                let signal = self.postbox.transaction { transaction -> [([Message], PeerGroupId, Bool, MessageHistoryThreadData?)] in'
START_LAST_BODY = '                    self.isPremiumUpdated?()'

# Functions of Impl, in source order: the declaration line (stripped, prefix) and the forwarder body, or None for a
# private function that only the moved fan-out calls (removed from Impl).
FUNCS = [
    ('public func updatedWebpage(_ webpageId: MediaId) -> Signal<TelegramMediaWebpage?, NoError> {', 'return self.eventHub.updatedWebpage(webpageId)'),
    ('private func notifyUpdatedWebpages(_ updatedWebpages: [MediaId: TelegramMediaWebpage?]) {', None),
    ('func notifyAppliedIncomingReadMessages(_ ids: [MessageId]) {', 'self.eventHub.notifyAppliedIncomingReadMessages(ids)'),
    ('func modifyTermsOfServiceUpdate(_ f: @escaping (TermsOfServiceUpdate?) -> (TermsOfServiceUpdate?)) {', 'self.eventHub.modifyTermsOfServiceUpdate(f)'),
    ('func modifyAppUpdateInfo(_ f: @escaping (AppUpdateInfo?) -> (AppUpdateInfo?)) {', 'self.eventHub.modifyAppUpdateInfo(f)'),
    ('func modifyContactBirthdays(_ f: @escaping ([EnginePeer.Id: TelegramBirthday]) -> ([EnginePeer.Id: TelegramBirthday])) {', 'self.eventHub.modifyContactBirthdays(f)'),
    ('public func updatedStarsBalance() -> Signal<[PeerId: StarsAmount], NoError> {', 'return self.eventHub.updatedStarsBalance()'),
    ('private func notifyUpdatedStarsBalance(_ updatedStarsBalance: [PeerId: StarsAmount]) {', None),
    ('public func updatedTonBalance() -> Signal<[PeerId: StarsAmount], NoError> {', 'return self.eventHub.updatedTonBalance()'),
    ('private func notifyUpdatedTonBalance(_ updatedTonBalance: [PeerId: StarsAmount]) {', None),
    ('public func updatedStarsRevenueStatus() -> Signal<[PeerId: StarsRevenueStats.Balances], NoError> {', 'return self.eventHub.updatedStarsRevenueStatus()'),
    ('private func notifyUpdatedStarsRevenueStatus(_ updatedStarsRevenueStatus: [PeerId: StarsRevenueStats.Balances]) {', None),
    ('public func updatedStarGiftAuctionState() -> Signal<[Int64: GiftAuctionContext.State.AuctionState], NoError> {', 'return self.eventHub.updatedStarGiftAuctionState()'),
    ('private func notifyUpdatedStarGiftAuctionState(_ updatedStarGiftAuctionState: [Int64: GiftAuctionContext.State.AuctionState]) {', None),
    ('public func updatedStarGiftAuctionMyState() -> Signal<[Int64: GiftAuctionContext.State.MyState], NoError> {', 'return self.eventHub.updatedStarGiftAuctionMyState()'),
    ('private func notifyUpdatedStarGiftAuctionMyState(_ updatedStarGiftAuctionMyState: [Int64: GiftAuctionContext.State.MyState]) {', None),
    ('func notifyDeletedMessages(messageIds: [MessageId]) {', 'self.eventHub.notifyDeletedMessages(messageIds: messageIds)'),
    ('func notifyConfirmedDeletions(_ ids: [DeletedMessageId]) {', 'self.eventHub.notifyConfirmedDeletions(ids)'),
    ('func addStarRefBotConnectionEvent(event: StarRefBotConnectionEvent) {', 'self.eventHub.addStarRefBotConnectionEvent(event: event)'),
]

SIGNIFICANT_OLD = 'significantStateUpdateCompletedPipe.putNext(Void())'
SIGNIFICANT_NEW = 'eventHub.notifySignificantStateUpdateCompleted()'
SIGNIFICANT_COUNT = 3

# ---------------------------------------------------------------------------------------------------------------
# Generated text.

IMPL_EVENT_HUB_DECL = [
    '        /// The account\'s event outputs (state-sync spec 3.4, AccountStateEventHub.swift): the pipes, promises and',
    '        /// subscriber contexts every accessor below forwards to, unchanged, and the fan-out of a `processEvents`',
    '        /// operation. Built in `init` and held only here, so it lives exactly as long as this Impl.',
    '        let eventHub: AccountStateEventHub',
]
IMPL_EVENT_HUB_INIT = [
    '            self.eventHub = AccountStateEventHub(',
    '                queue: queue,',
    '                postbox: postbox,',
    '                network: network,',
    '                callSessionManager: callSessionManager,',
    '                peerInputActivityManager: peerInputActivityManager,',
    '                updateConfigRequested: updateConfigRequested,',
    '                isPremiumUpdated: isPremiumUpdated',
    '            )',
]
IMPL_DISPATCH_AFTER = '                            strongSelf.eventHub.dispatchAfterNotificationMessages(events)'
IMPL_DISPATCH = '                self.eventHub.dispatch(events, completed: completed)'

HUB_HEADER = [
    'import Foundation',
    'import Postbox',
    'import SwiftSignalKit',
    'internal import TelegramApi',
    '',
]
HUB_DOC = [
    '/// Where `AccountStateManager`\'s events leave it (state-sync spec 3.4): the pipes, promises and per-subscriber',
    '/// contexts it hands out, and what a `processEvents` operation does with one batch of `AccountFinalStateEvents`.',
    '/// `AccountStateManager.Impl` builds the hub in its `init`, is its only owner and forwards every accessor to it',
    '/// unchanged; the operation queue, isUpdating and the qts acknowledgement (`appliedQtsPromise`) stay in the Impl.',
    '/// The hub holds no reference to the Impl and nothing else holds the hub, so it lives exactly as long as the Impl:',
    '/// each `[weak self]` here (the notification read, the subscriber registrations) is nil exactly when the Impl\'s',
    '/// was before the move.',
    '///',
    '/// Everything runs on the manager\'s queue: the Impl calls in from there, and every pipe and subscriber fires',
    '/// there. The subscription signals (`updatedWebpage(_:)`, `updatedStarsBalance()`, ...) and the `modify...`',
    '/// methods hop to the queue themselves, which is inline when they are called there, as they are.',
    '///',
    '/// A `processEvents` operation runs in three phases, in this order:',
    '/// 1. `dispatch(_:completed:)` starts the Postbox transaction that reads the notification messages (it never runs',
    '///    inline: the result arrives on the queue later);',
    '/// 2. it then hands the events that need no storage read to their pipes, before returning: reactions (always,',
    '///    even when there are none), alerts, dismissed bot web views, join-chat decisions, externally updated peers,',
    '///    the authorization list, deleted messages, then the config and premium callbacks;',
    '/// 3. on the queue, once the transaction is done: `notificationMessages`, then the operation\'s completion, which',
    '///    takes the operation off the queue and calls `dispatchAfterNotificationMessages(_:)` (typing, web pages,',
    '///    balances, wallet, auctions, emoji game, calls, group calls, stories, thread read states, scheduled',
    '///    messages, delivery reports, conference invitations) before the Impl\'s own steps (the applied qts, the',
    '///    barrier\'s message ids, the next operation).',
    'final class AccountStateEventHub {',
    '    private let queue: Queue',
    '    private let postbox: Postbox',
    '    private let network: Network',
    '    private let callSessionManager: CallSessionManager?',
]
# The three moved inputs (`peerInputActivityManager`, `updateConfigRequested`, `isPremiumUpdated`) follow HUB_DOC.
HUB_INIT_HEAD = [
    '    init(queue: Queue, postbox: Postbox, network: Network, callSessionManager: CallSessionManager?, peerInputActivityManager: PeerInputActivityManager?, updateConfigRequested: (() -> Void)?, isPremiumUpdated: (() -> Void)?) {',
    '        self.queue = queue',
    '        self.postbox = postbox',
    '        self.network = network',
    '        self.callSessionManager = callSessionManager',
]
HUB_INIT_TAIL = ['    }']
HUB_DEINIT_HEAD = [
    '    /// Runs when the Impl releases the hub, right after the Impl\'s own `deinit`: the delivery reports and the',
    '    /// emoji game write still in flight are cancelled, as the Impl\'s `deinit` cancelled them before.',
    '    deinit {',
]
HUB_DEINIT_TAIL = ['    }']
HUB_SIGNIFICANT = [
    '    /// The end of a poll cycle (`finishPollCycle`, and the end of a cycle whose channel resets were pending).',
    '    func notifySignificantStateUpdateCompleted() {',
    '        self.significantStateUpdateCompletedPipe.putNext(Void())',
    '    }',
]
HUB_DISPATCH_HEAD = [
    '    /// Phases 1 and 2 of a `processEvents` operation (see the type\'s doc): starts the notification read, whose',
    '    /// result reaches `notificationMessages` on the queue and is followed there by `completed`, then hands the',
    '    /// events that need no storage read to their pipes.',
    '    func dispatch(_ events: AccountFinalStateEvents, completed: @escaping () -> Void) {',
]
HUB_DISPATCH_AFTER_HEAD = [
    '    /// Phase 3\'s fan-out (see the type\'s doc), called by the operation\'s completion once `notificationMessages`',
    '    /// has fired and the operation was taken off the queue.',
    '    func dispatchAfterNotificationMessages(_ events: AccountFinalStateEvents) {',
]
HUB_FUNC_TAIL = ['    }']
HUB_END = ['}']


def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


def is_blank(line):
    return line.strip() == ''


def indent_of(line):
    return len(line) - len(line.lstrip(' '))


def code_part(line):
    line = re.sub(r'"(?:[^"\\]|\\.)*"', '""', line)
    index = line.find('//')
    return line if index < 0 else line[:index]


def significant(lines):
    return collections.Counter(line.strip() for line in lines if not is_blank(line))


def dedent(lines, n):
    out = []
    for line in lines:
        if is_blank(line):
            out.append('')
        else:
            if indent_of(line) < n:
                fail('cannot dedent {!r} by {}'.format(line[:80], n))
            out.append(line[n:])
    return out


def find_once(lines, predicate, lo, hi, what):
    hits = [k for k in range(lo, hi) if predicate(lines[k])]
    if len(hits) != 1:
        fail('{}: found {} times in lines {}-{}'.format(what, len(hits), lo + 1, hi))
    return hits[0]


def closing(lines, k, indent):
    """The first line after k that is exactly `indent` spaces and a closing brace."""
    target = ' ' * indent + '}'
    for j in range(k + 1, len(lines)):
        if lines[j] == target:
            return j
        if not is_blank(lines[j]) and indent_of(lines[j]) < indent:
            fail('no closing brace at indent {} for line {}'.format(indent, k + 1))
    fail('no closing brace for line {}'.format(k + 1))


def brace_balance(lines):
    depth = 0
    for line in lines:
        code = code_part(line)
        depth += code.count('{') - code.count('}')
    return depth


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    source_path = os.path.join(root, SOURCE)
    target_path = os.path.join(root, TARGET)
    if not os.path.exists(source_path):
        fail('{} does not exist'.format(SOURCE))
    if os.path.exists(target_path):
        fail('{} already exists (E1 applied already?)'.format(TARGET))
    with open(source_path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('the source does not end with a newline')
    if 'AccountStateEventHub' in text:
        fail('the source already names AccountStateEventHub (E1 applied already?)')
    src = text[:-1].split('\n')

    edits = []        # (start, end_exclusive, replacement lines) on src
    moved = {}        # group -> list of (source index list) in source order
    generated_impl = []
    glue_old = []
    glue_new = []

    # -- 1. the file-scope subscriber-context classes ------------------------------------------------------------
    context_units = []
    last = -1
    for name in CONTEXT_CLASSES:
        head = find_once(src, lambda l, n=name: l == 'private final class {} {{'.format(n), 0, len(src), 'class ' + name)
        if head <= last:
            fail('context class {} out of order'.format(name))
        end = head + 1
        while src[end] != '}':
            if not src[end].startswith('    '):
                fail('unexpected line in {}: {!r}'.format(name, src[end]))
            end += 1
        unit = list(range(head, end + 1))
        context_units.append(unit)
        drop = end + 2 if end + 1 < len(src) and is_blank(src[end + 1]) else end + 1
        edits.append((head, drop, []))
        last = end

    # -- 2. the Impl span -----------------------------------------------------------------------------------------
    impl_head = find_once(src, lambda l: l == '    private final class Impl {', 0, len(src), 'Impl')
    impl_end = closing(src, impl_head, 4)
    for k in range(impl_head + 1, impl_end):
        if not is_blank(src[k]) and indent_of(src[k]) < 8:
            fail('Impl line {} is indented less than 8: {!r}'.format(k + 1, src[k][:80]))

    input_line = find_once(src, lambda l: l == INPUT_LINE, impl_head, impl_end, 'peerInputActivityManager declaration')
    edits.append((input_line, input_line + 1, []))

    # -- 3. the pipe region ---------------------------------------------------------------------------------------
    region_start = find_once(src, lambda l: l.startswith(REGION_START), impl_head, impl_end, 'region start')
    region_end = None
    for k in range(region_start, impl_end):
        if src[k] == '        init(':
            region_end = k
            break
    if region_end is None:
        fail('no Impl init after the region')
    units = []
    pending_doc = []
    k = region_start
    while k < region_end:
        line = src[k]
        if is_blank(line):
            k += 1
            continue
        if indent_of(line) != 8:
            fail('region line {} is not at indent 8: {!r}'.format(k + 1, line[:80]))
        if line.strip().startswith('///'):
            pending_doc.append(k)
            k += 1
            continue
        m = re.match(r'^        (?:(?:public|private|fileprivate)\s+)?(let|var)\s+(\w+)', line)
        if not m:
            fail('unexpected region line {}: {!r}'.format(k + 1, line[:80]))
        name = m.group(2)
        if line.rstrip().endswith('{'):
            close = closing(src, k, 8)
        else:
            close = k
        units.append((name, pending_doc + list(range(k, close + 1)), k))
        pending_doc = []
        k = close + 1
    if pending_doc:
        fail('a doc comment at the end of the region')
    names = [u[0] for u in units]
    expected = set(ACCESSORS) | set(FORWARDED_PIPES) | set(MOVED_STORAGE) | set(MOVED_INPUTS) | set(KEPT)
    for name in names:
        if name not in expected:
            fail('unexpected member {} in the pipe region'.format(name))
    for name in expected:
        if names.count(name) != 1:
            fail('member {} found {} times in the pipe region'.format(name, names.count(name)))

    # Which fileprivate pipes the outer class reads straight from Impl: must be exactly FORWARDED_PIPES.
    outer = src[impl_end + 1:]
    for name in names:
        uses = sum(1 for line in outer if re.search(r'\bimpl\.' + re.escape(name) + r'\b', code_part(line)))
        if (name in FORWARDED_PIPES) != (uses > 0) and name not in ACCESSORS:
            fail('{}: the outer class reads it {} time(s), expected {}'.format(name, uses, 'some' if name in FORWARDED_PIPES else 'none'))

    new_region = list(IMPL_EVENT_HUB_DECL)
    generated_impl += IMPL_EVENT_HUB_DECL
    hub_region_units = []   # moved units of the region, in order (MOVED_INPUTS go to the field block)
    hub_inputs = {}
    last_emitted = None     # source index of the last line of the last unit Impl keeps or forwards

    def separator(first):
        """The blank line Impl gets before a unit starting at source line `first`: the last blank line of the source
        between the previous unit Impl keeps or forwards and this one (one is always put after `eventHub`), or none."""
        if last_emitted is None:
            return ['        ']
        blanks = [j for j in range(last_emitted + 1, first) if is_blank(src[j])]
        return [src[blanks[-1]]] if blanks else []

    for name, idx, decl in units:
        lines = [src[i] for i in idx]
        if name in ACCESSORS:
            if len(lines) != 3 or not re.match(r'^            return self\.\w+\.(signal|get)\(\)$', lines[1]):
                fail('accessor {} is not a one-line pipe/promise read: {!r}'.format(name, lines))
            forwarder = [src[decl], '            return self.eventHub.' + name, '        }']
            new_region += separator(idx[0]) + forwarder
            last_emitted = idx[-1]
            generated_impl += forwarder
            hub_region_units.append((name, idx))
        elif name in FORWARDED_PIPES:
            m = re.match(r'^        fileprivate let (\w+) = (ValuePipe<.*>)\(\)$', src[decl])
            if not m or len(lines) != 1:
                fail('forwarded pipe {} has an unexpected declaration: {!r}'.format(name, src[decl]))
            forwarder = ['        fileprivate var {}: {} {{'.format(name, m.group(2)), '            return self.eventHub.' + name, '        }']
            new_region += separator(idx[0]) + forwarder
            last_emitted = idx[-1]
            generated_impl += forwarder
            hub_region_units.append((name, idx))
        elif name in KEPT:
            new_region += separator(idx[0]) + lines
            last_emitted = idx[-1]
        elif name in MOVED_INPUTS:
            hub_inputs[name] = idx
        else:
            hub_region_units.append((name, idx))
    new_region.append('        ')
    edits.append((region_start, region_end, new_region))

    # -- 4. Impl init and deinit ---------------------------------------------------------------------------------
    init_body_open = find_once(src, lambda l: l == '        ) {', region_end, impl_end, 'Impl init body')
    init_end = closing(src, init_body_open, 8)
    init_moved = []
    for line in INIT_MOVED:
        k = find_once(src, lambda l, t=line: l == t, init_body_open, init_end, 'init line ' + line.strip())
        init_moved.append(k)
        edits.append((k, k + 1, []))
    anchor = find_once(src, lambda l: l == INIT_ANCHOR, init_body_open, init_end, 'init anchor')
    edits.append((anchor, anchor + 1, [src[anchor]] + IMPL_EVENT_HUB_INIT))
    generated_impl += IMPL_EVENT_HUB_INIT
    deinit_head = find_once(src, lambda l: l == '        deinit {', init_end, impl_end, 'Impl deinit')
    deinit_end = closing(src, deinit_head, 8)
    deinit_moved = []
    for line in DEINIT_MOVED:
        k = find_once(src, lambda l, t=line: l == t, deinit_head, deinit_end, 'deinit line ' + line.strip())
        deinit_moved.append(k)
        edits.append((k, k + 1, []))

    # -- 5. the processEvents case --------------------------------------------------------------------------------
    case_line = find_once(src, lambda l: l == PROCESS_EVENTS_CASE, impl_head, impl_end, 'processEvents case')
    next_case = None
    for k in range(case_line + 1, impl_end):
        if src[k].startswith('            case ') or src[k] == '            }':
            next_case = k
            break
    if next_case is None or not src[next_case].startswith('            case '):
        fail('no case after processEvents')
    deferred_first = find_once(src, lambda l: l.strip() == DEFERRED_FIRST, case_line, next_case, 'deferred fan-out start')
    deferred_last_body = find_once(src, lambda l: l.strip() == DEFERRED_LAST, case_line, next_case, 'deferred fan-out end')
    deferred_indent = indent_of(src[deferred_first])
    deferred_end = deferred_last_body + 1
    if src[deferred_end] != ' ' * deferred_indent + '}':
        fail('the conference invitations block does not close at line {}'.format(deferred_end + 1))
    if src[deferred_end + 1].strip() != DEFERRED_FOLLOWER:
        fail('the deferred fan-out is not followed by the applied qts: {!r}'.format(src[deferred_end + 1]))
    for k in range(deferred_first, deferred_end + 1):
        if not is_blank(src[k]) and indent_of(src[k]) < deferred_indent:
            fail('deferred line {} leaves the block'.format(k + 1))
    deferred = list(range(deferred_first, deferred_end + 1))
    start_first = find_once(src, lambda l: l == START_FIRST, case_line, next_case, 'notification transaction')
    if not deferred_end < start_first:
        fail('the notification transaction precedes the deferred fan-out')
    start_end = next_case - 1
    if src[start_end] != '                }' or src[start_end - 1] != START_LAST_BODY:
        fail('the processEvents case does not end with the premium callback: {!r}'.format(src[start_end - 1]))
    if not is_blank(src[start_first - 1]) or src[start_first - 2] != '                }':
        fail('the notification transaction does not follow the completion closure')
    for k in range(start_first, start_end + 1):
        if not is_blank(src[k]) and indent_of(src[k]) < 16:
            fail('processEvents line {} leaves the case'.format(k + 1))
    start_part = list(range(start_first, start_end + 1))
    if sum(1 for k in start_part if src[k].strip() == 'completed()') != 1:
        fail('the notification transaction does not call completed() exactly once')
    if any('strongSelf.' in src[k] and 'strongSelf.notificationMessagesPipe' not in src[k] for k in start_part):
        fail('unexpected strongSelf in the synchronous fan-out')
    if indent_of(IMPL_DISPATCH_AFTER) != deferred_indent:
        fail('the deferred fan-out is at indent {}, not {}'.format(deferred_indent, indent_of(IMPL_DISPATCH_AFTER)))
    edits.append((deferred_first, deferred_end + 1, [IMPL_DISPATCH_AFTER]))
    edits.append((start_first, start_end + 1, [IMPL_DISPATCH]))
    generated_impl += [IMPL_DISPATCH_AFTER, IMPL_DISPATCH]

    # -- 6. the functions -----------------------------------------------------------------------------------------
    func_units = []
    last = -1
    for decl, body in FUNCS:
        k = find_once(src, lambda l, d=decl: l == '        ' + d, impl_head, impl_end, 'function ' + decl[:60])
        if k <= last:
            fail('function out of order: ' + decl[:60])
        end = closing(src, k, 8)
        first = k
        while src[first - 1].startswith('        ///'):
            first -= 1
        unit = list(range(first, end + 1))
        func_units.append((decl, unit))
        if body is None:
            drop_from = first - 1 if is_blank(src[first - 1]) else first
            edits.append((drop_from, end + 1, []))
        else:
            forwarder = [src[k], '            ' + body, '        }']
            edits.append((first, end + 1, forwarder))
            generated_impl += forwarder
        last = end

    # -- 7. apply the edits to Impl ------------------------------------------------------------------------------
    edits.sort(key=lambda e: e[0])
    for a, b in zip(edits, edits[1:]):
        if a[1] > b[0]:
            fail('overlapping edits at lines {} and {}'.format(a[0] + 1, b[0] + 1))
    new_src = []
    pos = 0
    for start, end, repl in edits:
        new_src += src[pos:start]
        new_src += repl
        pos = end
    new_src += src[pos:]

    # Glue: the three significantStateUpdateCompleted calls.
    hits = [k for k, line in enumerate(new_src) if line.strip() in ('self.' + SIGNIFICANT_OLD, 'strongSelf.' + SIGNIFICANT_OLD)]
    if len(hits) != SIGNIFICANT_COUNT:
        fail('{} significantStateUpdateCompleted calls, expected {}'.format(len(hits), SIGNIFICANT_COUNT))
    for k in hits:
        glue_old.append(new_src[k])
        new_src[k] = new_src[k].replace(SIGNIFICANT_OLD, SIGNIFICANT_NEW)
        glue_new.append(new_src[k])

    # -- 8. the hub ----------------------------------------------------------------------------------------------
    def hub_decl(line, name):
        """The rewrite of a moved declaration line of member `name` (see the module doc)."""
        if line.strip().startswith('public '):
            line = line.replace('public ', '', 1)
        if name in FORWARDED_PIPES:
            line = line.replace('fileprivate let ', 'let ', 1)
        elif name in ('walletStateUpdatesPipe', 'sentScheduledMessageIdsPipe'):
            line = line.replace('fileprivate let ', 'private let ', 1)
        elif name in MOVED_INPUTS:
            line = line.replace('let ', 'private let ', 1)
        return line

    rewritten = []            # (old stripped, new stripped)
    moved_source_lines = []   # every moved non-blank source line, after its rewrite
    moved_original = []       # every moved source line, as it was
    moved_blocks = []         # the hub text of each moved unit, to check contiguity and order

    def emit(idx, n, rewrite):
        """The hub text of the source lines `idx`: `rewrite(i, line)` applied, dedented by `n`."""
        block = []
        for i in idx:
            old = src[i]
            new = rewrite(i, old)
            if new.strip() != old.strip():
                rewritten.append((old.strip(), new.strip()))
            block.append(new)
            moved_original.append(old)
            if not is_blank(old):
                moved_source_lines.append(new)
        block = dedent(block, n)
        moved_blocks.append(block)
        return block

    def verbatim(i, line):
        return line

    def declaration_index(idx):
        return [i for i in idx if not src[i].strip().startswith('///')][0]

    hub = list(HUB_HEADER)
    for unit in context_units:
        hub += emit(unit, 0, verbatim) + ['']
    hub += HUB_DOC
    hub += emit([input_line], 4, verbatim)
    for name in MOVED_INPUTS:
        hub += emit(hub_inputs[name], 4, lambda i, l, n=name: hub_decl(l, n))
    first_region_block = len(moved_blocks)
    previous_end = None
    for name, idx in hub_region_units:
        if previous_end is None or any(is_blank(src[i]) for i in range(previous_end + 1, idx[0])):
            hub.append('')
        d = declaration_index(idx)
        hub += emit(idx, 4, lambda i, l, n=name, d=d: hub_decl(l, n) if i == d else l)
        previous_end = idx[-1]
    hub += [''] + HUB_INIT_HEAD
    hub += emit(init_moved, 4, verbatim)
    hub += HUB_INIT_TAIL + [''] + HUB_DEINIT_HEAD
    hub += emit(deinit_moved, 4, verbatim)
    hub += HUB_DEINIT_TAIL + [''] + HUB_SIGNIFICANT + [''] + HUB_DISPATCH_HEAD
    hub += emit(start_part, 8, verbatim)
    hub += HUB_FUNC_TAIL + [''] + HUB_DISPATCH_AFTER_HEAD
    after_start = len(hub)
    hub += emit(deferred, deferred_indent - 8, lambda i, l: l.replace('strongSelf.', 'self.'))
    after_end = len(hub)
    hub += HUB_FUNC_TAIL
    first_func_block = len(moved_blocks)
    for decl, unit in func_units:
        hub.append('')
        d = declaration_index(unit)
        hub += emit(unit, 4, lambda i, l, d=d: l.replace('public ', '', 1) if i == d and l.strip().startswith('public ') else l)
    hub += HUB_END
    generated_hub = (HUB_HEADER + HUB_DOC + HUB_INIT_HEAD + HUB_INIT_TAIL + HUB_DEINIT_HEAD + HUB_DEINIT_TAIL +
                     HUB_SIGNIFICANT + HUB_DISPATCH_HEAD + HUB_FUNC_TAIL + HUB_DISPATCH_AFTER_HEAD + HUB_FUNC_TAIL +
                     HUB_END)

    # -- 9. checks ------------------------------------------------------------------------------------------------
    # The hub is exactly its generated lines plus the moved lines after their rewrites.
    if significant(hub) != significant(generated_hub) + significant(moved_source_lines):
        expected_hub = significant(generated_hub) + significant(moved_source_lines)
        fail('hub multiset differs: missing {} extra {}'.format(dict(expected_hub - significant(hub)), dict(significant(hub) - expected_hub)))
    # The old file minus the moved and glue-old lines, plus the generated Impl lines (the forwarders repeat the moved
    # declaration lines verbatim) and the glue-new lines, is the new file.
    if significant(src) + significant(generated_impl) + significant(glue_new) != significant(new_src) + significant(moved_original) + significant(glue_old):
        lhs = significant(src) + significant(generated_impl) + significant(glue_new)
        rhs = significant(new_src) + significant(moved_original) + significant(glue_old)
        fail('source multiset differs: missing {} extra {}'.format(dict(lhs - rhs), dict(rhs - lhs)))
    # Every source line moved exactly once.
    moved_indices = [i for unit in context_units for i in unit] + [input_line] + [i for n in MOVED_INPUTS for i in hub_inputs[n]] + \
        [i for _, idx in hub_region_units for i in idx] + init_moved + deinit_moved + start_part + deferred + \
        [i for _, unit in func_units for i in unit]
    if len(moved_indices) != len(set(moved_indices)):
        fail('a source line was moved twice')
    joined_hub = '\n'.join(hub)
    positions = []
    for block in moved_blocks:
        text_block = '\n'.join(block).strip('\n')
        if joined_hub.count(text_block) != 1:
            fail('a moved block occurs {} times in the hub: {!r}'.format(joined_hub.count(text_block), text_block[:120]))
        positions.append(joined_hub.find(text_block))
    region_positions = positions[first_region_block:first_region_block + len(hub_region_units)]
    if region_positions != sorted(region_positions):
        fail('the pipe region units are out of order in the hub')
    func_positions = positions[first_func_block:]
    if func_positions != sorted(func_positions):
        fail('the functions are out of order in the hub')
    # Rewrites: only the listed kinds.
    for old, new in rewritten:
        ok = (old.startswith('public ') and new == old[len('public '):]) or \
             (old.startswith('fileprivate let ') and new in (old.replace('fileprivate let ', 'let ', 1), old.replace('fileprivate let ', 'private let ', 1))) or \
             (old.startswith('let ') and new == 'private ' + old) or \
             ('strongSelf.' in old and new == old.replace('strongSelf.', 'self.'))
        if not ok:
            fail('unlisted rewrite: {!r} -> {!r}'.format(old, new))
    if any('strongSelf' in line for line in hub[after_start:after_end]):
        fail('strongSelf left in dispatchAfterNotificationMessages')
    # Nothing moved is left behind in AccountStateManager.swift, except through the forwarders and eventHub.
    removed_functions = [re.match(r'.*func (\w+)', decl).group(1) for decl, body in FUNCS if body is None]
    gone = list(MOVED_STORAGE) + removed_functions + CONTEXT_CLASSES
    for k, line in enumerate(new_src):
        code = code_part(line)
        for name in gone:
            if re.search(r'(?<![A-Za-z0-9_])' + re.escape(name) + r'(?![A-Za-z0-9_])', code):
                fail('{} is still named at line {}: {!r}'.format(name, k + 1, line.strip()[:100]))
        for name in FORWARDED_PIPES:
            for m in re.finditer(r'(?<![A-Za-z0-9_])' + re.escape(name) + r'(?![A-Za-z0-9_])', code):
                before_name = code[:m.start()]
                if not any(before_name.endswith(prefix) for prefix in ('fileprivate var ', 'eventHub.', 'impl.')):
                    fail('{} is read at line {} other than through the forwarder: {!r}'.format(name, k + 1, line.strip()[:100]))
    new_impl_head = new_src.index('    private final class Impl {')
    new_impl_end = closing(new_src, new_impl_head, 4)
    for k in range(new_impl_head, new_impl_end):
        if re.search(r'\bself\??\.(updateConfigRequested|isPremiumUpdated|peerInputActivityManager)\b', code_part(new_src[k])):
            fail('Impl still reads a moved input at line {}: {!r}'.format(k + 1, new_src[k].strip()))
    if brace_balance(new_src) != 0 or brace_balance(hub) != 0:
        fail('braces do not balance (source {}, hub {})'.format(brace_balance(new_src), brace_balance(hub)))

    print('verified: {} context classes, {} region units ({} accessors, {} forwarded pipes), {} functions ({} forwarded), '
          '{} deferred and {} synchronous fan-out lines moved; {} moved non-blank lines, {} rewritten, {} glue lines'.format(
              len(context_units), len(hub_region_units), len(ACCESSORS), len(FORWARDED_PIPES), len(func_units),
              sum(1 for _, b in FUNCS if b is not None), len(deferred), len(start_part), len(moved_source_lines),
              len(rewritten), len(glue_new)))
    kinds = collections.Counter()
    for old, new in rewritten:
        if old.startswith('public '):
            kinds['public dropped'] += 1
        elif old.startswith('fileprivate let ') and new.startswith('let '):
            kinds['fileprivate -> internal'] += 1
        elif old.startswith('fileprivate let '):
            kinds['fileprivate -> private'] += 1
        elif old.startswith('let '):
            kinds['let -> private let'] += 1
        else:
            kinds['strongSelf. -> self.'] += 1
    print('rewrites: ' + ', '.join('{} {}'.format(v, k) for k, v in sorted(kinds.items())))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(source_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(new_src) + '\n')
    with open(target_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(hub) + '\n')
    print('OK')


if __name__ == '__main__':
    main()
