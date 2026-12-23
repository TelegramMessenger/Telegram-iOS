#!/usr/bin/env python3
"""Stage 3, task I2: every case of UpdateInterpreter.apply(_:) becomes a method in a family file.

Usage: python3 move_I2.py <repo root> [--dry-run]

Runs on the tree after move_I1.py. Finds by structure (brace depth, never line numbers): `struct
UpdateInterpreter {`, its `mutating func apply(_ update: Api.Update) {`, whose only statement is
`switch update {`, the switch's top-level case labels (depth 3), and the nested `enum TypingDraftText`.

For every case except `default`, in the switch's order:
  - its body moves VERBATIM (uniformly re-indented to 8 spaces) into
        mutating func apply<Case>(_ <binding>: Api.Update.Cons_<case>) {
    in `extension UpdateInterpreter` in UpdateInterpreter+<Family>.swift (FAMILIES below; inside a file the
    methods keep the switch's relative order). The parameter is named after the case's binding, so the body
    reads it unchanged; a body that reads the switch subject `update` also gets `_ update: Api.Update`.
  - the label stays in the switch, in its place, and its body becomes the single line
        self.apply<Case>(<binding>[, update])
`default: break` stays as it is. `enum TypingDraftText` moves verbatim to UpdateInterpreter+Typing.swift.
apply(_:)'s doc comment (move_I1.py's, APPLY_DOC_OLD) is replaced by APPLY_DOC_NEW, which says where the bodies are.

The only text that changes inside a moved body is EXPECTED_REWRITES: `.updateDialogPinned`'s G4 `break`
left the switch; inside a method an unlabelled `break` outside a loop or switch does not compile (a Sema
error `swiftc -parse` does not report), so it becomes `return`, which leaves the method, after which the
switch ends exactly as the `break` ended it; its comment says so. Any other break/continue/fallthrough that
would leave a body stops the script.

Checks before anything is written: the partition (every case in exactly one family, every family name a
case); the labels of the new switch equal the old ones, in order, each once; every body occurs verbatim
(after the uniform re-indent and the listed rewrites) and contiguously in its family file, exactly once;
the multiset of non-blank lines, compared stripped, is identical once generated lines (imports, extension
and method scaffolding, the dispatch calls) and the rewrites are accounted for; each method is declared and
called once; no body reads a generated method name or `apply`; no closure in a body reads a stored property
(an escaping closure capturing `self` in a mutating method is a SIL error invisible to `swiftc -parse`);
every output file's braces balance; no family file exists yet.

Python 3 standard library only.
"""
import collections
import os
import re
import sys

TARGET = 'submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift'
FAMILY_DIR = 'submodules/TelegramCore/Sources/State/Sync'

# Family -> (doc comment of its extension, the cases it holds by their first constructor name).
FAMILIES = collections.OrderedDict([
    ('Channels', ('Channel updates that carry a pts, checked against the channel\'s state, and the ones that ask\n/// for their channel to be polled. What they ask for collects in `{recovery}`.', [
        'updateChannelTooLong', 'updatePinnedForumTopics', 'updateDeleteChannelMessages', 'updateEditChannelMessage',
        'updateChannelWebPage', 'updateNewChannelMessage', 'updatePinnedChannelMessages',
    ])),
    ('Messages', ('Messages outside the channel pts sequence (common-box, ephemeral, secret, scheduled and quick-reply\n/// messages) and what hangs off a message: web pages, polls, reactions, views, transcriptions, drafts.', [
        'updateChannelAvailableMessages', 'updateDeleteMessages', 'updatePinnedMessages', 'updateEditMessage',
        'updateNewMessage', 'updateNewEphemeralMessage', 'updateEditEphemeralMessage', 'updateDeleteEphemeralMessages',
        'updateServiceNotification', 'updateWebPage', 'updateTranscribedAudio', 'updateNewEncryptedMessage',
        'updateChannelMessageViews', 'updateDraftMessage', 'updateMessagePoll', 'updateNewScheduledMessage',
        'updateQuickReplyMessage', 'updateDeleteScheduledMessages', 'updateDeleteQuickReplyMessages', 'updateMessageID',
        'updateMessageReactions', 'updateMessageExtendedMedia',
    ])),
    ('ReadStates', ('Read states: inboxes and outboxes, threads, unread marks, read message contents and the feed.', [
        'updateReadChannelInbox', 'updateReadChannelOutbox', 'updateReadHistoryInbox', 'updateReadHistoryOutbox',
        'updateReadChannelDiscussionInbox', 'updateReadChannelDiscussionOutbox', 'updateReadMonoForumInbox',
        'updateReadMonoForumOutbox', 'updateDialogUnreadMark', 'updateEncryptedMessagesRead', 'updateReadMessagesContents',
        'updateChannelReadMessagesContents', 'updateReadFeed',
    ])),
    ('Peers', ('Peers and their cached data: users, basic groups and their participants, channels, secret chats.', [
        'updateChannel', 'updateChat', 'updateChatParticipants', 'updateChatParticipantAdd', 'updateChatParticipantDelete',
        'updateChatParticipantAdmin', 'updateChatParticipantRank', 'updateChatDefaultBannedRights', 'updatePeerBlocked',
        'updateUserStatus', 'updateUserName', 'updateUserPhone', 'updateUserEmojiStatus', 'updatePeerSettings',
        'updateEncryption', 'updatePeerHistoryTTL', 'updatePendingJoinRequests', 'updatePeerWallpaper',
    ])),
    ('Bots', ('Bots: commands, menu buttons, attachment-menu bots and web views.', [
        'updateBotCommands', 'updateBotMenuButton', 'updateAttachMenuBots', 'updateWebViewResultSent',
        'updateJoinChatWebViewDecision',
    ])),
    ('Typing', ('Typing activity and live typing drafts, kept only from a dated batch that is less than 60 s old by\n/// `serverTime` (a difference has no date).', [
        'updateUserTyping', 'updateChatUserTyping', 'updateChannelUserTyping', 'updateEncryptedChatTyping',
    ])),
    ('ChatList', ('The chat list: pinned chats, pinned saved-messages chats and forum topics, folders and chat filters.', [
        'updateDialogPinned', 'updatePinnedDialogs', 'updateSavedDialogPinned', 'updatePinnedSavedDialogs',
        'updatePinnedForumTopic', 'updateFolderPeers', 'updateDialogFilters', 'updateDialogFilterOrder', 'updateDialogFilter',
    ])),
    ('Calls', ('Calls and group calls.', [
        'updatePhoneCall', 'updatePhoneCallSignalingData', 'updateGroupCallParticipants', 'updateGroupCall',
        'updateGroupCallChainBlocks', 'updateGroupCallMessage', 'updateGroupCallEncryptedMessage',
    ])),
    ('Stories', ('Stories.', [
        'updateStory', 'updateReadStories', 'updateStoriesStealthMode', 'updateSentStoryReaction',
    ])),
    ('Payments', ('Stars, the wallet, paid reactions and paid messages, gift auctions and the emoji game.', [
        'updateStarsBalance', 'updateSentWalletTransaction', 'updateWalletTonConnectSession',
        'updateWalletTonConnectPendingDisconnect', 'updateWalletState', 'updateStarsRevenueStatus',
        'updatePaidReactionPrivacy', 'updateMonoForumNoPaidException', 'updateStarGiftAuctionState',
        'updateStarGiftAuctionUserState', 'updateEmojiGameInfo',
    ])),
    ('Settings', ('Account settings: notification settings, stickers and GIFs, language packs, themes, the app config,\n/// authorizations and the in-app browser.', [
        'updateNotifySettings', 'updateNewStickerSet', 'updateStickerSetsOrder', 'updateMoveStickerSetToTop',
        'updateStickerSets', 'updateSavedGifs', 'updateLangPackTooLong', 'updateLangPack', 'updateTheme', 'updateConfig',
        'updateNewAuthorization', 'updateNewBotConnection', 'updateWebBrowserSettings', 'updateWebBrowserException',
    ])),
])
TYPING_FAMILY = 'Typing'
# A label with several constructors is named here; any other method is `apply` + the case name without `update`.
METHOD_NAME_OVERRIDES = {
    ('updateSentWalletTransaction', 'updateWalletGaslessInfo'): 'applyWalletTransferUpdate',
}
# (case, old stripped line, new stripped line): the only edits inside moved bodies; each must apply exactly once.
EXPECTED_REWRITES = [
    ('updateDialogPinned', '// This `break` leaves the switch, not the loop over the updates.',
     '// This `return` leaves only this update\'s method; the loop over the updates goes on.'),
    ('updateDialogPinned', 'break', 'return'),
]
APPLY_LINE = 'mutating func apply(_ update: Api.Update) {'
# move_I1.py's doc comment on apply(_:) (exactly these lines, directly above it) and its replacement.
APPLY_DOC_OLD = [
    '    /// Interprets one update. This is the switch that was the update loop of',
    '    /// `finalStateWithUpdatesAndServerTime`, case for case; `default` ignores the updates not handled here.',
]
APPLY_DOC_NEW = [
    '    /// Interprets one update: each case calls its method, in `UpdateInterpreter+<Family>.swift`. The cases',
    '    /// keep the order of the switch they come from (the update loop of `finalStateWithUpdatesAndServerTime`);',
    '    /// `default` ignores the updates not handled here.',
]
SWITCH_LINE = 'switch update {'
METHOD_INDENT = 8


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


def depths(code_lines):
    before, after = [], []
    depth = 0
    for line in code_lines:
        before.append(depth)
        depth += line.count('{') - line.count('}')
        if depth < 0:
            fail('brace depth below zero')
        after.append(depth)
    if depth != 0:
        fail('braces do not balance over the file')
    return before, after


def closing_line(start, depth_after, code_lines):
    """The line closing the block opened on `start` (whose depth after is d+1): first later line whose depth
    after is d. It must be a bare `}`."""
    target = depth_after[start] - 1
    for j in range(start + 1, len(code_lines)):
        if depth_after[j] == target:
            if code_lines[j].strip() != '}':
                fail('block opened at line {} closes on a line that is not a bare brace: line {}'.format(start + 1, j + 1))
            return j
    fail('no closing brace for line {}'.format(start + 1))


def identifier_re(name):
    return re.compile(r'(?<![\w.$])' + re.escape(name) + r'(?!\w)')


def references(code_lines, names):
    """name -> list of 0-based indices (into code_lines) of lines that reference it as a bare identifier
    (not after `.`). An argument label `name:` counts too (conservative)."""
    found = collections.OrderedDict()
    for name in names:
        rx = identifier_re(name)
        hits = [k for k, line in enumerate(code_lines) if rx.search(line)]
        if hits:
            found[name] = hits
    return found


BLOCK_KEYWORDS = ('if', 'guard', 'else', 'for', 'while', 'repeat', 'switch', 'do', 'catch', 'defer')


def classify_braces(code_lines):
    """Per line, per `{`: the kind of block it opens ('closure', 'loop', 'switch', 'block'); and per line the
    stack of open kinds at the start of each character. Returns a list (per line) of lists of
    (column, kind_stack_after_this_char) events for `{`/`}` and the stack at line start."""
    stack = []
    paren = 0
    saved_parens = []  # the enclosing paren depth, saved at each `{` (a closure body starts at depth 0)
    starts = []
    events = []
    for line in code_lines:
        starts.append(list(stack))
        line_events = []
        for col, ch in enumerate(line):
            if ch in '([':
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
                    word = re.match(r'^(\w+)', prefix)
                    word = word.group(1) if word else ''
                    if word in ('for', 'while', 'repeat'):
                        kind = 'loop'
                    elif word == 'switch':
                        kind = 'switch'
                    elif word in BLOCK_KEYWORDS:
                        kind = 'block'
                    else:
                        kind = 'closure'
                stack.append(kind)
                saved_parens.append(paren)
                paren = 0
                line_events.append((col, list(stack)))
            elif ch == '}':
                if not stack:
                    fail('brace classification underflow')
                stack.pop()
                paren = saved_parens.pop()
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


def closure_member_reads(code_lines, members):
    """(line index, name) for each stored-property name read inside a closure."""
    starts, events = classify_braces(code_lines)
    found = []
    for k, line in enumerate(code_lines):
        for name in members:
            for m in identifier_re(name).finditer(line):
                if 'closure' in stack_at(starts, events, k, m.start()):
                    found.append((k, name))
    return found


def control_transfers(code_lines):
    """(line index, keyword, stack) for each break/continue/fallthrough; labelled ones stop the script."""
    starts, events = classify_braces(code_lines)
    found = []
    for k, line in enumerate(code_lines):
        for m in re.finditer(r'(?<![\w.$])(break|continue|fallthrough)(?!\w)([ \t]+\w+)?', line):
            if m.group(2):
                fail('labelled {} at relative line {}: {!r}'.format(m.group(1), k + 1, line.strip()))
            found.append((k, m.group(1), stack_at(starts, events, k, m.start())))
    return found


def significant(lines):
    return [l.strip() for l in lines if l.strip() != '']


LABEL_BINDING_RE = re.compile(r'^case let \.(\w+)\((\w+)\):$')
LABEL_PLAIN_RE = re.compile(r'^case (\.\w+(?:,\s*\.\w+)*):$')
COMMENT_RE = re.compile(r'^\s*//')


def method_name(names):
    if tuple(names) in METHOD_NAME_OVERRIDES:
        return METHOD_NAME_OVERRIDES[tuple(names)]
    if len(names) != 1:
        fail('label with several constructors needs a METHOD_NAME_OVERRIDES entry: {}'.format(names))
    name = names[0]
    if not re.match(r'^update[A-Z]', name):
        fail('case {} does not start with `update`'.format(name))
    return 'apply' + name[len('update'):]


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    path = os.path.join(root, TARGET)
    with open(path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('file does not end with a newline')
    lines = text[:-1].split('\n')
    code = code_only(text)[:-1].split('\n')
    before, after = depths(code)

    family_paths = collections.OrderedDict((family, os.path.join(FAMILY_DIR, 'UpdateInterpreter+{}.swift'.format(family))) for family in FAMILIES)
    for rel in family_paths.values():
        if os.path.exists(os.path.join(root, rel)):
            fail('{} already exists'.format(rel))

    # Imports: the leading import block, copied to every family file.
    imports = []
    for line in lines:
        if line.strip() == '':
            continue
        if re.match(r'^(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+\w+', line):
            imports.append(line)
            continue
        break
    if not any('TelegramApi' in l for l in imports):
        fail('no TelegramApi import to copy')

    # The struct, apply, the switch.
    structs = [k for k, c in enumerate(code) if before[k] == 0 and c.strip() == 'struct UpdateInterpreter {']
    if len(structs) != 1:
        fail('expected one `struct UpdateInterpreter {` (run move_I1.py first)')
    struct_line = structs[0]
    struct_end = closing_line(struct_line, after, code)
    applies = [k for k in range(struct_line + 1, struct_end) if before[k] == 1 and code[k].strip() == APPLY_LINE]
    if len(applies) != 1:
        fail('expected one `{}` in the struct'.format(APPLY_LINE))
    apply_line = applies[0]
    apply_end = closing_line(apply_line, after, code)
    inner = [k for k in range(apply_line + 1, apply_end) if lines[k].strip() != '']
    if not inner or code[inner[0]].strip() != SWITCH_LINE:
        fail('apply(_:) must consist of `{}`'.format(SWITCH_LINE))
    switch_line = inner[0]
    switch_end = closing_line(switch_line, after, code)
    if any(lines[k].strip() != '' for k in range(switch_end + 1, apply_end)):
        fail('apply(_:) holds more than the switch')

    # Stored properties (for the closure-capture check) and the enum.
    members = []
    enum_range = None
    k = struct_line + 1
    while k < struct_end:
        if before[k] == 1:
            m = re.match(r'^(?:let|var)\s+(\w+)\s*:', code[k].strip())
            if m:
                members.append(m.group(1))
            if code[k].strip() == 'enum TypingDraftText {':
                enum_end = closing_line(k, after, code)
                enum_range = (k, enum_end)
                k = enum_end + 1
                continue
        k += 1
    if enum_range is None:
        fail('enum TypingDraftText not found in the struct')
    for required in ('accountPeerId', 'state', 'updatesDate', 'serverTime', 'currentTime', 'updatedState'):
        if required not in members:
            fail('stored property {} not found'.format(required))
    recovery = [m for m in members if m not in ('accountPeerId', 'state', 'updatesDate', 'serverTime', 'currentTime', 'updatedState')]
    if len(recovery) != 1:
        fail('expected exactly one more stored property (the channel recovery requests), found {}'.format(recovery))
    recovery = recovery[0]

    # Labels and bodies.
    label_lines = [k for k in range(switch_line + 1, switch_end) if before[k] == 3 and re.match(r'^(case\s|default\s*:)', code[k].strip())]
    if not label_lines or label_lines[0] != next(k for k in range(switch_line + 1, switch_end) if lines[k].strip() != ''):
        fail('the switch does not start with a case label')
    cases = []
    for index, label in enumerate(label_lines):
        stop = label_lines[index + 1] if index + 1 < len(label_lines) else switch_end
        body = list(range(label + 1, stop))
        # Comment lines directly above the next label belong to it.
        attached = []
        while body and COMMENT_RE.match(lines[body[-1]]) and before[body[-1]] == 3 and index + 1 < len(label_lines):
            attached.insert(0, body.pop())
        while body and lines[body[-1]].strip() == '':
            body.pop()
        while body and lines[body[0]].strip() == '':
            body.pop(0)
        if index + 1 < len(label_lines):
            label_lines_attached = attached
        else:
            label_lines_attached = []
        cases.append(dict(label=label, body=body, attached_next=label_lines_attached))
    for index, case in enumerate(cases):
        case['attached'] = cases[index - 1]['attached_next'] if index > 0 else []
    label_texts = [lines[c['label']].strip() for c in cases]
    if len(set(label_texts)) != len(label_texts):
        fail('duplicate case labels')
    if label_texts[-1] != 'default:':
        fail('the last label must be `default:`')

    family_of = {}
    for family, (_, names) in FAMILIES.items():
        for name in names:
            if name in family_of:
                fail('{} is in two families'.format(name))
            family_of[name] = family

    seen_names = set()
    methods = set()
    for case in cases[:-1]:
        label_text = lines[case['label']].strip()
        m = LABEL_BINDING_RE.match(label_text)
        if m:
            names, binding = [m.group(1)], m.group(2)
        else:
            m = LABEL_PLAIN_RE.match(label_text)
            if not m:
                fail('unsupported case label {!r}'.format(label_text))
            names, binding = [n.strip()[1:] for n in m.group(1).split(',')], None
        if names[0] not in family_of:
            fail('case {} has no family'.format(names[0]))
        for name in names[1:]:
            if name in family_of:
                fail('{} is listed as a family case but is not the first constructor of its label'.format(name))
        seen_names.add(names[0])
        if not case['body']:
            fail('case {} has an empty body'.format(names[0]))
        case['names'] = names
        case['binding'] = binding
        case['family'] = family_of[names[0]]
        case['method'] = method_name(names)
        if case['method'] in methods:
            fail('method name {} twice'.format(case['method']))
        methods.add(case['method'])
    missing = sorted(set(family_of) - seen_names)
    if missing:
        fail('family table names cases the switch does not have: {}'.format(missing))

    # Per-body checks and the moved text.
    method_rxs = [(name, identifier_re(name)) for name in sorted(methods | {'apply'})]
    rewrites_left = list(EXPECTED_REWRITES)
    rewritten_old, rewritten_new = [], []
    for case in cases[:-1]:
        body_code = [code[k] for k in case['body']]
        body_lines = [lines[k] for k in case['body']]
        name = case['names'][0]
        if before[case['body'][0]] != 3 or after[case['body'][-1]] != 3:
            fail('the body of {} does not balance its braces'.format(name))
        for k2, line in enumerate(body_code):
            for method, rx in method_rxs:
                if rx.search(line):
                    fail('the body of {} reads the name {} (line {})'.format(name, method, case['body'][k2] + 1))
        captured = closure_member_reads(body_code, members)
        if captured:
            fail('closures in {} read stored properties: {}'.format(name, [(case['body'][h] + 1, n) for h, n in captured]))
        case['uses_update'] = bool(references(body_code, ['update']))
        escaping = []
        for k2, keyword, stack in control_transfers(body_code):
            if keyword == 'break' and not any(kind in stack for kind in ('loop', 'switch', 'closure')):
                escaping.append(k2)
            elif keyword == 'continue' and not any(kind in stack for kind in ('loop', 'closure')):
                fail('`continue` leaves the body of {} (line {})'.format(name, case['body'][k2] + 1))
            elif keyword == 'fallthrough' and 'switch' not in stack:
                fail('`fallthrough` leaves the body of {} (line {})'.format(name, case['body'][k2] + 1))
        # Uniform re-indent to METHOD_INDENT.
        indents = [len(l) - len(l.lstrip(' ')) for l in body_lines if l.strip() != '']
        if any('\t' in l[:len(l) - len(l.lstrip())] for l in body_lines):
            fail('tab indentation in {}'.format(name))
        dedent = min(indents) - METHOD_INDENT
        if dedent < 0:
            fail('the body of {} is indented less than {}'.format(name, METHOD_INDENT))
        moved = [l[dedent:] if l.strip() != '' else '' for l in body_lines]
        for k2 in escaping:
            entry = (name, 'break', 'return')
            if entry not in rewrites_left or body_lines[k2].strip() != 'break':
                fail('a `break` in {} would leave the method (line {}); not in EXPECTED_REWRITES'.format(name, case['body'][k2] + 1))
        for entry in [e for e in rewrites_left if e[0] == name]:
            hits = [k2 for k2, l in enumerate(moved) if l.strip() == entry[1]]
            if entry[1] == 'break':
                hits = [k2 for k2 in hits if k2 in escaping]
            if len(hits) != 1:
                fail('rewrite {} applies {} times in {}'.format(entry, len(hits), name))
            k2 = hits[0]
            indent = moved[k2][:len(moved[k2]) - len(moved[k2].lstrip())]
            moved[k2] = indent + entry[2]
            rewritten_old.append(entry[1])
            rewritten_new.append(entry[2])
            rewrites_left.remove(entry)
        for k2 in escaping:
            if moved[k2].strip() != 'return':
                fail('escaping `break` in {} not rewritten'.format(name))
        case['moved'] = moved
    if rewrites_left:
        fail('rewrites not applied: {}'.format(rewrites_left))

    # Build the family files.
    generated = []

    def gen(line):
        generated.append(line)
        return line

    family_texts = collections.OrderedDict()
    for family, (doc, _) in FAMILIES.items():
        out = [gen(l) for l in imports]
        out.append('')
        out += [gen(l) for l in ('/// ' + doc.format(recovery=recovery)).split('\n')]
        out.append(gen('extension UpdateInterpreter {'))
        first = True
        if family == TYPING_FAMILY:
            out += lines[enum_range[0]:enum_range[1] + 1]
            first = False
        for case in cases[:-1]:
            if case['family'] != family:
                continue
            params = []
            if case['binding']:
                params.append('_ {}: Api.Update.Cons_{}'.format(case['binding'], case['names'][0]))
            if case['uses_update']:
                params.append('_ update: Api.Update')
            if not first:
                out.append('    ')
            first = False
            out.append(gen('    mutating func {}({}) {{'.format(case['method'], ', '.join(params))))
            out += case['moved']
            out.append(gen('    }'))
        out.append(gen('}'))
        family_texts[family] = out

    # Build the new UpdateInterpreter.swift: the dispatcher, and the struct without the enum.
    dispatcher = []
    for case in cases:
        dispatcher += ['            ' + lines[k].strip() for k in case['attached']]
        dispatcher.append('            ' + lines[case['label']].strip())
        if 'method' not in case:
            dispatcher += [lines[k] for k in case['body']]
            continue
        args = ([case['binding']] if case['binding'] else []) + (['update'] if case['uses_update'] else [])
        dispatcher.append(gen('                self.{}({})'.format(case['method'], ', '.join(args))))
    doc_start = apply_line - len(APPLY_DOC_OLD)
    if lines[doc_start:apply_line] != APPLY_DOC_OLD:
        fail('the doc comment above apply(_:) is not the one move_I1.py wrote')
    enum_drop = set(range(enum_range[0], enum_range[1] + 1))
    if enum_range[1] + 1 < struct_end and lines[enum_range[1] + 1].strip() == '':
        enum_drop.add(enum_range[1] + 1)
    new_lines = []
    for k, line in enumerate(lines):
        if k in enum_drop:
            continue
        if switch_line < k < switch_end:
            if k == switch_line + 1:
                new_lines += dispatcher
            continue
        if doc_start <= k < apply_line:
            if k == doc_start:
                new_lines += [gen(l) for l in APPLY_DOC_NEW]
            continue
        new_lines.append(line)
    new_text = '\n'.join(new_lines) + '\n'

    # Verification 1: labels.
    new_code = code_only(new_text)[:-1].split('\n')
    new_before, new_after = depths(new_code)
    new_apply = [k for k, c in enumerate(new_code) if c.strip() == APPLY_LINE]
    if len(new_apply) != 1:
        fail('apply(_:) not found once in the output')
    new_switch = new_apply[0] + 1
    new_switch_end = closing_line(new_switch, new_after, new_code)
    new_labels = [new_lines[k].strip() for k in range(new_switch + 1, new_switch_end) if new_before[k] == 3 and re.match(r'^(case\s|default\s*:)', new_code[k].strip())]
    if new_labels != label_texts:
        fail('the dispatcher labels differ from the switch labels')
    # Verification 2: multiset of significant lines.
    all_new = list(new_lines)
    for out in family_texts.values():
        all_new += out
    old_sig = collections.Counter(significant(lines)) - collections.Counter(rewritten_old) - collections.Counter(significant(APPLY_DOC_OLD))
    new_sig = collections.Counter(significant(all_new)) - collections.Counter(significant(generated)) - collections.Counter(rewritten_new)
    if old_sig != new_sig:
        fail('line multisets differ: missing {} extra {}'.format(list((old_sig - new_sig).items())[:3], list((new_sig - old_sig).items())[:3]))
    # Verification 3: every body contiguous and once in its file, framed by its method; every method called once.
    called = collections.Counter()
    for line in dispatcher:
        m = re.match(r'^\s*self\.(\w+)\(', line)
        if m:
            called[m.group(1)] += 1
    for case in cases[:-1]:
        family_text = '\n'.join(family_texts[case['family']]) + '\n'
        header = next(l for l in family_texts[case['family']] if l.startswith('    mutating func {}('.format(case['method'])))
        block = '\n'.join([header] + case['moved'] + ['    }']) + '\n'
        if family_text.count(block) != 1:
            fail('the body of {} is not contiguous in its file'.format(case['names'][0]))
        if called[case['method']] != 1:
            fail('{} is called {} times'.format(case['method'], called[case['method']]))
    declared = collections.Counter()
    for out in family_texts.values():
        for line in out:
            m = re.match(r'^    mutating func (\w+)\(', line)
            if m:
                declared[m.group(1)] += 1
    if set(declared) != methods or any(v != 1 for v in declared.values()):
        fail('methods declared {} differ from cases'.format(sum(declared.values())))
    enum_text = '\n'.join(lines[enum_range[0]:enum_range[1] + 1]) + '\n'
    if ('\n'.join(family_texts[TYPING_FAMILY]) + '\n').count(enum_text) != 1 or new_text.count(enum_text) != 0:
        fail('enum TypingDraftText not moved exactly once')
    for family, out in family_texts.items():
        depths(code_only('\n'.join(out) + '\n')[:-1].split('\n'))

    print('verified: {} cases + default, {} families, {} significant lines accounted for, rewrites {}'.format(
        len(cases) - 1, len(family_texts), sum(old_sig.values()), list(zip(rewritten_old, rewritten_new))))
    for family, out in family_texts.items():
        print('  UpdateInterpreter+{:<12} {:>3} methods {:>5} lines'.format(family + '.swift', sum(1 for c in cases[:-1] if c['family'] == family), len(out)))
    print('  UpdateInterpreter.swift          {:>5} lines (was {})'.format(len(new_lines), len(lines)))
    if dry_run:
        print('dry run: nothing written')
        return
    for family, out in family_texts.items():
        with open(os.path.join(root, family_paths[family]), 'w', encoding='utf-8') as f:
            f.write('\n'.join(out) + '\n')
    with open(path, 'w', encoding='utf-8') as f:
        f.write(new_text)
    print('wrote {} family files and {}'.format(len(family_texts), TARGET))


if __name__ == '__main__':
    main()
