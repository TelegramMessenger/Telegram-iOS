#!/usr/bin/env python3
"""Stage 4, task E2: the asynchronous channel resets move into ChannelResetCoordinator (state-sync spec 3.5).

Usage: python3 move_E2.py <repo root> [--dry-run]

Runs after E1 (the end of a cycle already reads `eventHub.notifySignificantStateUpdateCompleted()`). Moves, from
Sources/State/AccountStateManager.swift into the new Sources/State/ChannelResetCoordinator.swift:
  - `ChannelOperationData` and `ChannelOperationsContext` (nested in the coordinator, still private), with the two
    flags renamed: `canComplete` -> `differenceChainEnded`, `isInternallyComplete` -> `allChannelsDone`;
  - `currentChannelOperationsContext`;
  - the body of `addAsyncResetChannels(peers:)` after its guard (the guard, which reads the operation queue, stays in
    Impl, which forwards to the coordinator's `addAsyncResetChannels(peers:)`);
  - `checkChannelOperationsCompletion()`, whose two ends of the cycle (the queue, isUpdating and
    significantStateUpdateCompleted, which are the Impl's) become calls of the coordinator's `cycleEnded` closure;
  - the pending-context branch of `finishPollCycle(events:)`, as the coordinator's `endDifferenceChain(events:)`.
Impl gets `private lazy var channelResetCoordinator` (built on first use, from Impl's constants and `self.replayer`,
its `cycleEnded` capturing the Impl weakly) and `channelResetsEnded(events:startsFirstOperation:)`, the two ends of
the cycle `checkChannelOperationsCompletion` had inline, in their order.

Rewrites (every other moved line is verbatim, dedented by 4): the two flags, at their declarations and their three
uses; the two cycle ends, replaced by `cycleEnded` calls (listed in REPLACED_ASYNC_END / REPLACED_SYNC_END).

Checks before anything is written: the coordinator file does not exist and the source does not name it; E1 is
applied; every unit is found exactly once where expected; the replaced cycle ends are exactly the expected lines; the
multiset of moved non-blank lines (stripped, after the listed rewrites) plus the generated lines equals the
coordinator's, and the old file's lines minus the moved and replaced ones plus the generated ones equal the new
file's; each moved block occurs once, contiguously, in source order; no moved name is left in AccountStateManager.swift;
the moved code names nothing that only Impl has (operations, events insertion, isUpdating, the event hub, the queue
start); braces balance. Prints OK and writes both files, or prints FAIL and writes nothing. Python 3 stdlib only.
"""
import collections
import os
import re
import sys

SOURCE = 'submodules/TelegramCore/Sources/State/AccountStateManager.swift'
TARGET = 'submodules/TelegramCore/Sources/State/ChannelResetCoordinator.swift'

DATA_CLASS = '        private final class ChannelOperationData {'
CONTEXT_CLASS = '        private final class ChannelOperationsContext {'
CONTEXT_PROPERTY = '        private var currentChannelOperationsContext: ChannelOperationsContext?'
ADD_DECL = '        private func addAsyncResetChannels(peers: [(peer: Peer, pts: Int32?)]) {'
ADD_MOVED_FIRST = '            let channelOperationsContext: ChannelOperationsContext'
CHECK_DECL = '        private func checkChannelOperationsCompletion() {'
FINISH_DECL = '        private func finishPollCycle(events: AccountFinalStateEvents) {'
FINISH_BRANCH = [
    '            if let currentChannelOperationsContext = self.currentChannelOperationsContext {',
    '                currentChannelOperationsContext.canComplete = true',
    '                currentChannelOperationsContext.events = currentChannelOperationsContext.events.union(with: events)',
    '                ',
    '                self.checkChannelOperationsCompletion()',
]
FINISH_ELSE = '            } else {'

FLAG_REWRITES = {
    'var canComplete: Bool = false': 'var differenceChainEnded: Bool = false',
    'var isInternallyComplete: Bool {': 'var allChannelsDone: Bool {',
    'if !channelOperationsContext.canComplete {': 'if !channelOperationsContext.differenceChainEnded {',
    'if !channelOperationsContext.isInternallyComplete {': 'if !channelOperationsContext.allChannelsDone {',
    'currentChannelOperationsContext.canComplete = true': 'currentChannelOperationsContext.differenceChainEnded = true',
}

# The two ends of the cycle inside checkChannelOperationsCompletion (after E1), and what replaces them. The first line
# of each (dropping the context) and, in the asynchronous one, the merge stay; the rest is the Impl's.
ASYNC_END = [
    '                    strongSelf.currentChannelOperationsContext = nil',
    '                    if let finalState = finalState {',
    '                        var mergedEvents = events',
    '                        mergedEvents = mergedEvents.union(with: AccountFinalStateEvents(state: finalState))',
    '                        if !mergedEvents.isEmpty {',
    '                            strongSelf.insertProcessEvents(mergedEvents)',
    '                        }',
    '                    }',
    '                    strongSelf.currentIsUpdatingValue = false',
    '                    strongSelf.eventHub.notifySignificantStateUpdateCompleted()',
    '                    // The events were inserted at the head of a queue that may be idle (Q12).',
    '                    strongSelf.startFirstOperation()',
]
ASYNC_END_KEPT = 4   # the first four lines stay (in the coordinator), the other eight are REPLACED_ASYNC_END
REPLACED_ASYNC_END = ASYNC_END[ASYNC_END_KEPT:]
NEW_ASYNC_END = [
    '                        // The events go in at the head of a queue that may be idle, so it is started (Q12).',
    '                        strongSelf.cycleEnded(mergedEvents, true)',
    '                    } else {',
    '                        strongSelf.cycleEnded(nil, true)',
    '                    }',
]
SYNC_END = [
    '                self.currentChannelOperationsContext = nil',
    '                let events = channelOperationsContext.events',
    '                if !events.isEmpty {',
    '                    self.insertProcessEvents(events)',
    '                }',
    '                self.currentIsUpdatingValue = false',
    '                self.eventHub.notifySignificantStateUpdateCompleted()',
]
SYNC_END_KEPT = 2
REPLACED_SYNC_END = SYNC_END[SYNC_END_KEPT:]
NEW_SYNC_END = [
    '                // No reset was asked for (an empty list of channels): nothing to replay. Reached only from',
    '                // `endDifferenceChain(events:)`, whose caller starts the queue.',
    '                self.cycleEnded(events, false)',
]

# Names only the Impl has: the moved code must not read any of them.
IMPL_ONLY = ['operations', 'insertProcessEvents', 'currentIsUpdatingValue', 'eventHub', 'startFirstOperation',
             'getNextId', 'removePossiblyDeliveredMessagesUniqueIds', 'finishPollCycle', 'differenceChainLog',
             'significantStateUpdateCompletedPipe', 'channelResetCoordinator']

IMPL_COORDINATOR = [
    '        /// The asynchronous channel resets of the running poll cycle (ChannelResetCoordinator.swift, state-sync spec',
    '        /// 3.5). Built on first use, which is on the queue like every use, from the constants above and `replayer`;',
    '        /// only this Impl holds it, and it holds this Impl only weakly (`cycleEnded`).',
    '        private lazy var channelResetCoordinator: ChannelResetCoordinator = ChannelResetCoordinator(',
    '            queue: self.queue,',
    '            accountPeerId: self.accountPeerId,',
    '            postbox: self.postbox,',
    '            network: self.network,',
    '            currentValidityMarker: self.currentValidityMarker,',
    '            replayer: self.replayer,',
    '            cycleEnded: { [weak self] events, startsFirstOperation in',
    '                self?.channelResetsEnded(events: events, startsFirstOperation: startsFirstOperation)',
    '            }',
    '        )',
]
IMPL_ADD_FORWARD = '            self.channelResetCoordinator.addAsyncResetChannels(peers: peers)'
IMPL_RESETS_ENDED = [
    '        /// The end of a poll cycle whose difference chain ended into pending channel resets',
    '        /// (`ChannelResetCoordinator.cycleEnded`), after the coordinator dropped its context: `events` (the cycle\'s,',
    '        /// with the resets\' replay merged in; nil when the replay returned nothing) are queued, isUpdating clears and',
    '        /// significantStateUpdateCompleted fires. After an asynchronous replay nothing else starts the queue, which',
    '        /// may be idle (Q12), so `startFirstOperation` is true; a context with nothing to replay ends inside',
    '        /// `finishPollCycle`, whose caller starts the queue.',
    '        private func channelResetsEnded(events: AccountFinalStateEvents?, startsFirstOperation: Bool) {',
    '            if let events = events, !events.isEmpty {',
    '                self.insertProcessEvents(events)',
    '            }',
    '            self.currentIsUpdatingValue = false',
    '            self.eventHub.notifySignificantStateUpdateCompleted()',
    '            if startsFirstOperation {',
    '                self.startFirstOperation()',
    '            }',
    '        }',
]
IMPL_FINISH_HEAD = '            if !self.channelResetCoordinator.endDifferenceChain(events: events) {'

COORD_HEADER = [
    'import Foundation',
    'import Postbox',
    'import SwiftSignalKit',
    '',
    '/// The asynchronous channel resets of one poll cycle (state-sync spec 3.5). A getDifference that finds channels it',
    '/// cannot bring up to date (an `updateChannelTooLong`, a channel without state, a previous launch\'s',
    '/// `invalidatedChannels` records) hands them here instead of resetting them inline (`asyncResetChannels` of',
    '/// `finalStateWithDifference`; inline when the app config sets `ios_disable_parallel_channel_reset_v2`). Each',
    '/// channel gets an `InvalidatedChannel` record with this launch\'s validity marker and its own `resetChannels` (one',
    '/// messages.getPeerDialogs), beside the difference chain; a channel already pending is reset again only when both',
    '/// requests carry a pts and the new one is lower. The resets of a cycle share one context, and the cycle ends here',
    '/// instead of in `finishPollCycle`: once the difference chain has ended (`differenceChainEnded`, set by',
    '/// `endDifferenceChain(events:)`, which also hands over the chain\'s events) and every reset has answered',
    '/// (`allChannelsDone`), the states are merged in channel-id order and replayed unverified',
    '/// (`.unverifiedChannelReset`) in one transaction that also clears every record, and `cycleEnded` gets the events.',
    '///',
    '/// Known gaps, kept as they are (docs/state-sync-audit-2026-10.md; stage 4 preserves behaviour):',
    '/// - C1: the replay is unverified and runs outside the operation queue, so a gap poll or a view poll of the same',
    '///   channel replayed before it is rolled back (pts, invalidatedPts, synchronizedUntil, read counts); it heals',
    '///   with extra requests.',
    '/// - Q9: the context is dropped only when the replay\'s result is delivered. A poll cycle that ends in between finds',
    '///   the context complete and replays the same states again (duplicate events); a channel added in between is',
    '///   dropped with the context (its reset is cancelled); and the delivery clears isUpdating even while another',
    '///   poll runs. With AUTH_KEY_DUPLICATED the resets retry on a dead key, so the context never completes and',
    '///   isUpdating stays true (still open). `EventDeliveryOrderTests` pins the window that works.',
    '///',
    '/// Every method is called on `queue`, and every signal it starts delivers there. `AccountStateManager.Impl` owns the',
    '/// coordinator; the coordinator reaches it only through `cycleEnded`, which holds it weakly.',
    'final class ChannelResetCoordinator {',
]
COORD_FLAG_DOCS = {
    'var differenceChainEnded: Bool = false': [
        '        /// The cycle\'s difference chain has ended (`endDifferenceChain(events:)`), its events are in `events`.',
    ],
    'var allChannelsDone: Bool {': [
        '        /// Every reset of the context has answered (a replaced reset counts by its replacement).',
    ],
}
COORD_FIELDS = [
    '    private let queue: Queue',
    '    private let accountPeerId: PeerId',
    '    private let postbox: Postbox',
    '    private let network: Network',
    '    private let currentValidityMarker: Int64',
    '    private let replayer: FinalStateReplayer',
    '    /// Ends the cycle in the Impl (`channelResetsEnded`): the events to queue, nil when the replay returned nothing,',
    '    /// and whether the queue must be started (true after an asynchronous replay, Q12).',
    '    private let cycleEnded: (AccountFinalStateEvents?, Bool) -> Void',
]
COORD_INIT = [
    '    init(queue: Queue, accountPeerId: PeerId, postbox: Postbox, network: Network, currentValidityMarker: Int64, replayer: FinalStateReplayer, cycleEnded: @escaping (AccountFinalStateEvents?, Bool) -> Void) {',
    '        self.queue = queue',
    '        self.accountPeerId = accountPeerId',
    '        self.postbox = postbox',
    '        self.network = network',
    '        self.currentValidityMarker = currentValidityMarker',
    '        self.replayer = replayer',
    '        self.cycleEnded = cycleEnded',
    '    }',
]
COORD_ADD_HEAD = [
    '    /// Starts a reset for each of `peers` that is not pending yet, or is pending with a higher pts than the one given;',
    '    /// the first call of a cycle creates the context. The Impl calls it only while a poll runs at the head of its',
    '    /// queue (it checks that first).',
    '    func addAsyncResetChannels(peers: [(peer: Peer, pts: Int32?)]) {',
]
COORD_END_HEAD = [
    '    /// The running cycle\'s difference chain ended with `events` (`finishPollCycle`). With a context pending, the',
    '    /// context takes the events and the cycle ends once its resets are done, which can be before this returns',
    '    /// (`cycleEnded`, not starting the queue); returns true. Without one, returns false and the caller ends the cycle.',
    '    func endDifferenceChain(events: AccountFinalStateEvents) -> Bool {',
]
COORD_END_TAIL = [
    '            return true',
    '        } else {',
    '            return false',
    '        }',
    '    }',
]
COORD_CHECK_DOC = [
    '    /// Replays the context once the chain has ended and every reset has answered; does nothing before that.',
]
COORD_FUNC_TAIL = ['    }']
COORD_END = ['}']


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


def find_block(lines, block, lo, hi, what):
    hits = [k for k in range(lo, hi - len(block) + 1) if lines[k:k + len(block)] == block]
    if len(hits) != 1:
        fail('{}: found {} times in lines {}-{}'.format(what, len(hits), lo + 1, hi))
    return hits[0]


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
        fail('{} already exists (E2 applied already?)'.format(TARGET))
    with open(source_path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('the source does not end with a newline')
    if 'ChannelResetCoordinator' in text:
        fail('the source already names ChannelResetCoordinator (E2 applied already?)')
    if 'eventHub.notifySignificantStateUpdateCompleted()' not in text:
        fail('E1 is not applied')
    src = text[:-1].split('\n')

    impl_head = find_once(src, lambda l: l == '    private final class Impl {', 0, len(src), 'Impl')
    impl_end = closing(src, impl_head, 4)
    edits = []
    generated_impl = []
    replaced_old = []    # source lines replaced by generated ones (not moved)

    # -- the two classes and the context property -----------------------------------------------------------------
    data_head = find_once(src, lambda l: l == DATA_CLASS, impl_head, impl_end, 'ChannelOperationData')
    data_end = closing(src, data_head, 8)
    context_head = find_once(src, lambda l: l == CONTEXT_CLASS, impl_head, impl_end, 'ChannelOperationsContext')
    context_end = closing(src, context_head, 8)
    if not (data_end < context_head and all(is_blank(src[k]) for k in range(data_end + 1, context_head))):
        fail('the two classes are not adjacent')
    if not is_blank(src[context_end + 1]):
        fail('no blank line after ChannelOperationsContext')
    data_unit = list(range(data_head, data_end + 1))
    context_unit = list(range(context_head, context_end + 1))
    edits.append((data_head, context_end + 2, []))
    prop = find_once(src, lambda l: l == CONTEXT_PROPERTY, impl_head, impl_end, 'currentChannelOperationsContext')
    edits.append((prop, prop + 1, IMPL_COORDINATOR))
    generated_impl += IMPL_COORDINATOR

    # -- addAsyncResetChannels: the body after the guard -----------------------------------------------------------
    add_head = find_once(src, lambda l: l == ADD_DECL, impl_head, impl_end, 'addAsyncResetChannels')
    add_end = closing(src, add_head, 8)
    add_first = find_once(src, lambda l: l == ADD_MOVED_FIRST, add_head, add_end, 'addAsyncResetChannels body')
    if src[add_first - 1] != '            }' or 'guard ' not in '\n'.join(src[add_head:add_first]):
        fail('addAsyncResetChannels does not open with its guard')
    add_unit = list(range(add_first, add_end))
    edits.append((add_first, add_end, [IMPL_ADD_FORWARD]))
    generated_impl.append(IMPL_ADD_FORWARD)

    # -- checkChannelOperationsCompletion -------------------------------------------------------------------------
    check_head = find_once(src, lambda l: l == CHECK_DECL, impl_head, impl_end, 'checkChannelOperationsCompletion')
    check_end = closing(src, check_head, 8)
    async_at = find_block(src, ASYNC_END, check_head, check_end, 'the asynchronous end of the cycle')
    sync_at = find_block(src, SYNC_END, check_head, check_end, 'the synchronous end of the cycle')
    if not async_at < sync_at:
        fail('the two ends of the cycle are out of order')
    async_replaced = list(range(async_at + ASYNC_END_KEPT, async_at + len(ASYNC_END)))
    sync_replaced = list(range(sync_at + SYNC_END_KEPT, sync_at + len(SYNC_END)))
    if src[sync_at + len(SYNC_END)] != '            }' or src[sync_at + len(SYNC_END) + 1] != '        }':
        fail('the synchronous end is not the end of the function')
    if src[async_at + len(ASYNC_END)] != '                })':
        fail('the asynchronous end is not the end of the replay\'s delivery')
    edits.append((check_head, check_end + 1, IMPL_RESETS_ENDED))
    generated_impl += IMPL_RESETS_ENDED
    replaced_old += [src[k] for k in async_replaced + sync_replaced]

    # -- finishPollCycle: the pending-context branch --------------------------------------------------------------
    finish_head = find_once(src, lambda l: l == FINISH_DECL, impl_head, impl_end, 'finishPollCycle')
    finish_end = closing(src, finish_head, 8)
    branch_at = find_block(src, FINISH_BRANCH + [FINISH_ELSE], finish_head, finish_end, 'finishPollCycle\'s pending branch')
    finish_unit = list(range(branch_at, branch_at + len(FINISH_BRANCH)))
    edits.append((branch_at, branch_at + len(FINISH_BRANCH) + 1, [IMPL_FINISH_HEAD]))
    generated_impl.append(IMPL_FINISH_HEAD)
    replaced_old.append(FINISH_ELSE)

    # -- apply to the source --------------------------------------------------------------------------------------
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

    # -- the coordinator ------------------------------------------------------------------------------------------
    rewritten = []
    moved_original = []
    moved_rewritten = []
    moved_blocks = []

    def rewrite(line):
        stripped = line.strip()
        if stripped in FLAG_REWRITES:
            new = line.replace(stripped, FLAG_REWRITES[stripped])
            rewritten.append((stripped, FLAG_REWRITES[stripped]))
            return new
        return line

    def emit(idx, skip=()):
        block = []
        for i in idx:
            if i in skip:
                continue
            old = src[i]
            new = rewrite(old)
            moved_original.append(old)
            if not is_blank(old):
                moved_rewritten.append(new)
            block.append(new)
        block = dedent(block, 4)
        # `coord += emit(...)`: the block will start at the coordinator's current end.
        moved_blocks.append((len(coord), idx, block))
        return block

    coord = list(COORD_HEADER)
    generated_coord = list(COORD_HEADER)
    coord += emit(data_unit)
    coord.append('')
    # The context class, in pieces: a doc comment goes in above each renamed flag.
    flag_lines = [k for k in context_unit if FLAG_REWRITES.get(src[k].strip()) in COORD_FLAG_DOCS]
    if len(flag_lines) != len(COORD_FLAG_DOCS):
        fail('the context class does not declare both flags')
    cuts = [context_unit[0]] + flag_lines + [context_unit[-1] + 1]
    for piece_start, piece_end in zip(cuts, cuts[1:]):
        if piece_start in flag_lines:
            docs = COORD_FLAG_DOCS[FLAG_REWRITES[src[piece_start].strip()]]
            coord += docs
            generated_coord += docs
        coord += emit(list(range(piece_start, piece_end)))
    coord.append('')
    coord += COORD_FIELDS
    generated_coord += COORD_FIELDS
    coord.append('')
    coord += emit([prop])
    coord.append('')
    coord += COORD_INIT
    generated_coord += COORD_INIT
    coord.append('')
    coord += COORD_ADD_HEAD
    generated_coord += COORD_ADD_HEAD
    coord += emit(add_unit)
    coord += COORD_FUNC_TAIL
    generated_coord += COORD_FUNC_TAIL
    coord.append('')
    coord += COORD_END_HEAD
    generated_coord += COORD_END_HEAD
    coord += emit(finish_unit)
    coord += COORD_END_TAIL
    generated_coord += COORD_END_TAIL
    coord.append('')
    coord += COORD_CHECK_DOC
    generated_coord += COORD_CHECK_DOC
    # checkChannelOperationsCompletion, with its two ends replaced. The kept parts are moved blocks of their own.
    check_moved = [k for k in range(check_head, check_end + 1) if k not in set(async_replaced + sync_replaced)]
    first_part = [k for k in check_moved if k < async_at + ASYNC_END_KEPT]
    middle_part = [k for k in check_moved if async_at + ASYNC_END_KEPT <= k < sync_at + SYNC_END_KEPT]
    last_part = [k for k in check_moved if k >= sync_at + SYNC_END_KEPT]
    coord += emit(first_part)
    coord += dedent(NEW_ASYNC_END, 4)
    generated_coord += NEW_ASYNC_END
    coord += emit(middle_part)
    coord += dedent(NEW_SYNC_END, 4)
    generated_coord += NEW_SYNC_END
    coord += emit(last_part)
    coord += COORD_END
    generated_coord += COORD_END

    # -- checks ---------------------------------------------------------------------------------------------------
    if significant(coord) != significant(generated_coord) + significant(moved_rewritten):
        expected = significant(generated_coord) + significant(moved_rewritten)
        fail('coordinator multiset differs: missing {} extra {}'.format(dict(expected - significant(coord)), dict(significant(coord) - expected)))
    lhs = significant(src) + significant(generated_impl)
    rhs = significant(new_src) + significant(moved_original) + significant(replaced_old)
    if lhs != rhs:
        fail('source multiset differs: missing {} extra {}'.format(dict(lhs - rhs), dict(rhs - lhs)))
    moved_indices = data_unit + context_unit + [prop] + add_unit + finish_unit + check_moved
    if len(moved_indices) != len(set(moved_indices)):
        fail('a source line was moved twice')
    if sorted(rewritten) != sorted((k, v) for k, v in FLAG_REWRITES.items()):
        fail('flag rewrites applied {} (expected each of {} once)'.format(rewritten, list(FLAG_REWRITES)))
    # Each moved block is in the coordinator where it was emitted, contiguous and verbatim (after its rewrites), and
    # the pieces of one source unit keep their source order.
    for pos, idx, block in moved_blocks:
        if coord[pos:pos + len(block)] != block:
            fail('a moved block is not contiguous at coordinator line {}: {!r}'.format(pos + 1, '\n'.join(block)[:120]))
    for unit in (context_unit, list(range(check_head, check_end + 1))):
        pieces = [(pos, idx[0]) for pos, idx, block in moved_blocks if idx and idx[0] in unit]
        if [p for p, _ in pieces] != sorted(p for p, _ in pieces) or [i for _, i in pieces] != sorted(i for _, i in pieces):
            fail('the pieces of a moved unit are out of order')
    # The moved code reads nothing only Impl has.
    coord_body = coord[len(COORD_HEADER):]
    for k, line in enumerate(coord_body):
        code = code_part(line)
        for name in IMPL_ONLY:
            # An argument label of the same spelling (`removePossiblyDeliveredMessagesUniqueIds: [:]`) is not a read.
            if re.search(r'(?<![A-Za-z0-9_])' + re.escape(name) + r'(?![A-Za-z0-9_])(?!\s*:)', code):
                fail('the coordinator names {}: {!r}'.format(name, line.strip()))
    # Nothing moved is left in the source.
    for k, line in enumerate(new_src):
        code = code_part(line)
        for name in ('ChannelOperationData', 'ChannelOperationsContext', 'currentChannelOperationsContext',
                     'checkChannelOperationsCompletion', 'canComplete', 'isInternallyComplete', 'pendingChannels',
                     'channelResults'):
            if re.search(r'(?<![A-Za-z0-9_])' + re.escape(name) + r'(?![A-Za-z0-9_])', code):
                fail('{} is still named at line {}: {!r}'.format(name, k + 1, line.strip()))
    if brace_balance(new_src) != 0 or brace_balance(coord) != 0:
        fail('braces do not balance (source {}, coordinator {})'.format(brace_balance(new_src), brace_balance(coord)))

    print('verified: {} + {} class lines, {} addAsyncResetChannels body lines, {} finishPollCycle branch lines, {} '
          'checkChannelOperationsCompletion lines moved ({} non-blank); {} flag rewrites; {} + {} cycle-end lines '
          'replaced by cycleEnded calls'.format(len(data_unit), len(context_unit), len(add_unit), len(finish_unit),
                                                len(check_moved), len(moved_rewritten), len(rewritten),
                                                len(async_replaced), len(sync_replaced)))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(source_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(new_src) + '\n')
    with open(target_path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(coord) + '\n')
    print('OK')


if __name__ == '__main__':
    main()
