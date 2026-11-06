#!/usr/bin/env python3
"""Stage 4, task N1: `AccountStateManager.Impl`, and what its operation runners will read, become internal.

Usage: python3 move_N1.py <repo root> [--dry-run]

Changes access modifiers only (plus one spelled-out typealias, below); moves and adds nothing. It is meant to run
on the tree after Q1, E, D and Q2, and runs on c8f03248d4 too. It reads AccountStateManager.swift by structure
(n_impl_switch.py beside it: brace depth, declaration shapes, never line numbers) and computes what move_N2.py's
runner extensions, which live in other files, need to see:

  1. `final class Impl` itself: `private final class Impl {` -> `final class Impl {`. Nested in the public
     `AccountStateManager`, an unmodified class is internal: nothing becomes public.
  2. Every Impl member a case body of startFirstOperation's switch reads: as `self.x`, `self?.x`, `strongSelf.x`
     or `<alias>.x` for any other name a body binds to `self`, or as a bare identifier (over-approximated: a local
     named like a member counts too, which can only widen a member a body names anyway). Names a body takes from
     its case pattern or from the prologue (passed to its runner as parameters by move_N2.py) are not members
     there. A `private`/`fileprivate` modifier on the member's declaration line is removed; a member without one
     is internal already, and a member spelled `public` is left as it is (inside an internal class it is internal
     in effect, and the public-declaration diff of the stage gate compares lines).
  3. The types those declarations name that are declared `private`/`fileprivate` in this file (at file scope or
     inside Impl), and the operation enum's payload types the runners take as parameters, transitively through the
     members of each type made internal: their `private`/`fileprivate` is removed. Before that, the script checks
     that no other file under Sources declares a type of the same name (it would become a redeclaration).
  4. A private typealias named by such a declaration is spelled out in that declaration instead
     (`private var operationTimer: SignalKitTimer?` -> `var operationTimer: SwiftSignalKit.Timer?`): the typealias
     cannot become internal, because eight other TelegramCore files declare their own `private typealias
     SignalKitTimer` and an internal one would be an invalid redeclaration in each of them; and an internal
     property whose type is spelled with a private typealias does not compile ("property must be declared
     fileprivate because its type uses a private type").

Checks before anything is written: Impl is still private or fileprivate (the script refuses to run twice); every
`self.x` a body reads is an Impl member; every changed line differs from the old one only by the removed
`private ` / `fileprivate ` and the listed typealias spellings; no line is added or removed; the braces still
balance. Prints every changed declaration with the reason, and the members the runners read that were internal
already.

Python 3 standard library only.
"""
import collections
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import n_impl_switch as n  # noqa: E402

ACCESS_RE = re.compile(r'(?<![\w.$])(private|fileprivate)\s+')
TYPE_DECL_RE = r'(?:class|struct|enum|typealias|protocol|actor)\s+{}(?!\w)'


def declaration_text(p, k):
    """The code text of the declaration starting on line `k`. A `func` or `init` signature may span lines: its
    text runs to the line that opens its body. A property is its own line (its type annotation or initializer)."""
    code, before, after = p['code'], p['before'], p['after']
    m = n.DECL_RE.match(code[k].strip())
    if not m or m.group(2) not in ('func', 'init'):
        return code[k]
    parts = [code[k]]
    j = k
    while after[j] <= before[k]:
        j += 1
        if j >= len(code):
            n.fail('no body for the declaration on line {}'.format(k + 1))
        parts.append(code[j])
    return ' '.join(parts)


def leading_access(line):
    """('private' | 'fileprivate' | None, the modifiers before the declaration keyword)."""
    stripped = line.strip()
    m = n.DECL_RE.match(stripped)
    if not m:
        return None, None
    words = m.group(1).split()
    for word in words:
        if word.startswith('private(') or word.startswith('fileprivate('):
            n.fail('`{}` on {!r} is not supported'.format(word, stripped))
        if word in ('private', 'fileprivate'):
            return word, words
    return None, words


def private_types(p):
    """Types and typealiases declared private/fileprivate at file scope or as Impl members:
    {name: (line index, kind, typealias target or None)}."""
    code, before = p['code'], p['before']
    found = collections.OrderedDict()
    for k, c in enumerate(code):
        depth_ok = before[k] == 0 or (p['impl_line'] < k < p['impl_end'] and before[k] == p['member_depth'])
        if not depth_ok:
            continue
        m = n.DECL_RE.match(c.strip())
        if not m or m.group(2) not in ('class', 'struct', 'enum', 'typealias', 'protocol'):
            continue
        access, _ = leading_access(c)
        if access is None:
            continue
        target = None
        if m.group(2) == 'typealias':
            tm = re.match(r'^.*typealias\s+\w+\s*=\s*(.+)$', c.strip())
            target = tm.group(1).strip()
        found[m.group(3)] = (k, m.group(2), target)
    return found


def type_member_lines(p, k):
    """Member declaration lines of the type declared on line `k` (one level inside it), enum cases included."""
    code, before, after = p['code'], p['before'], p['after']
    if after[k] <= before[k]:
        return []
    end = n.closing_line(k, after, code)
    return [j for j in range(k + 1, end) if before[j] == after[k] and
            (n.DECL_RE.match(code[j].strip()) or re.match(r'^(?:indirect\s+)?case\s', code[j].strip()))]


def other_declarations(root, name):
    """Files under TelegramCore's Sources, other than the target, that declare a type or typealias `name`."""
    rx = re.compile(r'(?<![\w.$])' + TYPE_DECL_RE.format(re.escape(name)))
    found = []
    sources = os.path.join(root, 'submodules/TelegramCore/Sources')
    for directory, _, files in os.walk(sources):
        for filename in sorted(files):
            if not filename.endswith('.swift'):
                continue
            path = os.path.join(directory, filename)
            rel = os.path.relpath(path, root)
            if rel == n.TARGET:
                continue
            with open(path, encoding='utf-8') as f:
                text = f.read()
            if not rx.search(text):
                continue
            code = n.code_only(text if text.endswith('\n') else text + '\n')
            if rx.search(code):
                found.append(rel)
    return found


def runner_reads(p):
    """{member name: [case names]}: what the runners move_N2.py makes will read of Impl."""
    member_names = [m for m in p['members'] if m != 'init']
    params = n.prologue_params(p)
    names = collections.OrderedDict()
    for case, case_params in zip(p['cases'], params):
        if case['names'] is None:
            continue
        local = {b[0] for b in case['bindings']} | {name for name, _ in case_params}
        body = [p['code'][b] for b in case['body']]
        for name in n.member_refs(body, [m for m in member_names if m not in local]):
            names.setdefault(name, []).append('.' + case['names'][0])
    return names


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    p = n.parse(root)
    lines, code = p['lines'], p['code']

    impl_access, _ = leading_access(code[p['impl_line']])
    if impl_access is None:
        n.fail('Impl is not private or fileprivate any more (move_N1.py already ran?)')

    names = runner_reads(p)
    missing = [name for name in names if name not in p['members']]
    if missing:
        n.fail('the case bodies read names through self that are not Impl members declared in {}: {}'.format(n.TARGET, missing))

    changes = collections.OrderedDict()  # line index -> new line
    reasons = collections.OrderedDict()

    def drop_access(k, reason):
        access, _ = leading_access(code[k])
        if access is None:
            return False
        line = changes.get(k, lines[k])
        new_line, count = ACCESS_RE.subn('', line, count=1)
        if count != 1:
            n.fail('could not drop `{}` from line {}: {!r}'.format(access, k + 1, line))
        changes[k] = new_line
        reasons[k] = reason
        return True

    drop_access(p['impl_line'], 'the class the runner extensions extend')

    privates = private_types(p)
    for name, readers in names.items():
        for k in p['members'][name]:
            drop_access(k, 'read by ' + ', '.join(readers))

    # Everything Impl declares without `private`/`fileprivate` (after the drops above) becomes internal in effect
    # with Impl, read by a runner or not; so do the members of every type made internal below. Their declarations
    # must not name a private type (made internal in turn) or a private typealias (spelled out).
    typealias_spelled = []
    made_internal_types = []
    type_work = [p['impl_line']]
    scanned_types = set()

    def effective_members(k):
        if k == p['impl_line']:
            return [j for j in range(p['impl_line'] + 1, p['impl_end']) if p['before'][j] == p['member_depth'] and n.DECL_RE.match(code[j].strip())]
        return type_member_lines(p, k)

    def internal_now(j):
        return j in reasons or leading_access(code[j])[0] is None

    def make_type_internal(type_name, why):
        tk = privates[type_name][0]
        if tk in scanned_types or tk in type_work:
            return
        clashes = other_declarations(root, type_name)
        if clashes:
            n.fail('type {} would become internal, but {} declare(s) the same name'.format(type_name, clashes))
        drop_access(tk, why)
        made_internal_types.append(type_name)
        type_work.append(tk)

    def scan_text(text, why):
        for type_name, (tk, kind, target) in privates.items():
            if kind != 'typealias' and n.identifier_re(type_name).search(text):
                make_type_internal(type_name, why)

    # The operation enum's payload types the runners take as parameters, and the prologue parameters' types.
    case_names = [nm for case in p['cases'] if case['names'] for nm in case['names']]
    enum_file, enum_name, enum_cases = n.find_operation_enum(root, case_names)
    for case, case_params in zip(p['cases'], n.prologue_params(p)):
        if not case['names']:
            continue
        for binding, position, _ in case['bindings']:
            scan_text(enum_cases[case['names'][0]][position], 'a runner parameter type')
        for _, type_text in case_params:
            scan_text(type_text, 'a runner parameter type')
    # Types a body names itself (processEvents builds an `AccountStateManagerOperation` at c8f03248d4). A private
    # typealias a body names is the runner file's own business: move_N2.py copies its declaration there.
    for case in p['cases']:
        for b in case['body']:
            scan_text(code[b], 'a type a runner body names')

    while type_work:
        tk = type_work.pop(0)
        if tk in scanned_types:
            continue
        scanned_types.add(tk)
        for j in effective_members(tk):
            if not internal_now(j):
                continue
            text = declaration_text(p, j)
            for type_name, (ak, kind, target) in privates.items():
                if kind == 'typealias' and n.identifier_re(type_name).search(text):
                    line = changes.get(j, lines[j])
                    new_line, count = n.identifier_re(type_name).subn(target, line)
                    if count == 0:
                        n.fail('typealias {} is named by the declaration starting on line {} but not on that line'.format(type_name, j + 1))
                    changes[j] = new_line
                    typealias_spelled.append((j, type_name, target))
            scan_text(text, 'named by the declaration on line {}, internal in effect'.format(j + 1))
            m = n.DECL_RE.match(code[j].strip())
            if m and m.group(2) in ('class', 'struct', 'enum') and p['after'][j] > p['before'][j]:
                type_work.append(j)

    # Verification: only access modifiers removed (plus the listed typealias spellings); same line count.
    new_lines = [changes.get(k, line) for k, line in enumerate(lines)]
    if len(new_lines) != len(lines):
        n.fail('line count changed')
    for k, new_line in changes.items():
        old = lines[k]
        reduced = ACCESS_RE.sub('', old, count=1) if k in reasons else old
        for sk, alias, target in typealias_spelled:
            if sk == k:
                reduced = n.identifier_re(alias).sub(target, reduced)
        if reduced != new_line:
            n.fail('line {} changed beyond its access modifier: {!r} -> {!r}'.format(k + 1, old, new_line))
        if re.search(r'(?<![\w.$])(public|open)(?!\w)', new_line) and not re.search(r'(?<![\w.$])(public|open)(?!\w)', old):
            n.fail('line {} gained a public modifier'.format(k + 1))
    new_text = '\n'.join(new_lines) + '\n'
    n.depths(n.code_only(new_text)[:-1].split('\n'))

    print('verified: {} declaration line(s) lose `private`/`fileprivate`; {} typealias spelling(s); operation enum {} in {}'.format(
        len(reasons), len(typealias_spelled), enum_name, enum_file))
    for k in sorted(changes):
        print('  {:>5}  {:<74} <- {}'.format(k + 1, changes[k].strip()[:74], reasons.get(k, 'typealias spelled out')))
    unchanged = [nm for nm in names if all(k not in changes for k in p['members'][nm])]
    print('  read by the runners and internal or public already (left as they are): {}'.format(', '.join(unchanged)))
    if dry_run:
        print('dry run: nothing written')
        return
    with open(os.path.join(root, n.TARGET), 'w', encoding='utf-8') as f:
        f.write(new_text)
    print('OK: wrote {}'.format(n.TARGET))


if __name__ == '__main__':
    main()
