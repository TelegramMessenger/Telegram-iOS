import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

from behavior_scope import digest, rows
from extended import check, encode

domains = [f'D{i:02}' for i in range(1, 16)]
partitions = ['empty', 'duplicate', 'boundary', 'ordering', 'invalid', 'failure', 'restart']
header = ['witness', 'steps', 'reopens', 'sha256']


def models():
    result = subprocess.check_output(['cargo', 'run', '--quiet', '--locked', '--offline', '--example', 'partition_catalog'])
    seen = set()
    for line in result.splitlines():
        name, steps = json.loads(line)
        check(name not in seen and steps and name[3:6] in domains and re.fullmatch(r'SP-D\d\d-[\w-]+', name), name)
        seen.add(name)
        count = sum(op == ['restart'] for op, _ in steps)
        check(steps[-1][0] != ['restart'], 'Unobserved restart ' + name)
        yield [name, len(steps), count, hashlib.sha256(encode([name, steps])).hexdigest()]


def leaves(value, path):
    if isinstance(value, list) and value:
        for i, item in enumerate(value):
            yield from leaves(item, f'{path}/{i}')
    elif isinstance(value, dict) and value:
        for key in sorted(value):
            yield from leaves(value[key], path + '/' + key.replace('~', '~0').replace('/', '~1'))
    else:
        yield path


def validate_record(row, spec):
    name = spec['witness']
    steps = row['steps']
    check(row['id'] == name and hashlib.sha256(encode([name, steps])).hexdigest() == spec['sha256'], 'Wrong model ' + name)
    check(len(steps) == int(spec['steps']) and steps and steps[-1][0] != ['restart'], 'Wrong length ' + name)
    check(sum(op == ['restart'] for op, _ in steps) == int(spec['reopens']), 'Wrong reopen count ' + name)
    expected = [dict(version=1, case=name, step=i, status='ok', reads=reads, events=[])
                for i, (_, reads) in enumerate(steps, 1)]
    check(encode(expected) == encode(row['observed']), 'Wrong observations ' + name)
    controls = [[*leaves(reads, '/reads'), '/events', '/status'] for _, reads in steps]
    check(encode(controls) == encode(row['controls']), 'Wrong controls ' + name)
    return sum(map(len, controls))


def inventory():
    matrix = {}
    for group, numbers in [('core', range(1, 5)), ('social', range(5, 11)), ('content', range(11, 16))]:
        for row in rows('part-' + group):
            key = row['domain'], row['partition']
            check(key not in matrix and int(key[0][1:]) in numbers, f'Duplicate or misplaced {key}')
            check(row['check'].strip() and row['reason'].strip() and None not in row, f'Incomplete {key}')
            if key == ('D04', 'failure'):
                check((row['status'], row['witness'], row['step']) == ('checked', 'P03', '3'), 'Missing interruption witness')
            elif row['status'] == 'checked':
                check(row['witness'].startswith('SP-' + key[0] + '-') and int(row['step']) >= 1, f'Bad witness {key}')
            else:
                check(row['status'] in ('unsupported', 'unresolved') and not row['step'] and not row['witness'], f'Bad gap {key}')
            matrix[key] = row
    check(set(matrix) == {(d, p) for d in domains for p in partitions}, 'Incomplete partition matrix')
    return matrix


def interrupted_preferences(folder):
    cases = [
        ('interruption_before_commit_preserves_previous_value', 'P03', 3, ['aa'], ['ff']),
        ('committed_before_ack_survives_process_exit_and_replay_is_silent', 'P05', 4,
         ['00ff', 'cc', None], ['aa', 'cc', None]),
    ]
    for test, case, step, reads, wrong in cases:
        trace = folder / 'export' / (test + '.jsonl')
        spec = next(r for r in rows('corpus') if r['test'] == test)
        check(digest(trace) == spec['sha256'], 'Stale interruption trace ' + case)
        requests = [json.loads(line) for line in trace.read_bytes().splitlines()]
        receipts = [json.loads(line) for line in (folder / 'observed' / trace.name).read_bytes().splitlines()]
        check(requests[1]['op'][0] == 'interrupt' and len(receipts) == len(requests) - 1, 'Wrong interruption ' + case)
        reply = receipts[step - 2]
        expected = dict(version=1, case=case, step=step, reads=reads, events=[], status='ok')
        check(encode(reply) == encode(expected), 'Wrong persisted state ' + case)
        check(encode(dict(reply, reads=wrong)) != encode(expected), 'Accepted reversed commit outcome ' + case)
        yield ['D04', 'failure', case, step, encode(requests[step - 1]['op']).decode(), encode(reads).decode(), 1]


def verify_partitions(folder):
    specs = rows('partition-models')
    check(len({r['witness'] for r in specs}) == len(specs) and {r['witness'][3:6] for r in specs} == set(domains),
          'Missing or duplicate partition models')
    matrix = inventory()
    directory = folder / 'partitions'
    check({p.name for p in directory.iterdir()} == {d + '.jsonl' for d in domains}, 'Incomplete partition receipts')
    records = {}
    counts = []
    for domain in domains:
        path = directory / (domain + '.jsonl')
        actual = [json.loads(line) for line in path.read_bytes().splitlines()]
        scheduled = [r for r in specs if r['witness'][3:6] == domain]
        check(len(actual) == len(scheduled), 'Incomplete schedules ' + domain)
        total = sum(validate_record(record, spec) for record, spec in zip(actual, scheduled))
        records.update({r['id']: r for r in actual})
        counts.append([domain, len(actual), sum(len(r['steps']) for r in actual),
                       sum(int(s['reopens']) for s in scheduled), total, digest(path)])
    witnesses = []
    for key in sorted(matrix):
        row = matrix[key]
        if row['status'] != 'checked':
            continue
        if key == ('D04', 'failure'):
            witnesses.extend(interrupted_preferences(folder))
            continue
        name = row['witness']
        index = int(row['step']) - 1
        check(name in records and 0 <= index < len(records[name]['steps']), f'Missing witness {key}')
        steps = records[name]['steps']
        op, reads = steps[index]
        check(op != ['restart'] and isinstance(reads, list), f'No observation {key}')
        if key[1] == 'restart':
            check(any(o == ['restart'] for o, _ in steps[:index]), f'No reopen {key}')
        reply = records[name]['observed'][index]
        witnesses.append([*key, name, index + 1, encode(op).decode(), encode(reply['reads']).decode(),
                          len(records[name]['controls'][index])])
    for filename, titles, data in [
            ('partition-receipts.csv', ['domain', 'sequences', 'steps', 'reopens', 'controls', 'sha256'], counts),
            ('partition-witnesses.csv', ['domain', 'partition', 'witness', 'step', 'operation', 'reads', 'controls'], witnesses)]:
        with (folder / filename).open('w') as out:
            writer = csv.writer(out, lineterminator='\n')
            writer.writerows([titles, *data])
    print(len(records), 'sequences,', len({tuple(r[:2]) for r in witnesses}), 'checked partitions including conformance interruptions,',
          sum(c[2] for c in counts), 'steps,', sum(c[3] for c in counts), 'reopens,',
          sum(c[4] for c in counts), 'wrong outputs rejected')
    return matrix


if __name__ == '__main__':
    if sys.argv[1:] == ['--print']:
        csv.writer(sys.stdout, lineterminator='\n').writerows([header, *models()])
    else:
        from behavior_scope import verify
        verify()
        verify_partitions(Path(sys.argv[1]))
