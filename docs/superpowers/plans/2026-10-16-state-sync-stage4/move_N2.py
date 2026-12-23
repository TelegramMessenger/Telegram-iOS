#!/usr/bin/env python3
"""Stage 4, task N2: one runner per operation kind; `startFirstOperation()` becomes a dispatcher switch.

Usage: python3 move_N2.py <repo root> [--dry-run]

Runs after move_N1.py (refuses otherwise), on the tree after Q1, E, D and Q2, and on c8f03248d4 + N1 too. Finds by
structure only (n_impl_switch.py beside it: brace depth, declaration shapes, never line numbers):
`AccountStateManager.Impl`, its `func startFirstOperation() {`, the one top-level `switch … {` in it (nothing may
follow it), every case label with its bindings, and the operation enum wherever the earlier tasks put it (the one
enum under Sources/State declaring every case name of the switch), for the payload types.

For every case, in the switch's order:
  - its body moves VERBATIM (uniformly re-indented: the body's indentation becomes 8 spaces) into
        func run<Case>(<binding>: <payload type>, …, <prologue binding>: <type>, …) {
    in `extension AccountStateManager.Impl` in AccountStateManager+<Kind>.swift next to AccountStateManager.swift
    (KINDS below, keyed by both the pre-Q2 and the post-Q2 case names; inside a file the runners keep the switch's
    order). Each parameter is named after the case's binding, so the body reads it unchanged. A payload of a
    function type is `@escaping` (a body stores `completion` in a closure). A binding of the startFirstOperation
    prologue a body reads (`let currentValidityMarker = self.currentValidityMarker` at c8f03248d4, read by the poll)
    stays in the prologue and is passed as a parameter of the same name, so it is read when it is read today.
  - the label stays in the switch, in its place, and its body becomes the single line
        self.run<Case>(<binding>: <binding>, …)
A case whose body is exactly `break` stays as it is. Each runner gets the doc comment of its case (DOCS below);
startFirstOperation gets DISPATCH_DOC unless it already has a doc comment. Each runner file starts with the import
block of AccountStateManager.swift, copied, and a copy of every file-scope private typealias of that file its bodies
name (`private typealias SignalKitTimer = SwiftSignalKit.Timer`, for the collect body's timer): eight other files
declare that same private typealias, so it cannot become internal. When nothing left in AccountStateManager.swift
names such a typealias (at c8f03248d4 + N1 only the collect body did; N1 spelled out `operationTimer`'s type), its
declaration leaves that file (with one of the two blank lines around it): it moves with the bodies that name it.

The only text that may change inside a moved body is a top-level `break` (none at c8f03248d4): inside a method an
unlabelled `break` outside a loop or switch does not compile, so it becomes `return`, which leaves the runner, after
which the switch and startFirstOperation end exactly as the `break` ended them (nothing follows the switch). Any
other break/continue/fallthrough that would leave a body stops the script.

Checks before anything is written: Impl and every member a body reads are internal (move_N1.py ran); no file-scope
private type is named by a body; every case name has a kind; no runner file exists yet and no generated name is
declared or used anywhere under Sources; no body holds a multi-line string literal or a `#if`; every non-blank body
line carries the body's indentation; the labels of the new switch equal the old ones, in order; the old file is
rebuilt exactly (whitespace-only lines compared empty) from the new file by putting each runner's body, taken from
the generated runner file and re-indented back, in place of its dispatch line; the multiset of significant lines
(stripped, non-blank) over the old file equals the one over the new files minus the generated lines; each runner
is declared once and called once; every output file's braces balance.

Python 3 standard library only.
"""
import collections
import os
import re
import sys
import textwrap

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import n_impl_switch as n  # noqa: E402

RUNNER_DIR = 'submodules/TelegramCore/Sources/State'
SOURCES = 'submodules/TelegramCore/Sources'
RUNNER_INDENT = 8
DOC_WIDTH = 120

# Case name (before and after Q2's renames) -> the kind, i.e. the file AccountStateManager+<Kind>.swift.
KINDS = collections.OrderedDict([
    ('pollDifference', 'FetchDifference'),
    ('fetchDifference', 'FetchDifference'),
    ('collectUpdateGroups', 'BatchUpdates'),
    ('batchUpdates', 'BatchUpdates'),
    ('gapWait', 'GapWait'),
    ('processUpdateGroups', 'ProcessBatch'),
    ('processBatch', 'ProcessBatch'),
    ('custom', 'Custom'),
    ('processEvents', 'DispatchEvents'),
    ('dispatchEvents', 'DispatchEvents'),
    ('pollCompletion', 'StateBarrier'),
    ('stateBarrier', 'StateBarrier'),
    ('replayAsynchronouslyBuiltFinalState', 'ReplayPrebuilt'),
    ('replayPrebuilt', 'ReplayPrebuilt'),
])

_FETCH = """Runs the poll at the head of the queue: one getDifference attempt of the running poll cycle, carrying
the events of the attempts before it in the same chain (`currentEvents`). The attempt ends on the queue once its
result is handled (for a differenceTooLong, once the account reset has completed): the poll is taken off the head,
the next attempt is queued first when the chain goes on (a slice, a reset), and the next operation starts."""
_PROCESS = """Runs a batch of pushed update groups: builds its final state against the stored state and replays it
unless the batch is discarded. Then, on the queue, the operation is taken off the head, the replay's events are
queued and the final state's `followUp` is done (nothing more, a gap wait at the end of the queue, or a
getDifference in place of the queue) before the next operation starts."""
_EVENTS = """Delivers one batch of account events to their pipes and subscribers, in three steps, the last two on the
queue: part of them at once; the notification messages, read in a Postbox transaction, when that transaction delivers
them; and the rest when it completes, which is also when the operation is taken off the head and the next one
starts."""
_BARRIER = """Runs a `pollStateUpdateCompletion` barrier. While other operations are queued, it moves itself to the
end of the queue at once; once it is the only one, it waits for a `help.test` round trip and then calls its
subscribers with the incoming message ids collected meanwhile, or moves to the end again when operations arrived
during the round trip."""
_REPLAY = """Replays a final state built off the queue (`addReplayAsynchronouslyBuiltFinalState`). On the queue, the
operation is taken off the head, the replay's events are queued and the next operation starts; `completion` runs
last."""
DOCS = {
    'pollDifference': _FETCH,
    'fetchDifference': _FETCH,
    'collectUpdateGroups': """Runs a collect operation: a timer of `timeout` seconds on the queue, while update groups pushed
meanwhile merge into the operation (`addUpdateGroups`). When it fires, the operation is taken off the head: with a
zero timeout its groups are processed next; otherwise this was the gap wait, and a getDifference replaces the queue,
dropping the groups (audit Q5).""",
    'batchUpdates': """Runs a batch of pushed update groups that waits to be processed: a zero-length timer on the queue
lets groups pushed meanwhile join it (`addUpdateGroups`); when it fires, the operation is taken off the head and its
groups are processed next.""",
    'gapWait': """Runs the gap wait queued after a batch whose common-box sequence had a gap: a timer on the queue, during
which pushed update groups are absorbed and dropped (audit Q5); when it fires, the operation is taken off the head
and a getDifference replaces the queue.""",
    'processUpdateGroups': _PROCESS,
    'processBatch': _PROCESS,
    'custom': """Runs an operation added by `addCustomOperation`: the next operation starts, on the queue, once its
signal has ended (`addCustomOperation` forwards its values and its error to its caller).""",
    'processEvents': _EVENTS,
    'dispatchEvents': _EVENTS,
    'pollCompletion': _BARRIER,
    'stateBarrier': _BARRIER,
    'replayAsynchronouslyBuiltFinalState': _REPLAY,
    'replayPrebuilt': _REPLAY,
}

DISPATCH_DOC = """Starts the operation at the head of the queue unless it is running already: the one place an
operation starts. Each kind runs in its own `run<Kind>` (AccountStateManager+<Kind>.swift), and every run ends the
same way, on the queue: it takes the operation off the head and checks that it is the one that ran (on a mismatch it
starts nothing, and most kinds assert), does what the outcome asks, and calls this again for the next one. The state
barrier's first step does so at once; every other run ends in the completion of what it waits for."""


def doc_lines(text, indent):
    """`text` as `///` lines at `indent`, its words re-wrapped to DOC_WIDTH columns (deterministic)."""
    prefix = ' ' * indent + '/// '
    return [prefix + line for line in textwrap.wrap(' '.join(text.split()), width=DOC_WIDTH - len(prefix),
                                                     break_long_words=False, break_on_hyphens=False)]


def name_re(name):
    """`name` as a whole identifier, also after a `.` (a call `self.runCustom(` is an occurrence)."""
    return re.compile(r'(?<![\w$])' + re.escape(name) + r'(?!\w)')


def upper_camel(name):
    return name[0].upper() + name[1:]


def significant(lines):
    return [line.strip() for line in lines if line.strip() != '']


def strip_ws_only(lines):
    return ['' if line.strip() == '' else line for line in lines]


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    p = n.parse(root)
    lines, code = p['lines'], p['code']

    # Preconditions: N1 ran, N2 did not.
    impl_words = n.DECL_RE.match(code[p['impl_line']].strip()).group(1).split()
    if 'private' in impl_words or 'fileprivate' in impl_words:
        n.fail('Impl is still private (run move_N1.py first)')
    for kind in sorted(set(KINDS.values())):
        rel = os.path.join(RUNNER_DIR, 'AccountStateManager+{}.swift'.format(kind))
        if os.path.exists(os.path.join(root, rel)):
            n.fail('{} already exists (move_N2.py already ran?)'.format(rel))

    # Imports: the leading import block of AccountStateManager.swift.
    imports = []
    for line in lines:
        if line.strip() == '':
            continue
        if re.match(r'^(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+\w+', line):
            imports.append(line)
            continue
        break
    if not any('TelegramApi' in line for line in imports):
        n.fail('no TelegramApi import to copy')

    # Cases, kinds, payload types.
    cases = p['cases']
    case_names = [nm for case in cases if case['names'] for nm in case['names']]
    enum_file, enum_name, enum_cases = n.find_operation_enum(root, case_names)
    params_by_case = n.prologue_params(p)
    member_names = [m for m in p['members'] if m != 'init']
    file_privates = n.file_scope_private_decls(p)
    body_indent = p['label_indent'] + 4
    dedent = body_indent - RUNNER_INDENT
    if dedent < 0:
        n.fail('case bodies are indented less than a runner body')

    runners = []  # dicts: case index, name, kind, params, body (dedented), dispatch line, rewrites
    for index, case in enumerate(cases):
        if case['names'] is None:
            continue  # `default` stays
        body_lines = [lines[b] for b in case['body']]
        if [line.strip() for line in body_lines] == ['break']:
            continue
        first = case['names'][0]
        if first not in KINDS:
            n.fail('no kind for the operation case `{}` (KINDS knows {})'.format(first, ', '.join(KINDS)))
        kind = KINDS[first]
        runner = 'run' + upper_camel(first)
        body_code = [code[b] for b in case['body']]

        # The body must not hold anything a re-indent or a move would change.
        for b in case['body']:
            if '"""' in code[b]:
                n.fail('the body of {} holds a multi-line string literal (line {})'.format(case['label_text'], b + 1))
            if re.match(r'^\s*#(if|else|elseif|endif)\b', lines[b]):
                n.fail('the body of {} holds a compiler directive (line {})'.format(case['label_text'], b + 1))
            if '\t' in lines[b][:len(lines[b]) - len(lines[b].lstrip())]:
                n.fail('tab indentation in the body of {} (line {})'.format(case['label_text'], b + 1))
            if lines[b].strip() != '' and not lines[b].startswith(' ' * body_indent):
                n.fail('line {} of the body of {} is indented less than the body'.format(b + 1, case['label_text']))

        # Access: everything the body reads of Impl is visible from another file.
        local = {name for name, _, _ in case['bindings']} | {name for name, _ in params_by_case[index]}
        for name in n.member_refs(body_code, [m for m in member_names if m not in local]):
            if name not in p['members']:
                n.fail('the body of {} reads `{}` through self, which is not an Impl member'.format(case['label_text'], name))
            for k in p['members'][name]:
                words = n.DECL_RE.match(code[k].strip()).group(1).split()
                if 'private' in words or 'fileprivate' in words:
                    n.fail('Impl member `{}` (line {}) is still {}, but the body of {} reads it (run move_N1.py first)'.format(
                        name, k + 1, 'private' if 'private' in words else 'fileprivate', case['label_text']))
        typealiases = []
        for decl_name, (k, keyword) in file_privates.items():
            if not any(n.identifier_re(decl_name).search(c) for c in body_code):
                continue
            if keyword != 'typealias':
                n.fail('the body of {} names the file-private {} `{}` (run move_N1.py first)'.format(case['label_text'], keyword, decl_name))
            typealiases.append(lines[k])

        # Control transfers.
        rewrites = []
        moved = list(body_lines)
        for rel, keyword in n.escaping_transfers(body_code):
            if keyword != 'break' or code[case['body'][rel]].strip() != 'break':
                n.fail('the body of {} has a `{}` that would leave it (line {})'.format(case['label_text'], keyword, case['body'][rel] + 1))
            old = moved[rel]
            moved[rel] = old.replace('break', 'return', 1)
            rewrites.append((old.strip(), moved[rel].strip()))

        # Parameters.
        params = []
        payload = enum_cases[first]
        for name, position, _ in case['bindings']:
            if position >= len(payload):
                n.fail('{} binds payload position {} of `{}`, which has {}'.format(case['label_text'], position, first, len(payload)))
            type_text = payload[position]
            if n.is_function_type(type_text):
                type_text = '@escaping ' + type_text
            params.append((name, type_text))
        params.extend(params_by_case[index])
        if len({name for name, _ in params}) != len(params):
            n.fail('duplicate parameter names for {}'.format(case['label_text']))
        signature = '    func {}({}) {{'.format(runner, ', '.join('{}: {}'.format(name, t) for name, t in params))
        dispatch = ' ' * body_indent + 'self.{}({})'.format(runner, ', '.join('{}: {}'.format(name, name) for name, _ in params))
        dedented = []
        for line in moved:
            if line.strip() == '':
                dedented.append(line[dedent:] if line.startswith(' ' * dedent) and len(line) > dedent else '')
            else:
                dedented.append(line[dedent:])
        runners.append(dict(index=index, case=case, name=runner, kind=kind, params=params, signature=signature,
                            dispatch=dispatch, body=dedented, original=body_lines, rewrites=rewrites,
                            typealiases=typealiases, first=first))

    if not runners:
        n.fail('no case body to move')

    # Generated names must be new.
    generated_names = [r['name'] for r in runners]
    if len(set(generated_names)) != len(generated_names):
        n.fail('two cases map to one runner name: {}'.format(generated_names))
    kinds = collections.OrderedDict()
    for r in runners:
        kinds.setdefault(r['kind'], []).append(r)
    runner_paths = collections.OrderedDict((kind, os.path.join(RUNNER_DIR, 'AccountStateManager+{}.swift'.format(kind))) for kind in kinds)
    for rel in runner_paths.values():
        if os.path.exists(os.path.join(root, rel)):
            n.fail('{} already exists (move_N2.py already ran?)'.format(rel))
    for directory, _, files in os.walk(os.path.join(root, SOURCES)):
        for filename in files:
            if not filename.endswith('.swift'):
                continue
            with open(os.path.join(directory, filename), encoding='utf-8') as f:
                text = f.read()
            for name in generated_names:
                if name_re(name).search(text):
                    n.fail('`{}` already occurs in {}'.format(name, os.path.relpath(os.path.join(directory, filename), root)))

    # The new AccountStateManager.swift. `origin` says where each new line comes from: ('copy', old index),
    # ('doc', None) for the dispatcher doc, ('dispatch', runner).
    replaced = {}
    for r in runners:
        body = r['case']['body']
        replaced[body[0]] = (body[-1], r)
    sfo_line = p['sfo_line']
    sfo_indent = len(lines[sfo_line]) - len(lines[sfo_line].lstrip(' '))
    above = lines[sfo_line - 1].strip()
    dispatch_doc_added = not above.startswith('///') and not above.startswith('@')
    # A file-scope private typealias a moved body names moves with it when nothing left in this file names it.
    moved_aliases = collections.OrderedDict()  # old line index -> text
    in_moved_body = set()
    for r in runners:
        in_moved_body.update(r['case']['body'])
    for decl_name, (k, keyword) in file_privates.items():
        if keyword != 'typealias' or not any(lines[k] in r['typealiases'] for r in runners):
            continue
        uses = [j for j in range(len(lines)) if j != k and j not in in_moved_body and n.identifier_re(decl_name).search(code[j])]
        if not uses:
            moved_aliases[k] = lines[k]
            if 0 < k < len(lines) - 1 and lines[k - 1].strip() == '' and lines[k + 1].strip() == '':
                moved_aliases[k + 1] = lines[k + 1]
    new_lines, origin = [], []
    k = 0
    while k < len(lines):
        if k == sfo_line and dispatch_doc_added:
            for line in doc_lines(DISPATCH_DOC, sfo_indent):
                new_lines.append(line)
                origin.append(('doc', None))
        if k in moved_aliases:
            k += 1
            continue
        if k in replaced:
            end, r = replaced[k]
            new_lines.append(r['dispatch'])
            origin.append(('dispatch', r))
            k = end + 1
            continue
        new_lines.append(lines[k])
        origin.append(('copy', k))
        k += 1
    new_text = '\n'.join(new_lines) + '\n'

    # The runner files.
    file_texts = collections.OrderedDict()
    file_aliases = collections.OrderedDict()
    for kind, rs in kinds.items():
        out = list(imports)
        aliases = []
        for r in rs:
            for alias in r['typealiases']:
                if alias not in aliases:
                    aliases.append(alias)
        file_aliases[kind] = aliases
        if aliases:
            out.append('')
            out.extend(aliases)
        out.append('')
        out.append('extension AccountStateManager.Impl {')
        for i, r in enumerate(rs):
            if i > 0:
                out.append('    ')
            out.extend(doc_lines(DOCS[r['first']], 4))
            out.append(r['signature'])
            out.extend(r['body'])
            out.append('    }')
        out.append('}')
        file_texts[runner_paths[kind]] = '\n'.join(out) + '\n'

    # Verification 1: rebuild the old file from the new one and the generated runner files: every dispatch line
    # becomes the body taken back out of its runner file (re-indented, rewrites undone), the dispatcher doc goes,
    # and a moved typealias goes back to its line, which must be the one its runner file holds.
    extracted = {}
    for rel, text in file_texts.items():
        flines = text[:-1].split('\n')
        fcode = n.code_only(text)[:-1].split('\n')
        fbefore, fafter = n.depths(fcode)
        for j, c in enumerate(fcode):
            m = re.match(r'^func\s+(run\w+)\(', c.strip())
            if m and fbefore[j] == 1:
                end = n.closing_line(j, fafter, fcode)
                if m.group(1) in extracted:
                    n.fail('{} declared twice'.format(m.group(1)))
                extracted[m.group(1)] = flines[j + 1:end]
    if set(extracted) != set(generated_names):
        n.fail('runner declarations {} differ from the generated names {}'.format(sorted(extracted), sorted(generated_names)))
    rebuilt = []
    for line, (where, what) in zip(new_lines, origin):
        if where == 'doc':
            continue
        if where == 'copy':
            rebuilt.append((what, line))
            continue
        r = what
        if line != r['dispatch']:
            n.fail('dispatch line of {} changed'.format(r['name']))
        restored = [(' ' * dedent + l) if l != '' else '' for l in extracted[r['name']]]
        for old, new in r['rewrites']:
            hits = [i for i, l in enumerate(restored) if l.strip() == new]
            if not hits:
                n.fail('rewrite {!r} not found in {}'.format(new, r['name']))
            restored[hits[0]] = restored[hits[0]].replace('return', 'break', 1)
        start_index = r['case']['body'][0]
        rebuilt.extend((start_index + i, l) for i, l in enumerate(restored))
    for k, text in moved_aliases.items():
        if text.strip() != '' and not any(text in file_texts[runner_paths[r['kind']]].split('\n') for r in runners if text in r['typealiases']):
            n.fail('moved typealias {!r} is in no runner file'.format(text))
        rebuilt.append((k, text))
    rebuilt.sort(key=lambda item: item[0])
    rebuilt_lines = [l for _, l in rebuilt]
    if [i for i, _ in rebuilt] != list(range(len(lines))):
        n.fail('rebuilding the old file does not cover its {} lines exactly'.format(len(lines)))
    if strip_ws_only(rebuilt_lines) != strip_ws_only(lines):
        for j, (a, b) in enumerate(zip(strip_ws_only(rebuilt_lines), strip_ws_only(lines))):
            if a != b:
                n.fail('rebuilding the old file differs at line {}: {!r} vs {!r}'.format(j + 1, a, b))

    # Verification 2: the multiset of significant lines.
    all_new = list(new_lines)
    for text in file_texts.values():
        all_new.extend(text[:-1].split('\n'))
    old_counter = collections.Counter(significant(lines))
    for r in runners:
        for old, new in r['rewrites']:
            old_counter[old] -= 1
    new_counter = collections.Counter(significant(all_new))
    gen_counter = collections.Counter()
    gen_counter.update(significant(imports) * len(kinds))
    for kind, rs in kinds.items():
        gen_counter.update(['extension AccountStateManager.Impl {', '}'])
        for r in rs:
            gen_counter.update(significant(doc_lines(DOCS[r['first']], 4)))
            gen_counter.update([r['signature'].strip(), '}', r['dispatch'].strip()])
            for old, new in r['rewrites']:
                gen_counter.update([new])
        gen_counter.update(significant(file_aliases[kind]))
    gen_counter.subtract(significant(moved_aliases.values()))
    if dispatch_doc_added:
        gen_counter.update(significant(doc_lines(DISPATCH_DOC, sfo_indent)))
    gen_counter = +gen_counter
    if new_counter - gen_counter != +old_counter or gen_counter - new_counter:
        missing = (+old_counter) - (new_counter - gen_counter)
        extra = (new_counter - gen_counter) - (+old_counter)
        n.fail('significant lines differ: missing {}, extra {}, generated not found {}'.format(
            list(missing.items())[:5], list(extra.items())[:5], list((gen_counter - new_counter).items())[:5]))

    # Verification 3: the new switch (its labels, its bodies), each runner called once, braces.
    new_p = n.parse_text(new_text)
    new_p_code = new_p['code']
    if [c['label_text'] for c in new_p['cases']] != [c['label_text'] for c in cases]:
        n.fail('the labels of the new switch differ from the old ones')
    dispatch_of = {r['index']: r['dispatch'] for r in runners}
    for index, (old_case, new_case) in enumerate(zip(cases, new_p['cases'])):
        new_body = [new_p['lines'][b] for b in new_case['body']]
        expected = [dispatch_of[index]] if index in dispatch_of else [lines[b] for b in old_case['body']]
        if new_body != expected:
            n.fail('the new body of {} is not its dispatch line'.format(old_case['label_text']))
    for r in runners:
        calls = sum(len(name_re(r['name']).findall(c)) for c in new_p_code)
        if calls != 1:
            n.fail('{} is called {} times in {}'.format(r['name'], calls, n.TARGET))
        for rel, text in file_texts.items():
            fcode = n.code_only(text)
            if len(name_re(r['name']).findall(fcode)) != (1 if rel == runner_paths[r['kind']] else 0):
                n.fail('{} occurs other than as its declaration in {}'.format(r['name'], rel))
    for rel, text in file_texts.items():
        n.depths(n.code_only(text)[:-1].split('\n'))

    moved = sum(len(significant(r['original'])) for r in runners)
    print('verified: {} runners in {} files, {} significant body lines moved; rewrites: {}; operation enum {} in {}'.format(
        len(runners), len(kinds), moved, [rw for r in runners for rw in r['rewrites']] or 'none', enum_name, enum_file))
    for r in runners:
        print('  {:<46} -> {}  {}'.format(r['case']['label_text'], os.path.basename(runner_paths[r['kind']]), r['signature'].strip()))
    print('  dispatcher doc comment: {}'.format('added' if dispatch_doc_added else 'left as it was (one exists)'))
    print('  file-scope typealiases moved with the bodies that name them: {}'.format(
        [l for l in moved_aliases.values() if l.strip()] or 'none'))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(os.path.join(root, n.TARGET), 'w', encoding='utf-8') as f:
        f.write(new_text)
    for rel, text in file_texts.items():
        with open(os.path.join(root, rel), 'w', encoding='utf-8') as f:
            f.write(text)
    print('OK: wrote {} and {}'.format(n.TARGET, ', '.join(file_texts)))


if __name__ == '__main__':
    main()
