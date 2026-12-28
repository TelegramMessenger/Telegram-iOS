from collections import Counter
import csv
import hashlib
import json
from pathlib import Path
import re
import sys

from behavior_scope import digest, lock, rows
from verify_behavior import check_replies, read_jsonl, require
from verify_groups import inventory


def audit(controls, run):
    groups, catalog = inventory()
    require(all((folder / 'scope').read_bytes() == lock.read_bytes() for folder in [controls, run]), 'Stale evidence')
    require((run / 'conformance.status').read_text().strip() != '0', 'Use verify_groups on successful runs')
    log = (run / 'conformance.log').read_text()
    results = [(name.replace('::', '.'), outcome) for name, outcome in re.findall(r'^test (\S+) \.\.\. (\w+)', log, re.M)]
    require(Counter(test for test, _ in results) == Counter(r['id'] for r in rows('behaviors')), 'Incomplete suite')
    require(all(state in ('ok', 'FAILED') for _, state in results), 'Unexpected test outcome')
    failed = sorted(test for test, state in results if state == 'FAILED')
    require(failed, 'Missing failure details')
    baseline = {r['test']: r['observed_sha256'] for r in csv.DictReader(open('reports/comparisons.csv'))}
    require(set(baseline) == set(catalog), 'Missing baseline')
    checked = 0
    for name, spec in catalog.items():
        trace = run / 'export' / (name + '.jsonl')
        require(digest(trace) == spec['sha256'], 'Changed input ' + name)
        if name in failed:
            continue
        compared = run / 'observed' / (name + '.jsonl')
        check_replies(read_jsonl(trace), read_jsonl(compared))
        require(digest(compared) == baseline[name], 'Changed comparison ' + name)
        checked += 1
    print('Failed tests', failed)
    print('Unchanged traces', len(catalog), 'complete unchanged comparisons', checked)
    with (controls / 'controls/controls.csv').open() as stream:
        interventions = list(csv.DictReader(stream))
    require(len(interventions) == len(groups), 'Missing control')
    with (run / 'adapter-diagnostics.csv').open('w') as stream:
        writer = csv.writer(stream, lineterminator='\n')
        writer.writerow(['id', 'test', 'case', 'step', 'path', 'raw_type', 'raw_reply_sha256', 'trace_sha256', 'compared_file_sha256', 'mutation', 'suite'])
        for index, (spec, intervention) in enumerate(zip(groups, interventions)):
            name, case, step, path = (spec[key] for key in ('test', 'case', 'step', 'path'))
            require(name not in failed, 'Group failure ' + name)
            marker = controls / 'controls' / f'{index}.control'
            expected = ('changed snapshot at reads.' if path.endswith(':snapshot') else 'changed reads.') + path
            require(marker.read_text() == expected and not marker.with_suffix('.log').exists(), 'Missing mutation marker')
            require(intervention == dict(test=name, case=case, step=step, mutation=expected, result='rejected'), 'Wrong mutation')
            def selected(folder):
                record, = [row for row in read_jsonl(run / folder / (name + '.jsonl')) if row['case'] == case and row['step'] == int(step)]
                return record
            request, compared, raw = map(selected, ['export', 'observed', 'raw_replies'])
            require(request['op'][0] == spec['operation'] and dict(raw, reads=compared['reads']) == compared, 'Wrong envelope')
            value = raw['reads']
            for token in path.split(':')[0].split('.'):
                value = value[int(token)]
            checksum = hashlib.sha256(json.dumps(raw, sort_keys=True).encode()).hexdigest()
            writer.writerow([spec['id'], name, case, step, path, type(value).__name__, checksum, catalog[name]['sha256'], baseline[name], intervention['result'], 'FAILED'])
    print(len(groups), 'diagnostic groups in', len({row['test'] for row in groups}), 'tests')


if __name__ == '__main__':
    audit(*(Path(value).resolve() for value in sys.argv[1:]))
    sys.exit('Conformance failed. Diagnostics only.')
