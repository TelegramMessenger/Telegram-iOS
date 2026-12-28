import argparse
import csv
import json
import re
import sys
from collections import Counter
from pathlib import Path

from behavior_scope import digest, rows, verify
from outcome_inventory import check_inventory
from extended import pages, verify_pages, verify_seeds
from seed_partitions import inventory, verify_partitions
from verify_overloads import review, verify_overloads
from verify_filtered_pages import verify_pages_and_keys


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_log(text, names, groups=1):
    runs = re.findall(r'^test (\S+) \.\.\. (\w+)', text, re.M)
    totals = re.findall(r'^test result: ok\. (\d+) passed; 0 failed; 0 ignored; 0 measured;', text, re.M)
    require(len(totals) == groups and sum(map(int, totals)) == len(names), 'Invalid suite totals')
    require(text.count('test result:') == groups, 'Unexpected suite result')
    require(Counter((name.replace('::', '.'), state) for name, state in runs) ==
            Counter((name, 'ok') for name in names), 'Missing, extra, repeated, ignored or failed test')


def check_replies(requests, observed):
    expected = []
    for row in requests:
        if row['op'][0] == 'interrupt':
            continue
        expected.append(dict(row['expect'], **{key: row[key] for key in ('version', 'case', 'step')}))
    require(expected and json.dumps(observed, sort_keys=True) == json.dumps(expected, sort_keys=True), 'Incomplete or mismatched Rust comparisons')
    return Counter(replies=len(expected), errors=sum(r['status'] == 'error' for r in expected),
                   eventful=sum(bool(r['events']) for r in expected),
                   silent=sum(not r['events'] for r in expected),
                   restart=sum(r['op'][0] == 'restart' for r in requests),
                   interrupts=len(requests)-len(expected))


def read_jsonl(path):
    return [json.loads(line) for line in path.read_bytes().splitlines()]


def batches(requests):
    starts = Counter()
    start = None
    for row in requests:
        step = row['step']
        case = row['case']
        operation = row['op'][0]
        if step == 1 or start is None:
            start = case, step
            starts[start] += 1
        if step == 3 and case in ('D04-MEDIA-LOOKUP', 'D04-MEDIA-DELETE'):
            starts[case, step] += 1
        if operation == 'interrupt':
            starts[start] -= 1
        if operation in ('interrupt', 'restart'):
            start = None
    return +starts


def profile_evidence(folder, expected, guard_count):
    actual = Counter()
    diagnostics = Counter()
    for marker in (folder / 'profiles').glob('*.completed'):
        line = marker.read_text()
        if line.startswith('Postbox/'):
            diagnostics[line] += 1
        else:
            case, step = line.rsplit(':', 1)
            actual[json.loads(case), int(step)] += 1
    require(actual == expected, f'Incomplete batch evidence: {expected - actual}, extra {actual - expected}')
    require(sum(diagnostics.values()) == guard_count, 'Missing or extra guard profiles')
    require(diagnostics['Postbox/NoticeTable.swift:88: Assertion failed'] == 1, 'Missing pending notice diagnostic')
    total = sum(actual.values()) + guard_count
    require(f'{total} verified Swift process profiles' in (folder / 'measure.log').read_text().splitlines(),
            'Profile measurement does not match completed batches')
    print(f'{sum(actual.values())} Swift batches and {guard_count} guard processes verified')


def check_extended(folder):
    domain_ids = [f'd{i:02}' for i in range(1, 16)]
    for name, ids in [('page_crash', pages), ('seeded', domain_ids), ('seed_partitions', domain_ids)]:
        require((folder / (name + '.status')).read_text().strip() == '0', f'{name} command failed')
        check_log((folder / (name + '.log')).read_text(), ids)
    verify_pages(folder)
    verify_seeds(folder)
    verify_partitions(folder)


def check_run(folder):
    scope = verify()
    check_inventory()
    require((folder / 'scope').read_bytes() == Path('resources/behavior-scope.json').read_bytes(), 'Stale run')
    for label in ('conformance', 'guards', 'regressions', 'traces', 'measure', 'api'):
        require((folder / (label + '.status')).read_text().strip() == '0', f'{label} command failed')
    check_extended(folder)
    cases = {row['id']: row for row in rows('behaviors')}
    traces = {row['test']: row for row in rows('corpus')}
    require('current_bugs.clearing_notice_cache_with_pending_keys_is_rejected' in scope['guards'],
            'Missing pending-key assertion guard')
    for name, ids, groups in [('conformance', cases, 3), ('guards', scope['guards'], 1), ('regressions', scope['regressions'], 1)]:
        check_log((folder / (name + '.log')).read_text(), ids, groups)
    for directory in ('export', 'observed'):
        require({p.name for p in (folder / directory).iterdir()} == {name + '.jsonl' for name in traces},
                f'Incomplete {directory} file set')
    counters = Counter()
    expected_batches = Counter()
    ledger = []
    focus = {}
    domain_counts = {f'D{i:02}': Counter() for i in range(1, 16)}
    for name, spec in traces.items():
        path = folder / 'export' / (name + '.jsonl')
        receipt = folder / 'observed' / path.name
        require(digest(path) == spec['sha256'], f'Stale trace {name}')
        require(cases[name]['case_ids'] == spec['cases'], f'Wrong case IDs {name}')
        try:
            requests = read_jsonl(path)
            observed = read_jsonl(receipt)
            counts = check_replies(requests, observed)
            if spec['cases'] in {'P1M07', 'P1M08', 'P1M09', 'P2A39', 'P2A40'} or name.startswith(('process_media.', 'noop_invariants.', 'recovery_boundaries.', 'committed_before_ack_')):
                focus[name] = dict(requests=requests, observed=observed)
            expected_batches.update(batches(requests))
        except ValueError as error:
            raise ValueError(f'{name}: {error}') from error
        counters.update(counts)
        domain = cases[name]['primary_task']
        domain_counts[domain].update(counts)
        domain_counts[domain]['traces'] += 1
        ledger.append([name, domain, digest(receipt), *counts.values()])
    profile_evidence(folder, expected_batches, len(scope['guards']))
    verify_overloads(folder)
    verify_pages_and_keys(folder)
    with (folder / 'api-profiles.csv').open() as stream:
        profiles = list(csv.DictReader(stream))
    def identity(row):
        return tuple(row[k] for k in ('file', 'line', 'symbol', 'rust_case'))
    api = rows('api_evidence')
    require(Counter(map(identity, profiles)) == Counter(identity(row) for row in api if row['rust_case']),
            'API profile IDs differ from direct links')
    require(all(r['declaration_counter'] in ('executed', 'body executed') for r in profiles), 'Missing counter')
    for r in api:
        name = r['rust_case'] or r['invariant_case']
        require(name in traces and r['observation'].strip(), f'Unlinked observation {r}')
    for r in rows('references'):
        require(r['rust_case'] in traces and r['status'] == 'matched', f'Unmatched reference {r}')
    for r in rows('api-outcomes'):
        require(r['assertion_case'] in traces and (not r['guard'] or r['guard'] in scope['guards']), f'Unlinked API {r}')
    require(len(focus) == 18, 'Incomplete focused evidence')
    (folder / 'focus.json').write_text(json.dumps(focus, sort_keys=True, separators=(',', ':')) + '\n')
    with (folder / 'domains.csv').open('w') as output:
        writer = csv.writer(output, lineterminator='\n')
        writer.writerow(['domain', 'traces', *counts.keys()])
        for domain, values in domain_counts.items():
            require(values['traces'] > 0, f'Empty domain {domain}')
            writer.writerow([domain, values['traces'], *(values[k] for k in counts)])
    with (folder / 'comparisons.csv').open('w') as output:
        writer = csv.writer(output, lineterminator='\n')
        writer.writerow(['test','domain','observed_sha256', *counts.keys()])
        writer.writerows(ledger)
    print(f'{len(ledger)} traces, {len(profiles)} profile links, {len(api)-len(profiles)} invariant links')
    print(json.dumps(counters, sort_keys=True))
    print('Comparison ledger SHA-256', digest(folder / 'comparisons.csv'))


def strict_gaps():
    gaps = rows('outcome_gaps')
    require(gaps and len({r['id'] for r in gaps}) == len(gaps), 'Missing or duplicate gaps')
    pending = [row['id'] for row in gaps if row['status'] != 'verified']
    if any(r['status'] == 'unresolved' for r in inventory().values()) and 'SEED-PARTITIONS' not in pending:
        pending.append('SEED-PARTITIONS')
    if any(r['status'] in ('partial', 'unresolved') for r in review()) and 'API-PARTITIONS' not in pending:
        pending.append('API-PARTITIONS')
    return pending


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('folder', type=Path)
    parser.add_argument('--strict', action='store_true')
    args = parser.parse_args()
    check_run(args.folder)
    if args.strict:
        unresolved = strict_gaps()
        if unresolved:
            sys.exit('Uncovered behavior obligations: ' + ', '.join(unresolved))
