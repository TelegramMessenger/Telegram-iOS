#!/usr/bin/env python3
"""Stage 5, task P1: ReplayPrepass.prepare holds what replayFinalState does before its first operation.

Usage: python3 move_P1.py <repo root> [--dry-run]

Runs on the tree after V1 (design section 1.1: the body of `replayFinalState` starts with V1's verify `if`). It
finds everything by structure and by exact text, never by line number:
  - the top-level `func replayFinalState(` in StateReplay.swift, its body by brace depth;
  - the verify statement: the body's first statement, an `if` whose first stripped line starts with
    `if policy.verifiesTransaction` and whose block's last statement is `return nil` (design 5.3); copied as text;
  - the content loop `for operation in optimizedOperations(finalState.state.operations) {` (once, at depth 1);
  - the PROLOGUE region: the body lines between the verify statement and the content loop;
  - in it, the 14 statements of STATEMENTS (design 2/P1), each by its exact stripped first line, each once at the
    function's depth 1, in this order, each taken whole to its closing brace.

What it writes:
  - StateReplayPrepass.swift (new): StateReplay.swift's import block, '', then `struct ReplayPrepass` (design 1.3)
    whose `static func prepare(transaction:finalState:)` holds the 14 statements verbatim, re-indented from 4 to 8,
    separated by one '' where any line stood between them in the function and by nothing where they were adjacent,
    then '' and the generated `return ReplayPrepass(...)`;
  - StateReplay.swift: the function's body becomes the verify statement, '', the eight lines of BINDINGS (the
    prepass call and its seven bindings), '', every prologue line that did not move, in order (each run of blank
    lines collapsed to one '', leading and trailing blanks dropped), '', and the content loop and everything after
    it, untouched. Every whitespace-only line the script writes is ''.

Checks before anything is written: the structure above; each of the 14 first lines occurs exactly once at depth 1
in the function, inside the prologue, in this order; what remains of the prologue is declarations only (single-line
`var`/`let` with a pure initial value, `enum`/`struct`/`final class`/`func` blocks) and reads no `transaction`, so no
statement with a side effect is left behind; the moved statements declare exactly the nine names of MOVED_DECLARATIONS and read
no function-local name (parameter, or name declared at the function's depth 1) other than those and the parameters
`transaction` and `finalState`; the new function no longer reads `wasOperationScheduledMessageIds` or
`addedOperationIncomingMessageIds`; each of the seven bindings is read after it, the two `var`s are written and the
five `let`s are not; the multiset of non-blank lines, compared stripped, of the old function equals that of the new
function plus the new file minus the generated lines; every moved statement occurs verbatim (re-indented) and
contiguously in the new file, once; both files' braces balance; StateReplayPrepass.swift does not exist yet. A
second run is refused (the function already calls `ReplayPrepass.prepare(`).

Python 3 standard library only.
"""
import collections
import os
import re
import sys

TARGET = 'submodules/TelegramCore/Sources/State/Sync/StateReplay.swift'
NEW_FILE = 'submodules/TelegramCore/Sources/State/Sync/StateReplayPrepass.swift'
FUNCTION_LINE = 'func replayFinalState('
LOOP_LINE = 'for operation in optimizedOperations(finalState.state.operations) {'
VERIFY_PREFIX = 'if policy.verifiesTransaction'
ALLOWED_PARAMETERS = ['transaction', 'finalState']

# The 14 statements, by exact stripped first line, in the order they move (design 2/P1).
STATEMENTS = [
    'var peerActivityTimestamps: [PeerId: Int32] = [:]',
    'var holesFromPreviousStateMessageIds: [MessageId] = []',
    'for (id, story) in finalState.state.preCachedStories {',
    'for (peerId, namespaces) in finalState.state.namespacesWithHolesFromPreviousState {',
    'var wasOperationScheduledMessageIds: [MessageId] = []',
    'var readInboxCloudMessageIds: [PeerId: Int32] = [:]',
    'var addedOperationIncomingMessageIds: [MessageId] = []',
    'var addedConferenceInvitationMessagesIds: [MessageId] = []',
    'for operation in finalState.state.operations {',
    'var wasScheduledMessageIds:[MessageId] = []',
    'var addedIncomingMessageIds: [MessageId] = []',
    'if !wasOperationScheduledMessageIds.isEmpty {',
    'if !addedOperationIncomingMessageIds.isEmpty {',
    'let mappedWalletMessageIds = applyWalletTransferMessageIds(transaction: transaction, mappings: finalState.state.updatedOutgoingUniqueMessageIds)',
]
# Every name the moved statements declare at the function's depth 1.
MOVED_DECLARATIONS = [
    'peerActivityTimestamps', 'holesFromPreviousStateMessageIds', 'wasOperationScheduledMessageIds',
    'readInboxCloudMessageIds', 'addedOperationIncomingMessageIds', 'addedConferenceInvitationMessagesIds',
    'wasScheduledMessageIds', 'addedIncomingMessageIds', 'mappedWalletMessageIds',
]
# The two the function no longer reads after the move (only `prepare` uses them).
PREPARE_ONLY = ['wasOperationScheduledMessageIds', 'addedOperationIncomingMessageIds']
# (name, type, binding keyword in the function, `///` line in the struct): design 1.3, in declaration order.
FIELDS = [
    ('peerActivityTimestamps', '[PeerId: Int32]', 'var', [
        'The latest message time of each author of an incoming, non-automatic message added at the top of its history.']),
    ('holesFromPreviousStateMessageIds', '[MessageId]', 'let', [
        'Where each previous-state hole starts: one above the channel\'s `synchronizedUntilMessageId` (cloud namespace)',
        'or else above the stored top message, 1 when there is neither. Read after the pre-cached stories are stored.']),
    ('readInboxCloudMessageIds', '[PeerId: Int32]', 'let', [
        'Each peer\'s highest cloud read-inbox id over the `.ReadInbox`, `.ResetIncomingReadState` and `.ResetReadState`.']),
    ('addedConferenceInvitationMessagesIds', '[MessageId]', 'let', [
        'The incoming private-chat messages added at the top of their history that carry a conference-call invitation.']),
    ('wasScheduledMessageIds', '[MessageId]', 'let', [
        'The scheduled messages, now sent, added at the top of their history and not stored before the replay.']),
    ('addedIncomingMessageIds', '[MessageId]', 'var', [
        'The incoming messages added at the top of their history and not stored before the replay.']),
    ('mappedWalletMessageIds', '[MessageId]', 'let', [
        'The pending wallet transfers whose message id the final state\'s outgoing ids resolve.']),
]
STRUCT_DOC = [
    '/// What `replayFinalState` reads, and writes, before it applies any operation of a final state (`prepare`), in this',
    '/// order: it stores the pre-cached stories, reads where each previous-state hole starts, scans the final state\'s',
    '/// operations (as built, not batched) for the incoming messages, the read maxima and the conference invitations, asks',
    '/// Postbox which of the incoming and was-scheduled messages are not stored yet, and resolves the pending wallet',
    '/// transfers the final state\'s outgoing ids map. `ReplayContext` starts from these values.',
]
STRUCT_LINE = 'struct ReplayPrepass {'
PREPARE_LINE = '    static func prepare(transaction: Transaction, finalState: AccountFinalState) -> ReplayPrepass {'
PREPARE_CALL = 'let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: finalState)'
EXPECTED_IMPORTS = [
    'import Foundation', 'import Postbox', 'import SwiftSignalKit', 'internal import TelegramApi', 'import MtProtoKit',
    'import EncryptionProvider',
]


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
DECL_RE = re.compile(r'^(var|let)\s+(\w+)')
BLOCK_DECL_RE = re.compile(r'^(enum|struct|final class|func)\s+(\w+)')


def pure_declaration(stripped):
    """A single-line `var`/`let` whose initial value is pure: `[]`, `[:]`, `false`, `Set<T>()`, or none for an
    optional `var`. Every declaration left in the prologue must be one (it moves to the context in C1)."""
    m = re.match(r'^(var|let)\s+(\w+)\s*(?::\s*([^=]+?))?\s*(?:=\s*(.+))?$', stripped)
    if not m:
        return False
    type_text, initial = m.group(3), m.group(4)
    if initial is None:
        return m.group(1) == 'var' and type_text is not None and type_text.strip().endswith('?')
    return initial in ('[]', '[:]', 'false') or re.match(r'^Set<[\w.]+>\(\)$', initial) is not None


def significant(lines):
    return [l.strip() for l in lines if l.strip() != '']


def blank_out(line):
    return '' if line.strip() == '' else line


def find_function(lines, code, before, after):
    """(function line, body-open line, body-close line) of the top-level replayFinalState."""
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
    close = closing_line(open_line, after, code)
    return start, open_line, close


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
    """(first, last) line of the verify `if` (design 5.3)."""
    first = next((k for k in body if lines[k].strip() != ''), None)
    if first is None or not lines[first].strip().startswith(VERIFY_PREFIX) or before[first] != 1 or after[first] != 2:
        fail('the first statement of replayFinalState is not an `{} ... {{` block (run V1 first)'.format(VERIFY_PREFIX))
    last = closing_line(first, after, code)
    inner = [k for k in range(first + 1, last) if lines[k].strip() != '']
    if not inner or lines[inner[-1]].strip() != 'return nil' or before[inner[-1]] != 2:
        fail('the verify block does not end with `return nil` (run V1 first: design 1.1)')
    return first, last


def writes(code_lines, name):
    """Lines that write `name`: assignment, compound assignment, subscript assignment, inout or a mutating call."""
    rx = re.compile(r'(?<![\w.$])' + re.escape(name) + r'(?:\s*\[[^\]]*\])?\s*(?:=(?!=)|\+=|-=)'
                    r'|&' + re.escape(name) + r'(?!\w)'
                    r'|(?<![\w.$])' + re.escape(name) + r'\.(?:append|insert|remove|removeAll|removeFirst|removeLast|formUnion|updateValue)\(')
    return [k for k, line in enumerate(code_lines) if rx.search(line)]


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
    before, after = depths(code, TARGET)

    start, open_line, close = find_function(lines, code, before, after)
    body = list(range(open_line + 1, close))
    if any('ReplayPrepass.prepare(' in code[k] for k in body):
        fail('replayFinalState already calls ReplayPrepass.prepare( (P1 already applied?)')
    if os.path.exists(os.path.join(root, NEW_FILE)):
        fail('{} already exists'.format(NEW_FILE))
    params = parameters(lines, start, open_line)
    for name in ALLOWED_PARAMETERS:
        if name not in params:
            fail('replayFinalState has no parameter {}'.format(name))

    verify_first, verify_last = verify_statement(lines, code, before, after, body)
    loops = [k for k in body if before[k] == 1 and lines[k].strip() == LOOP_LINE]
    if len(loops) != 1:
        fail('expected one `{}` at depth 1 in replayFinalState (found {})'.format(LOOP_LINE, len(loops)))
    loop = loops[0]
    region = list(range(verify_last + 1, loop))

    # The 14 statements, each whole, in order, inside the prologue.
    spans = []
    for first_line in STATEMENTS:
        hits = [k for k in body if before[k] == 1 and lines[k].strip() == first_line]
        if len(hits) != 1:
            fail('expected `{}` once at depth 1 in replayFinalState (found {})'.format(first_line, len(hits)))
        k = hits[0]
        if k not in region:
            fail('`{}` is not in the prologue (between the verify statement and the content loop)'.format(first_line))
        if after[k] == 1:
            end = k
        elif after[k] == 2:
            end = closing_line(k, after, code)
        else:
            fail('`{}` does not open at most one block'.format(first_line))
        spans.append((k, end))
    for (a0, a1), (b0, b1) in zip(spans, spans[1:]):
        if not a1 < b0:
            fail('the statements are not in the expected order or overlap: lines {}-{} and {}-{}'.format(a0 + 1, a1 + 1, b0 + 1, b1 + 1))
    moved = set()
    for a, b in spans:
        moved.update(range(a, b + 1))

    # What the moved statements declare at depth 1.
    declared = []
    for a, b in spans:
        for k in range(a, b + 1):
            if before[k] == 1:
                m = DECL_RE.match(code[k].strip())
                if m:
                    declared.append(m.group(2))
    if declared != MOVED_DECLARATIONS:
        fail('the moved statements declare {} (expected {})'.format(declared, MOVED_DECLARATIONS))

    # What remains of the prologue: declarations only, and no transaction access.
    remaining = [k for k in region if k not in moved]
    remaining_names = []
    remaining_nonblank = [k for k in remaining if lines[k].strip() != '']
    i = 0
    while i < len(remaining_nonblank):
        k = remaining_nonblank[i]
        stripped = code[k].strip()
        if before[k] != 1:
            fail('prologue line {} is not at depth 1: {!r}'.format(k + 1, lines[k]))
        m = DECL_RE.match(stripped)
        mb = BLOCK_DECL_RE.match(stripped)
        if m and after[k] == 1:
            if m.group(2) == '_' or not pure_declaration(stripped):
                fail('after the move, the prologue would keep a line that is not a pure declaration: line {}: {!r}'.format(k + 1, lines[k]))
            remaining_names.append(m.group(2))
            i += 1
            continue
        if mb and after[k] == 2:
            end = closing_line(k, after, code)
            block = list(range(k, end + 1))
            if any(j not in remaining for j in block):
                fail('the declaration block at line {} is not contiguous after the move'.format(k + 1))
            remaining_names.append(mb.group(2))
            while i < len(remaining_nonblank) and remaining_nonblank[i] <= end:
                i += 1
            continue
        fail('after the move, the prologue would keep a statement that is not a declaration: line {}: {!r}'.format(k + 1, lines[k]))
    tx = identifier_re('transaction')
    for k in remaining:
        if tx.search(code[k]):
            fail('the prologue left behind reads `transaction`: line {}: {!r}'.format(k + 1, lines[k]))

    # The moved statements read no function-local name other than their own and transaction, finalState.
    function_locals = set(params)
    for k in body:
        if before[k] == 1:
            m = DECL_RE.match(code[k].strip()) or BLOCK_DECL_RE.match(code[k].strip())
            if m and m.group(2) != '_':
                function_locals.add(m.group(2))
    forbidden = function_locals - set(MOVED_DECLARATIONS) - set(ALLOWED_PARAMETERS)
    for a, b in spans:
        for k in range(a, b + 1):
            for m in IDENTIFIER_RE.finditer(code[k]):
                if m.group(1) in forbidden:
                    fail('moved line {} reads the function-local name `{}`: {!r}'.format(k + 1, m.group(1), lines[k]))

    # The new function body.
    indent = '    '
    bindings = [indent + PREPARE_CALL]
    for name, _, keyword, _ in FIELDS:
        bindings.append('{}{} {} = prepass.{}'.format(indent, keyword, name, name))
    kept = []
    for k in remaining:
        line = blank_out(lines[k])
        if line == '' and (not kept or kept[-1] == ''):
            continue
        kept.append(line)
    while kept and kept[-1] == '':
        kept.pop()
    if not kept:
        fail('nothing remains of the prologue (unexpected)')
    new_lines = (lines[:verify_last + 1] + [''] + bindings + [''] + kept + [''] + lines[loop:])
    new_text = '\n'.join(new_lines) + '\n'

    # The new file.
    imports = []
    for line in lines:
        if line.strip() == '':
            break
        imports.append(line)
    if imports != EXPECTED_IMPORTS:
        fail('StateReplay.swift\'s import block is {} (expected {})'.format(imports, EXPECTED_IMPORTS))
    prepare_body = []
    for index, (a, b) in enumerate(spans):
        if index > 0 and spans[index - 1][1] + 1 < a:
            prepare_body.append('')
        for k in range(a, b + 1):
            line = lines[k]
            if line.strip() == '':
                prepare_body.append('')
            elif not line.startswith(indent):
                fail('moved line {} is not indented by at least 4 spaces: {!r}'.format(k + 1, line))
            else:
                prepare_body.append(indent + line)
    field_lines = []
    for name, type_text, _, doc in FIELDS:
        field_lines += ['    /// ' + d for d in doc]
        field_lines.append('    let {}: {}'.format(name, type_text))
    return_line = '        return ReplayPrepass({})'.format(', '.join('{0}: {0}'.format(f[0]) for f in FIELDS))
    file_lines = (imports + [''] + STRUCT_DOC + [STRUCT_LINE] + field_lines + [''] + [PREPARE_LINE] + prepare_body
                  + [''] + [return_line, '    }', '}'])
    file_text = '\n'.join(file_lines) + '\n'
    generated_file = imports + STRUCT_DOC + [STRUCT_LINE] + field_lines + [PREPARE_LINE, return_line, '    }', '}']

    # Checks on the output.
    new_code = code_only(new_text)[:-1].split('\n')
    nb, na = depths(new_code, TARGET + ' (new)')
    file_code = code_only(file_text)[:-1].split('\n')
    depths(file_code, NEW_FILE)
    n_start, n_open, n_close = find_function(new_lines, new_code, nb, na)
    n_body = list(range(n_open + 1, n_close))
    n_vf, n_vl = verify_statement(new_lines, new_code, nb, na, n_body)
    if new_lines[n_vf:n_vl + 1] != lines[verify_first:verify_last + 1]:
        fail('the verify statement changed')
    if new_lines[n_vl + 1:n_vl + 2 + len(bindings) + 1] != [''] + bindings + ['']:
        fail('the bindings are not right after the verify statement')
    for name in PREPARE_ONLY:
        rx = identifier_re(name)
        if any(rx.search(new_code[k]) for k in n_body):
            fail('the new function still reads {}'.format(name))
    binding_end = n_vl + 1 + len(bindings)
    after_bindings = new_code[binding_end + 1:n_close]
    for name, _, keyword, _ in FIELDS:
        rx = identifier_re(name)
        if any(rx.search(new_code[k]) for k in range(n_open + 1, n_vl + 1)):
            fail('the verify statement reads {}'.format(name))
        if not any(rx.search(line) for line in after_bindings):
            fail('the binding {} would be unused'.format(name))
        w = writes(after_bindings, name)
        if keyword == 'var' and not w:
            fail('the `var` binding {} is never written (a warning, so an error)'.format(name))
        if keyword == 'let' and w:
            fail('the `let` binding {} is written at line(s) {}'.format(name, [binding_end + 2 + j for j in w]))
    old_sig = significant(lines[start:close + 1])
    new_sig = significant(new_lines[n_start:n_close + 1])
    generated_function = significant(bindings)
    lhs = collections.Counter(old_sig)
    rhs = collections.Counter(new_sig) + collections.Counter(significant(file_lines))
    rhs.subtract(collections.Counter(generated_function))
    rhs.subtract(collections.Counter(significant(generated_file)))
    rhs = +rhs
    if lhs != rhs:
        missing = lhs - rhs
        extra = rhs - lhs
        fail('the multiset of significant lines changed: missing {} extra {}'.format(list(missing)[:5], list(extra)[:5]))
    for a, b in spans:
        block = [indent + l if l.strip() != '' else '' for l in lines[a:b + 1]]
        occurrences = sum(1 for j in range(len(file_lines) - len(block) + 1) if file_lines[j:j + len(block)] == block)
        if occurrences != 1:
            fail('the statement at line {} occurs {} times in the new file'.format(a + 1, occurrences))
    if new_lines[n_close + 1:] != lines[close + 1:]:
        fail('the text after replayFinalState changed')
    if new_lines[:verify_last + 1] != lines[:verify_last + 1]:
        fail('the text before the prologue changed')

    moved_significant = sum(len(significant(lines[a:b + 1])) for a, b in spans)
    print('verified: 14 statements ({} significant lines) moved into ReplayPrepass.prepare in their order, '
          'what remains of the prologue is {} declarations, 7 bindings'.format(moved_significant, len(remaining_names)))
    for index, (a, b) in enumerate(spans):
        print('  {:>2}. lines {}-{}: {}'.format(index + 1, a + 1, b + 1, lines[a].strip()[:90]))
    print('  kept in the prologue: {}'.format(', '.join(remaining_names)))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(path, 'w', encoding='utf-8') as f:
        f.write(new_text)
    with open(os.path.join(root, NEW_FILE), 'w', encoding='utf-8') as f:
        f.write(file_text)
    print('OK: wrote {} and {}'.format(TARGET, NEW_FILE))


if __name__ == '__main__':
    main()
