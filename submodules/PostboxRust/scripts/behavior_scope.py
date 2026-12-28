import csv
import hashlib
import json
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
lock = root / 'resources/behavior-scope.json'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def rows(name):
    with (root / 'resources' / (name + '.csv')).open() as stream:
        return list(csv.DictReader(stream))


def unique(records, keys):
    values = [tuple(row[key] for key in keys) for row in records]
    if any(not all(item) for item in values) or len(set(values)) != len(values):
        raise ValueError(f'Missing or duplicate {keys}')
    return values


def scope():
    files = set()
    for folder, extensions in [('tests', ['rs', 'axes']), ('TestSupport/faults', ['swift']),
                                ('scripts/faults', ['swift', 'rs', 'py']), ('TestSupport/adapter', ['swift']),
                                ('../Postbox/Sources', ['swift']), ('../Postbox/Tests', ['swift']),
                                ('resources', ['csv', 'tsv']), ('docs', ['md'])]:
        for extension in extensions:
            files.update((root / folder).rglob(f'*.{extension}'))
    files.discard(root / 'TestSupport/adapter/FixturePeers.swift')
    files.update(root / name for name in ['Cargo.toml', 'Cargo.lock', 'scripts/build.rs',
                                          'TestSupport/Package.swift', '../Postbox/Package.swift', 'scripts/faults.py',
                                          'scripts/parallel.py', 'scripts/adjusted.rs', 'examples/seed_catalog.rs',
                                          'scripts/verify_groups.py', 'scripts/check_chat_operator.py', 'scripts/test_verify_groups.py', 'scripts/verify_nested.py', 'scripts/boolean_controls.py', 'scripts/verify_booleans.py', 'scripts/audit_boolean_reads.py',
                                          'examples/overload_controls.rs', 'scripts/verify_overloads.py', 'scripts/verify_filtered_pages.py', 'examples/partition_catalog.rs', 'scripts/seed_partitions.py', 'scripts/extended.py', 'scripts/behavior_run.py', 'scripts/verify_behavior.py',
                                          '../TelegramCore/Tests/StateSync/AnotherProcessTablesTests.swift'])
    fixture = root / 'TestSupport/adapter/FixturePeers.swift'
    if fixture.exists() and digest(fixture) != digest(root / '../Postbox/Tests/FixturePeers.swift'):
        raise ValueError('Stale adapter peer fixture')
    sources = rows('sources')
    api = rows('api_evidence')
    cases = rows('behaviors')
    references = rows('references')
    guards = re.findall(r'^    (\w+) => \("', (root / 'tests/swift_guards.rs').read_text(), re.M)
    for path in (root / 'tests/guards').glob('*.rs'):
        guards.extend(re.findall(r'^\s*(\w+) => \("', path.read_text(), re.M))
    guards.extend('current_bugs.' + name for name in re.findall(r'#\[test\]\s+#\[ignore[^\n]+\nfn (\w+)', (root / 'tests/guards/current_bugs.rs').read_text()))
    regressions = re.findall(r'#\[test\]\s+fn (\w+)', (root / 'tests/regressions.rs').read_text())
    if (len(sources), len(api), len(references), len(set(guards)), len(set(regressions))) != (244, 1132, 652, 213, 4):
        raise ValueError('Review changed source, API, reference, diagnostic or regression scope')
    if {r['task'] for r in sources} != {f'D{i:02}' for i in range(1, 16)}:
        raise ValueError('Missing source domain')
    if {r['source'] for r in sources} != {str(p.relative_to(root / '../Postbox')) for p in (root / '../Postbox/Sources').rglob('*.swift')}:
        raise ValueError('Source list differs from checkout')
    unique(api, ('file', 'line', 'symbol'))
    unique(references, ('source', 'line', 'method'))
    names = set(unique(cases, ('id',)))
    if names != set(unique(rows('corpus'), ('test',))) | {('detects_broken_observations',)}:
        raise ValueError('Behavior and trace IDs differ')
    return dict(guards=sorted(guards), regressions=sorted(regressions),
                files={str(p.relative_to(root)): digest(p) for p in sorted(files)})


def verify():
    expected = json.loads(lock.read_text())
    current = scope()
    if current != expected:
        changed = [p for p in set(current['files']) | set(expected['files'])
                   if current['files'].get(p) != expected['files'].get(p)]
        raise ValueError(f'Stale behavior scope or test inventory: {sorted(changed)}')
    return current


if __name__ == '__main__':
    if sys.argv[1:] == ['--print']:
        print(json.dumps(scope(), indent=2))
    elif not sys.argv[1:]:
        verify()
    else:
        sys.exit('Usage: behavior_scope.py [--print]')
