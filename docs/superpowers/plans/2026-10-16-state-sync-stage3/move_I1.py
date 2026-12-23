#!/usr/bin/env python3
"""Stage 3, task I1: the locals of finalStateWithUpdatesAndServerTime become the UpdateInterpreter struct.

Usage: python3 move_I1.py <repo root> [--dry-run]

Runs on the tree AFTER area S (seams 1, 2 and the SyncChannelRecovery extraction). It finds everything by
structure, never by line number:
  - the top-level `func finalStateWithUpdatesAndServerTime(`, its body by brace depth;
  - inside it, `for update in sortedUpdates(updates) {` whose only statement is `switch update {`;
  - the PROLOGUE (body lines before the loop) and the TAIL (body lines after the loop).

What it writes (UpdateInterpreter.swift only):
  - the function keeps its signature and its tail verbatim; its prologue and loop become
        var interpreter = UpdateInterpreter(accountPeerId:state:updatesDate:serverTime:)
        for update in sortedUpdates(updates) { interpreter.apply(update) }
        let updatedState = interpreter.updatedState            (only if the tail reads it)
        let <recovery> = interpreter.<recovery>                (only if the tail reads it)
  - a new `struct UpdateInterpreter` after the function: the four inputs the switch reads as `let`s, the
    prologue's three locals as stored properties, `enum TypingDraftText` verbatim, an `init` that runs the
    prologue's statements verbatim (re-indented) with exactly three declarations rewritten as member
    initialisations (`var updatedState = state` -> `self.updatedState = state`, `var <recovery> = ...` ->
    `self.<recovery> = ...`, `let currentTime = ...` -> `self.currentTime = ...`), and
    `mutating func apply(_ update: Api.Update)` holding the switch VERBATIM (same lines, same indentation).

Assumed post-S prologue (spec, section 2, seam 2): it declares exactly `var updatedState = state`, one
`var <name> = ChannelRecoveryRequests(...)` (or `var <name>: ChannelRecoveryRequests = ...`; `let` accepted
for a reference type), `let currentTime = ...` and `enum TypingDraftText {...}`; `channelsToPoll`,
`missingUpdatesFromChannels` and the local `requestChannelPoll` are gone. Anything else declared there stops
the script (nothing written) with the offending line.

Checks before writing: the structure above; the switch reads no function parameter other than accountPeerId,
state, updatesDate, serverTime and no prologue local other than the three members and TypingDraftText; no
closure inside the switch or the prologue reads a stored property (an escaping closure capturing `self` in a
mutating method or an init is a SIL error, invisible to `swiftc -parse`); no `continue` in the switch targets
the loop over the updates and no labelled break/continue exists; the tail reads no other prologue local and
does not mutate the two it reads; the multiset of non-blank lines (compared stripped) is identical before
and after once the listed generated lines and the three rewritten declarations are accounted for; the switch
and the tail occur verbatim and contiguously exactly once in the output.

Python 3 standard library only.
"""
import collections
import os
import re
import sys

TARGET = 'submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift'
FUNCTION = 'finalStateWithUpdatesAndServerTime'
RECOVERY_TYPE = 'ChannelRecoveryRequests'
LOOP_LINE = 'for update in sortedUpdates(updates) {'
SWITCH_LINE = 'switch update {'
# Function parameters the switch may read, and the member each becomes (same name, same type).
PARAMETER_MEMBERS = collections.OrderedDict([
    ('accountPeerId', 'PeerId'),
    ('state', 'AccountMutableState'),
    ('updatesDate', 'Int32?'),
    ('serverTime', 'Int32'),
])
# The other parameters stay with the function; the switch and the prologue must not read them.
FUNCTION_ONLY_PARAMETERS = ['postbox', 'network', 'updates', 'shouldPoll', 'missingUpdates', 'shouldResetChannels', 'asyncResetChannels']
DECL_RE = re.compile(r'^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|internal|static|final|lazy|indirect)\s+)*(var|let|func|enum|struct|class|typealias|actor|protocol)\s+(\w+)')
RECOVERY_RE = re.compile(r'^(var|let)\s+(\w+)\s*(:\s*' + RECOVERY_TYPE + r'\s*)?=\s*(.*)$')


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
    if re.search(r'^\s*(?:struct|class|enum|extension)\s+UpdateInterpreter\b', text, re.M):
        fail('UpdateInterpreter already declared (already applied?)')
    lines = text[:-1].split('\n')
    code = code_only(text)[:-1].split('\n')
    if len(code) != len(lines):
        fail('internal: code-only text changed the line count')
    before, after = depths(code)

    # The function.
    sig_rx = re.compile(r'^(?:(?:private|fileprivate|internal)\s+)?func\s+' + FUNCTION + r'\(')
    sigs = [k for k, l in enumerate(code) if sig_rx.match(l)]
    if len(sigs) != 1:
        fail('expected one top-level func {}, found {}'.format(FUNCTION, len(sigs)))
    func_line = sigs[0]
    if before[func_line] != 0 or after[func_line] != 1 or not code[func_line].rstrip().endswith('{'):
        fail('the signature of {} must be one line ending in its body brace (line {})'.format(FUNCTION, func_line + 1))
    signature = lines[func_line]
    for name, type_name in PARAMETER_MEMBERS.items():
        if not re.search(r'\b' + name + r':\s*' + re.escape(type_name) + r'\s*[,)]', signature):
            fail('signature lacks parameter {}: {}'.format(name, type_name))
    func_end = closing_line(func_line, after, code)

    # The loop and the switch.
    loops = [k for k in range(func_line + 1, func_end) if code[k].strip() == LOOP_LINE]
    if len(loops) != 1 or before[loops[0]] != 1:
        fail('expected one `{}` directly in the function body, found {}'.format(LOOP_LINE, len(loops)))
    loop_line = loops[0]
    loop_end = closing_line(loop_line, after, code)
    inner = [k for k in range(loop_line + 1, loop_end) if lines[k].strip() != '']
    if not inner or code[inner[0]].strip() != SWITCH_LINE:
        fail('the loop body must start with `{}`'.format(SWITCH_LINE))
    switch_line = inner[0]
    switch_end = closing_line(switch_line, after, code)
    if any(lines[k].strip() != '' for k in range(switch_end + 1, loop_end)):
        fail('the loop body holds more than the switch')
    if not lines[switch_line].startswith('        switch') or lines[switch_end] != '        }':
        fail('the switch is expected at 8 spaces (it keeps its indentation inside apply)')
    labels = [k for k in range(switch_line + 1, switch_end) if before[k] == 3 and re.match(r'^(case\s|default\s*:)', code[k].strip())]
    label_texts = [lines[k].strip() for k in labels]
    if len(set(label_texts)) != len(label_texts):
        fail('duplicate case labels in the switch')
    print('switch: {} case labels (default included), lines {}-{}'.format(len(labels), switch_line + 1, switch_end + 1))

    prologue = list(range(func_line + 1, loop_line))
    tail = list(range(loop_end + 1, func_end))

    # Prologue declarations.
    rewrites = {}  # line index -> new stripped text
    members = collections.OrderedDict()  # name -> (keyword, type)
    recovery_name = None
    recovery_keyword = None
    enum_range = None
    k = func_line + 1
    while k < loop_line:
        if before[k] != 1 or lines[k].strip() == '':
            k += 1
            continue
        stripped = code[k].strip()
        if stripped.startswith('@') and DECL_RE.match(stripped) is None:
            fail('attribute line in the prologue (a local function left by S?): line {}: {!r}'.format(k + 1, lines[k].strip()))
        m = DECL_RE.match(stripped)
        if not m:
            k += 1
            continue
        kind, name = m.group(1), m.group(2)
        if kind == 'var' and stripped == 'var updatedState = state':
            rewrites[k] = 'self.updatedState = state'
            members['updatedState'] = ('var', 'AccountMutableState')
        elif kind in ('var', 'let') and name == 'currentTime' and stripped.startswith('let currentTime ='):
            rewrites[k] = 'self.currentTime =' + lines[k].strip()[len('let currentTime ='):]
            members['currentTime'] = ('let', 'Int32')
        elif kind in ('var', 'let') and RECOVERY_RE.match(lines[k].strip()) and (RECOVERY_RE.match(lines[k].strip()).group(3) or RECOVERY_RE.match(lines[k].strip()).group(4).startswith(RECOVERY_TYPE + '(')):
            if recovery_name is not None:
                fail('two {} locals in the prologue'.format(RECOVERY_TYPE))
            rm = RECOVERY_RE.match(lines[k].strip())
            recovery_keyword, recovery_name = rm.group(1), rm.group(2)
            rewrites[k] = 'self.{} = {}'.format(recovery_name, rm.group(4))
            members[recovery_name] = (recovery_keyword, RECOVERY_TYPE)
        elif kind == 'enum' and name == 'TypingDraftText':
            if after[k] != 2:
                fail('enum TypingDraftText is expected to open a block on its line')
            enum_end = closing_line(k, after, code)
            enum_range = (k, enum_end)
            k = enum_end + 1
            continue
        else:
            fail('unexpected declaration in the prologue (not one of the assumed post-S locals): line {}: {!r}'.format(k + 1, lines[k].strip()))
        k += 1
    for required in ('updatedState', 'currentTime'):
        if required not in members:
            fail('prologue lacks the local {}'.format(required))
    if recovery_name is None:
        fail('prologue declares no {} local (area S not applied?)'.format(RECOVERY_TYPE))
    if enum_range is None:
        fail('prologue lacks enum TypingDraftText')
    print('prologue: members updatedState, {} ({} {}), currentTime; enum TypingDraftText lines {}-{}'.format(recovery_name, recovery_keyword, RECOVERY_TYPE, enum_range[0] + 1, enum_range[1] + 1))

    member_names = list(PARAMETER_MEMBERS) + ['currentTime', 'updatedState', recovery_name]
    prologue_locals = ['updatedState', recovery_name, 'currentTime', 'TypingDraftText']

    # What the switch reads.
    switch_code = code[switch_line:switch_end + 1]
    bad = references(switch_code, FUNCTION_ONLY_PARAMETERS)
    if bad:
        fail('the switch reads function-only parameters: {}'.format({n: [switch_line + h + 1 for h in hs] for n, hs in bad.items()}))
    captured = closure_member_reads(switch_code, member_names)
    if captured:
        fail('closures in the switch read stored properties (escaping capture of mutating self): {}'.format([(switch_line + h + 1, n) for h, n in captured]))
    for k2, keyword, stack in control_transfers(switch_code):
        # stack[0] is the switch itself; a `continue` with no loop above the switch targeted the update loop.
        if keyword == 'continue' and 'loop' not in stack and 'closure' not in stack:
            fail('`continue` at line {} targets the loop over the updates'.format(switch_line + k2 + 1))

    # What the prologue reads.
    statement_lines = [k for k in prologue if not (enum_range[0] <= k <= enum_range[1])]
    bad = references([code[k] for k in statement_lines], FUNCTION_ONLY_PARAMETERS)
    if bad:
        fail('the prologue reads function-only parameters: {}'.format(list(bad)))
    captured = closure_member_reads([code[k] for k in statement_lines], member_names)
    if captured:
        fail('closures in the prologue read stored properties: {}'.format(captured))

    # What the tail reads.
    tail_code = [code[k] for k in tail]
    tail_refs = references(tail_code, prologue_locals)
    for name in tail_refs:
        if name not in ('updatedState', recovery_name):
            fail('the tail reads the prologue local {}, which moves into the struct'.format(name))
    bindings = []
    for name in ('updatedState', recovery_name):
        if name in tail_refs:
            mutated = any(re.search(r'&' + re.escape(name) + r'(?!\w)|(?<![\w.$])' + re.escape(name) + r'\s*=(?!=)', l) for l in tail_code)
            bindings.append(('var' if mutated else 'let', name))
    print('tail: lines {}-{}, binds {}'.format(tail[0] + 1 if tail else '-', tail[-1] + 1 if tail else '-', bindings))

    # Build the new function.
    generated = []  # generated lines, for the multiset accounting

    def gen(line):
        generated.append(line)
        return line

    new_function = [signature]
    new_function.append(gen('    var interpreter = UpdateInterpreter({})'.format(', '.join('{0}: {0}'.format(n) for n in PARAMETER_MEMBERS))))
    new_function.append(gen('    ' + LOOP_LINE))
    new_function.append(gen('        interpreter.apply(update)'))
    new_function.append(gen('    }'))
    for keyword, name in bindings:
        new_function.append(gen('    {} {} = interpreter.{}'.format(keyword, name, name)))
    new_function.extend(lines[k] for k in tail)
    new_function.append(lines[func_end])

    # Build the struct.
    init_body = []
    for k in statement_lines:
        line = lines[k]
        if k in rewrites:
            indent = line[:len(line) - len(line.lstrip())]
            line = indent + rewrites[k]
        init_body.append('    ' + line if line.strip() else line)
    while init_body and init_body[0].strip() == '':
        init_body.pop(0)
    while init_body and init_body[-1].strip() == '':
        init_body.pop()
    collapsed = []
    for line in init_body:
        if line.strip() == '' and collapsed and collapsed[-1].strip() == '':
            continue
        collapsed.append(line)
    init_body = collapsed

    recovery_member = '    {} {}: {}'.format(recovery_keyword, recovery_name, RECOVERY_TYPE)
    struct = []
    struct += [gen(l) for l in [
        '/// One batch of updates (a pushed batch, or the other updates of a difference) interpreted into',
        '/// `updatedState` and `{}`, one update at a time, in `sortedUpdates` order. Its stored'.format(recovery_name),
        '/// properties were the locals of `finalStateWithUpdatesAndServerTime`, which builds one, applies every',
        '/// update and hands the two results on. Synchronous: no signal, no queue.',
        'struct UpdateInterpreter {',
        '    let accountPeerId: PeerId',
        '    /// The state the batch started from. `updateChannelTooLong` decides whether to skip by this',
        "    /// state's channel pts, not by `updatedState`'s, which earlier updates of the batch may have advanced.",
        '    let state: AccountMutableState',
        "    /// The date of the pushed batch's first dated group; nil when no group has one, and for a difference.",
        '    let updatesDate: Int32?',
        '    let serverTime: Int32',
        '    /// Taken once, before the first update.',
        '    let currentTime: Int32',
        '    var updatedState: AccountMutableState',
        recovery_member,
    ]]
    struct.append('')
    struct += lines[enum_range[0]:enum_range[1] + 1]
    struct.append('')
    struct.append(gen('    init({}) {{'.format(', '.join('{}: {}'.format(n, t) for n, t in PARAMETER_MEMBERS.items()))))
    for name in PARAMETER_MEMBERS:
        struct.append(gen('        self.{0} = {0}'.format(name)))
    struct.append('')
    struct += init_body
    struct.append(gen('    }'))
    struct.append('')
    struct += [gen(l) for l in [
        '    /// Interprets one update. This is the switch that was the update loop of',
        '    /// `finalStateWithUpdatesAndServerTime`, case for case; `default` ignores the updates not handled here.',
        '    mutating func apply(_ update: Api.Update) {',
    ]]
    struct += lines[switch_line:switch_end + 1]
    struct.append(gen('    }'))
    struct.append(gen('}'))

    new_lines = lines[:func_line] + new_function + [''] + struct + lines[func_end + 1:]
    new_text = '\n'.join(new_lines) + '\n'

    # Verification 1: multiset of significant (stripped) lines.
    old_sig = collections.Counter(significant(lines))
    new_sig = collections.Counter(significant(new_lines))
    removed = collections.Counter(significant([lines[k] for k in rewrites] + [lines[loop_line], lines[loop_end]]))
    added = collections.Counter(significant(generated + [l.strip() for l in rewrites.values()]))
    if old_sig - removed != new_sig - added or removed - old_sig or added - new_sig:
        missing = (old_sig - removed) - (new_sig - added)
        extra = (new_sig - added) - (old_sig - removed)
        fail('line multisets differ: missing {} extra {}'.format(list(missing.items())[:3], list(extra.items())[:3]))
    # Verification 2: the switch, the enum and the tail occur verbatim, contiguously, once.
    for what, block in (('switch', lines[switch_line:switch_end + 1]), ('enum', lines[enum_range[0]:enum_range[1] + 1]), ('tail', [lines[k] for k in tail])):
        if not block:
            continue
        count = new_text.count('\n'.join(block) + '\n')
        if count != 1:
            fail('{} block occurs {} times in the output'.format(what, count))
    # Verification 3: the new file's braces balance, and apply's switch has the same labels in the same order
    # (struct 1 + apply 2 + switch 3 = the depth the labels had under function 1 + loop 2 + switch 3).
    new_code = code_only(new_text)[:-1].split('\n')
    new_before, new_after = depths(new_code)
    applies = [k for k, c in enumerate(new_code) if c.strip() == 'mutating func apply(_ update: Api.Update) {']
    if len(applies) != 1:
        fail('expected one apply(_:) in the output')
    new_switch = applies[0] + 1
    new_switch_end = closing_line(new_switch, new_after, new_code)
    new_label_texts = [new_lines[k].strip() for k in range(new_switch + 1, new_switch_end) if new_before[k] == 3 and re.match(r'^(case\s|default\s*:)', new_code[k].strip())]
    if new_label_texts != label_texts:
        fail('case labels changed order or count')

    print('verified: {} significant lines before, {} after ({} generated, {} rewritten declarations)'.format(
        sum(old_sig.values()), sum(new_sig.values()), sum(collections.Counter(significant(generated)).values()), len(rewrites)))
    print('init body:')
    for line in init_body:
        print('  | ' + line)
    if dry_run:
        print('dry run: nothing written')
        return
    with open(path, 'w', encoding='utf-8') as f:
        f.write(new_text)
    print('wrote {}'.format(TARGET))


if __name__ == '__main__':
    main()
