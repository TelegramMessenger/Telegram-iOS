#!/usr/bin/env python3
"""Shared reader for stage 4's N tasks (move_N1.py, move_N2.py): finds, by structure only (brace depth and
declaration shapes, never line numbers), `AccountStateManager.Impl`, its `startFirstOperation()`, the operation
switch in it, every case label with its bindings, every case body, the switch's prologue, the operation enum
(wherever the earlier tasks put it) and the declarations of Impl's members. It writes nothing.

Python 3 standard library only. Not run on its own.
"""
import collections
import os
import re
import sys

TARGET = 'submodules/TelegramCore/Sources/State/AccountStateManager.swift'
STATE_DIR = 'submodules/TelegramCore/Sources/State'

ACCESS = ('public', 'internal', 'fileprivate', 'private', 'package', 'open')
DECL_MODIFIERS = ACCESS + ('final', 'override', 'lazy', 'weak', 'unowned', 'static', 'class', 'required',
                           'convenience', 'dynamic', '@objc', 'mutating', 'nonmutating', 'indirect')
DECL_RE = re.compile(r'^((?:(?:' + '|'.join(re.escape(m) for m in DECL_MODIFIERS) +
                     r')(?:\(set\))?\s+)*)(let|var|func|class|struct|enum|typealias|protocol|init)\b\s*(\w*)')
COMMENT_RE = re.compile(r'^\s*//')


def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


def code_only(text):
    """`text` with comments and string-literal contents replaced by spaces, newlines kept, so braces, parentheses
    and identifiers can be scanned by position. Handles `//`, nested `/* */`, "..." with escapes and \\( )
    interpolation (whose contents stay code), #"..."# raw strings and \"\"\" multi-line literals."""
    out = list(text)
    n = len(text)
    i = 0
    # Stack entries: ['code', paren_depth, is_interpolation] / ['string', hashes, multiline] / ['block', nesting].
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
            m = re.match(r'(#*)"""', text[i:i + 16])
            if m:
                hashes = len(m.group(1))
                stack.append(['string', hashes, True])
                i += hashes + 3
                continue
            m = re.match(r'(#+)"', text[i:i + 12])
            if m:
                hashes = len(m.group(1))
                stack.append(['string', hashes, False])
                i += hashes + 1
                continue
            if c == '"':
                stack.append(['string', 0, False])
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
            hashes, multiline = top[1], top[2]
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
            closing = '"""' if multiline else '"'
            if text.startswith(closing, i) and text[i + len(closing):i + len(closing) + hashes] == '#' * hashes:
                stack.pop()
                i += len(closing) + hashes
                continue
            if c == '\n' and not multiline:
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
    """The line closing the block opened on `start`: the first later line whose depth after is one less. It must
    be a bare `}`."""
    target = depth_after[start] - 1
    for j in range(start + 1, len(code_lines)):
        if depth_after[j] == target:
            if code_lines[j].strip() != '}':
                fail('block opened at line {} closes on a line that is not a bare brace: line {}'.format(start + 1, j + 1))
            return j
    fail('no closing brace for line {}'.format(start + 1))


def identifier_re(name):
    return re.compile(r'(?<![\w.$])' + re.escape(name) + r'(?!\w)')


def split_top_level(text, sep=','):
    """Splits on `sep` outside (), [], <> and {}. The `>` of a function arrow `->` is not a bracket."""
    parts, depth, current = [], 0, ''
    for index, ch in enumerate(text):
        if ch in '([{<':
            depth += 1
        elif ch in ')]}' or (ch == '>' and (index == 0 or text[index - 1] != '-')):
            depth -= 1
        if ch == sep and depth == 0:
            parts.append(current)
            current = ''
        else:
            current += ch
    parts.append(current)
    return [p.strip() for p in parts]


def is_function_type(type_text):
    """True when `type_text` is a function type at its top level (`() -> Void`), so a parameter of that type that a
    body stores must be `@escaping`. `(() -> Void)?` and `[(Int32, (X) -> Void)]` are not."""
    depth = 0
    i = 0
    while i < len(type_text):
        ch = type_text[i]
        if ch in '([<':
            depth += 1
        elif ch in ')]':
            depth -= 1
        elif ch == '>' and (i == 0 or type_text[i - 1] != '-'):
            depth -= 1
        elif ch == '-' and type_text[i:i + 2] == '->' and depth == 0:
            return True
        i += 1
    return False


def strip_access(prefix):
    """The declaration modifiers in `prefix`, as a list of words."""
    return prefix.split()


def parse_label(label_text):
    """`case let .a(_, x):` -> (['a'], [(x, 1, None)]); `case .a(let x, _):` -> same shape; `case .a, .b:` ->
    (['a', 'b'], []). Each binding is (name, position, payload label or None). Unsupported shapes stop."""
    m = re.match(r'^case\s+(let\s+)?(.*):$', label_text)
    if not m:
        fail('unsupported case label {!r}'.format(label_text))
    global_let = bool(m.group(1))
    patterns = split_top_level(m.group(2))
    if any(' where ' in p for p in patterns):
        fail('`where` in a case label is not supported: {!r}'.format(label_text))
    names, bindings = [], []
    for pattern in patterns:
        pm = re.match(r'^\.(\w+)(?:\((.*)\))?$', pattern)
        if not pm:
            fail('unsupported pattern {!r} in {!r}'.format(pattern, label_text))
        names.append(pm.group(1))
        if pm.group(2) is None:
            continue
        for position, element in enumerate(split_top_level(pm.group(2))):
            payload_label = None
            em = re.match(r'^(\w+)\s*:\s*(.*)$', element)
            if em and em.group(1) not in ('let', 'var'):
                payload_label, element = em.group(1), em.group(2).strip()
            if element == '_':
                continue
            if element.startswith('var '):
                fail('`var` binding in {!r}'.format(label_text))
            if element.startswith('let '):
                if global_let:
                    fail('nested `let` under a global `let` in {!r}'.format(label_text))
                name = element[4:].strip()
            elif global_let:
                name = element
            else:
                fail('expression pattern {!r} in {!r} is not supported'.format(element, label_text))
            if not re.match(r'^\w+$', name):
                fail('unsupported binding {!r} in {!r}'.format(name, label_text))
            bindings.append((name, position, payload_label))
    if len(names) > 1 and bindings:
        fail('a label with several patterns that binds values is not supported: {!r}'.format(label_text))
    return names, bindings


def read(root, rel):
    path = os.path.join(root, rel)
    if not os.path.exists(path):
        fail('{} does not exist'.format(rel))
    with open(path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('{} does not end with a newline'.format(rel))
    return text


def parse(root):
    """Everything the N tasks need from AccountStateManager.swift, as a dict."""
    return parse_text(read(root, TARGET))


def parse_text(text):
    """`parse` over the text of AccountStateManager.swift."""
    lines = text[:-1].split('\n')
    code = code_only(text)[:-1].split('\n')
    before, after = depths(code)
    p = dict(text=text, lines=lines, code=code, before=before, after=after)

    impls = [k for k, c in enumerate(code) if before[k] == 1 and
             re.match(r'^(?:(?:private|fileprivate|internal)\s+)?final\s+class\s+Impl\s*\{$', c.strip())]
    if len(impls) != 1:
        fail('expected one `final class Impl {` directly inside AccountStateManager, found {}'.format(len(impls)))
    impl_line = impls[0]
    impl_end = closing_line(impl_line, after, code)
    p.update(impl_line=impl_line, impl_end=impl_end)
    member_depth = after[impl_line]

    sfo = [k for k in range(impl_line + 1, impl_end) if before[k] == member_depth and
           re.match(r'^(?:(?:private|fileprivate|internal)\s+)?func\s+startFirstOperation\(\)\s*\{$', code[k].strip())]
    if len(sfo) != 1:
        fail('expected one `func startFirstOperation() {` in Impl, found {}'.format(len(sfo)))
    sfo_line = sfo[0]
    sfo_end = closing_line(sfo_line, after, code)
    body_depth = after[sfo_line]
    switches = [k for k in range(sfo_line + 1, sfo_end) if before[k] == body_depth and re.match(r'^switch\s.*\{$', code[k].strip())]
    if len(switches) != 1:
        fail('expected one top-level `switch … {` in startFirstOperation, found {}'.format(len(switches)))
    switch_line = switches[0]
    switch_end = closing_line(switch_line, after, code)
    if any(lines[k].strip() != '' for k in range(switch_end + 1, sfo_end)):
        fail('startFirstOperation has statements after its switch')
    subject = re.match(r'^switch\s+(.*?)\s*\{$', code[switch_line].strip()).group(1)
    p.update(sfo_line=sfo_line, sfo_end=sfo_end, switch_line=switch_line, switch_end=switch_end, subject=subject,
             member_depth=member_depth)

    # The prologue: what startFirstOperation runs before the switch. Names it binds, and the simple
    # `let x = self.x` reads of an Impl member that a single case body may take with it.
    prologue = list(range(sfo_line + 1, switch_line))
    prologue_bound = collections.OrderedDict()
    for k in prologue:
        c = code[k].strip()
        for m in re.finditer(r'(?<![\w.$])(?:let|var)\s+(\w+)', c):
            prologue_bound[m.group(1)] = k
    p.update(prologue=prologue, prologue_bound=prologue_bound)

    # Labels and bodies.
    label_depth = after[switch_line]
    label_lines = [k for k in range(switch_line + 1, switch_end) if before[k] == label_depth and
                   re.match(r'^(case\s|default\s*:)', code[k].strip())]
    first_statement = next((k for k in range(switch_line + 1, switch_end) if lines[k].strip() != ''), None)
    if not label_lines or label_lines[0] != first_statement:
        fail('the switch does not start with a case label')
    label_indent = len(lines[label_lines[0]]) - len(lines[label_lines[0]].lstrip(' '))
    cases = []
    for index, label in enumerate(label_lines):
        stop = label_lines[index + 1] if index + 1 < len(label_lines) else switch_end
        body = list(range(label + 1, stop))
        attached_next = []
        if index + 1 < len(label_lines):
            while body and COMMENT_RE.match(lines[body[-1]]) and \
                    len(lines[body[-1]]) - len(lines[body[-1]].lstrip(' ')) == label_indent:
                attached_next.insert(0, body.pop())
        while body and lines[body[-1]].strip() == '':
            body.pop()
        while body and lines[body[0]].strip() == '':
            body.pop(0)
        label_text = code[label].strip()
        if not label_text.endswith(':'):
            fail('a case label does not end on its own line: {!r}'.format(lines[label].strip()))
        case = dict(label=label, body=body, attached_next=attached_next, label_text=lines[label].strip())
        if label_text.startswith('default'):
            case['names'], case['bindings'] = None, []
        else:
            case['names'], case['bindings'] = parse_label(label_text)
        cases.append(case)
    for index, case in enumerate(cases):
        case['attached'] = cases[index - 1]['attached_next'] if index > 0 else []
    p['cases'] = cases
    p['label_indent'] = label_indent

    # Impl's member declarations, by name.
    members = collections.OrderedDict()
    for k in range(impl_line + 1, impl_end):
        if before[k] != member_depth:
            continue
        m = DECL_RE.match(code[k].strip())
        if not m:
            continue
        kind, name = m.group(2), m.group(3)
        if kind == 'init':
            name = 'init'
        if not name:
            continue
        members.setdefault(name, []).append(k)
    p['members'] = members
    return p


def find_operation_enum(root, names):
    """The one enum under Sources/State whose cases include every name in `names`, and its payload types:
    {case name: [type text, …]}. Labeled payloads (`case x(groups: [UpdateGroup])`) give their type."""
    candidates = []
    state_dir = os.path.join(root, STATE_DIR)
    for directory, _, files in os.walk(state_dir):
        for filename in sorted(files):
            if not filename.endswith('.swift'):
                continue
            path = os.path.join(directory, filename)
            with open(path, encoding='utf-8') as f:
                text = f.read()
            if not all(identifier_re(n).search(text) for n in names):
                continue
            code = code_only(text if text.endswith('\n') else text + '\n')[:-1].split('\n')
            before, after = depths(code)
            for k, c in enumerate(code):
                if not re.match(r'^(?:(?:public|internal|private|fileprivate|indirect)\s+)*enum\s+\w+[^{]*\{$', c.strip()):
                    continue
                end = closing_line(k, after, code)
                cases = collections.OrderedDict()
                for j in range(k + 1, end):
                    if before[j] != after[k]:
                        continue
                    cm = re.match(r'^(?:indirect\s+)?case\s+(.*)$', code[j].strip())
                    if not cm:
                        continue
                    for element in split_top_level(cm.group(1)):
                        em = re.match(r'^(\w+)(?:\((.*)\))?$', element)
                        if not em:
                            fail('unsupported enum case {!r} in {}'.format(element, filename))
                        types = []
                        if em.group(2) is not None:
                            for t in split_top_level(em.group(2)):
                                lm = re.match(r'^(\w+)\s*:\s*(.*)$', t)
                                if lm and not t.startswith('('):
                                    t = lm.group(2).strip()
                                types.append(t)
                        cases[em.group(1)] = types
                if set(names) <= set(cases):
                    rel = os.path.relpath(path, root)
                    enum_name = re.search(r'enum\s+(\w+)', code[k]).group(1)
                    candidates.append((rel, enum_name, cases))
    if len(candidates) != 1:
        fail('expected one enum under {} with the cases {}, found {}'.format(STATE_DIR, sorted(names), [(c[0], c[1]) for c in candidates]))
    return candidates[0]


SELF_ALIAS_RE = re.compile(r'(?<![\w.$])(?:let|var)\s+(\w+)\s*=\s*self(?![\w.?])')
LABEL_POSITION_RE = r'\s*:(?!:)'


def self_aliases(code_lines):
    """Names a body binds to `self` (`if let strongSelf = self`, `guard let self = self`), plus `self` itself."""
    names = collections.OrderedDict([('self', True), ('strongSelf', True)])
    for line in code_lines:
        for m in SELF_ALIAS_RE.finditer(line):
            names[m.group(1)] = True
    return list(names)


def member_refs(code_lines, member_names=()):
    """The Impl members `code_lines` (comments and strings already blanked) may read, in first-seen order:
    every `x` read as `self.x`, `self?.x`, `strongSelf.x` or `<alias>.x` for an alias of self, and every member
    name in `member_names` that occurs as a bare identifier (not after `.`, not an argument label `x:`). The bare
    case over-approximates on purpose: a local named like a member (`let queue = self.queue`) also counts, which
    can only widen a member that a body names anyway, never miss one a body reads without `self.`."""
    aliases = self_aliases(code_lines)
    alias_re = re.compile(r'(?<![\w.$])(?:' + '|'.join(re.escape(a) for a in aliases) + r')\??\.(\w+)')
    bare = [(name, re.compile(r'(?<![\w.$])' + re.escape(name) + r'(?!\w)(?!' + LABEL_POSITION_RE + r')'))
            for name in member_names]
    found = collections.OrderedDict()
    for line in code_lines:
        for m in alias_re.finditer(line):
            found[m.group(1)] = True
        for name, rx in bare:
            if rx.search(line):
                found[name] = True
    return list(found)


def outer_reads(case, name, code):
    """Lines of `case`'s body that read the startFirstOperation-level binding `name`: an occurrence counts unless
    the body declared its own `let`/`var name` on that line or an earlier one (processEvents declares a local
    `let operation`, which shadows the prologue's `operation` inside its closure). An argument label `name:` is
    not a read."""
    declare = re.compile(r'(?<![\w.$])(?:let|var)\s+' + re.escape(name) + r'(?!\w)')
    rx = re.compile(r'(?<![\w.$])' + re.escape(name) + r'(?!\w)(?!' + LABEL_POSITION_RE + r')')
    hits = []
    declared = False
    for b in case['body']:
        line = code[b]
        if declare.search(line):
            declared = True
            continue
        if rx.search(line) and not declared:
            hits.append(b)
    return hits


def member_type(p, name):
    """The declared type of the Impl stored property `name` (`private let currentValidityMarker: Int64 = ...` ->
    `Int64`), or None when its declaration carries no type annotation or there is not exactly one."""
    decls = p['members'].get(name, [])
    if len(decls) != 1:
        return None
    c = p['code'][decls[0]].strip()
    m = DECL_RE.match(c)
    if not m or m.group(2) not in ('let', 'var'):
        return None
    rest = c[m.end():]
    tm = re.match(r'^\s*:\s*(.+?)\s*(?:=.*|\{.*)?$', rest)
    if not tm:
        return None
    return tm.group(1).strip()


def prologue_params(p):
    """[(name, type)] per case, in case order: the startFirstOperation-level bindings its body reads, each passed
    to its runner as a parameter of that name (the body then reads the parameter, which holds the value the
    binding held). Supported: a prologue line `let x = self.member` whose member is declared with a type
    annotation. Any other prologue binding a body reads (the switch subject `operation` included), and a prologue
    binding named like an Impl member that is not `let x = self.x` over a `let` member (a read the scan missed
    would silently read the member in the runner), stop the script."""
    for name, k in p['prologue_bound'].items():
        if name not in p['members']:
            continue
        # A read the scan missed would resolve, in a runner, to the member: harmless only for `let x = self.x`
        # over an immutable member.
        m = re.match(r'^let\s+(\w+)\s*=\s*self\.(\w+)$', p['code'][k].strip())
        decl = DECL_RE.match(p['code'][p['members'][name][0]].strip()) if len(p['members'][name]) == 1 else None
        if not m or m.group(1) != name or m.group(2) != name or not decl or decl.group(2) != 'let':
            fail('the prologue binding `{}` (line {}) is named like an Impl member but is not `let {} = self.{}` over a `let` member'.format(
                name, k + 1, name, name))
    result = []
    for case in p['cases']:
        params = []
        for name, k in p['prologue_bound'].items():
            if not outer_reads(case, name, p['code']):
                continue
            m = re.match(r'^let\s+(\w+)\s*=\s*self\.(\w+)$', p['code'][k].strip())
            if not m or m.group(1) != name:
                fail('the body of {} reads the prologue binding `{}` (line {}), which is not a `let {} = self.<member>`'.format(
                    case['label_text'], name, outer_reads(case, name, p['code'])[0] + 1, name))
            type_text = member_type(p, m.group(2))
            if type_text is None:
                fail('the body of {} reads the prologue binding `{}`, but Impl member `{}` has no type annotation'.format(
                    case['label_text'], name, m.group(2)))
            params.append((name, type_text))
        result.append(params)
    return result


BLOCK_KEYWORDS = ('if', 'guard', 'else', 'for', 'while', 'repeat', 'switch', 'do', 'catch', 'defer')


def classify_braces(code_lines):
    """Per line: the stack of open block kinds ('closure', 'loop', 'switch', 'block') at its start, and the
    (column, stack after) events of its braces."""
    stack = []
    paren = 0
    saved_parens = []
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


def escaping_transfers(code_lines):
    """(relative line, keyword) for each break/continue/fallthrough that would leave a body moved into a method,
    and each labelled one."""
    starts, events = classify_braces(code_lines)
    found = []
    for k, line in enumerate(code_lines):
        for m in re.finditer(r'(?<![\w.$])(break|continue|fallthrough)(?!\w)([ \t]+\w+)?', line):
            stack = starts[k]
            for event_col, event_stack in events[k]:
                if event_col < m.start():
                    stack = event_stack
                else:
                    break
            keyword = m.group(1)
            if m.group(2) and keyword != 'fallthrough':
                found.append((k, keyword + ' (labelled)'))
            elif keyword == 'break' and not any(kind in stack for kind in ('loop', 'switch', 'closure')):
                found.append((k, keyword))
            elif keyword == 'continue' and not any(kind in stack for kind in ('loop', 'closure')):
                found.append((k, keyword))
            elif keyword == 'fallthrough' and 'switch' not in stack:
                found.append((k, keyword))
    return found


def top_level_returns(code_lines):
    """Relative lines holding a `return` outside every closure: in startFirstOperation it returns from
    startFirstOperation, in a runner from the runner."""
    starts, events = classify_braces(code_lines)
    found = []
    for k, line in enumerate(code_lines):
        for m in re.finditer(r'(?<![\w.$])return(?!\w)', line):
            stack = starts[k]
            for event_col, event_stack in events[k]:
                if event_col < m.start():
                    stack = event_stack
                else:
                    break
            if 'closure' not in stack:
                found.append(k)
    return found


def file_scope_private_decls(p):
    """{name: (line index, keyword)} for every private/fileprivate declaration at file scope of the target."""
    found = collections.OrderedDict()
    for k, c in enumerate(p['code']):
        if p['before'][k] != 0:
            continue
        m = DECL_RE.match(c.strip())
        if not m:
            continue
        words = m.group(1).split()
        if 'private' in words or 'fileprivate' in words:
            found[m.group(3)] = (k, m.group(2))
    return found
