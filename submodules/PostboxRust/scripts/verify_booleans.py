from collections import Counter
import csv
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

from behavior_scope import digest, lock, rows, verify
from verify_behavior import check_log, check_replies, read_jsonl, require


def key(row):
    return row['test'], row['case'], row['step']


def inventory():
    base = rows('boolean-baseline')
    contracts = rows('boolean-contracts')
    mapping = {r['case']: r for r in contracts}
    require(len(base) == len(set(map(key, base))) == 283, 'Incomplete or duplicate historical replies')
    require(len({r['test'] for r in base}) == 120, 'Unexpected test inventory')
    require(len(mapping) == len(contracts) and set(mapping) == {r['case'] for r in base}, 'Unclassified cases')
    require(all(r['kind'] in ('api', 'projection', 'decision') and r['after'] in ('api', 'projection', 'raw')
                and r['reason'].strip() for r in contracts), 'Missing or unresolved review')
    require(all(r['after'] == 'raw' for r in contracts if r['kind'] == 'decision'), 'Remaining adapter decision')
    return base, mapping


def run(folder):
    folder.mkdir()
    (folder / 'scope').write_bytes(lock.read_bytes())
    env = dict(os.environ, POSTBOX_BACKEND='swift', LLVM_PROFILE_FILE=os.devnull)
    env.pop('POSTBOX_PROFILES', None)
    for sub in ['export', 'observed', 'raw_replies']:
        (folder / sub).mkdir()
        env['POSTBOX_' + sub.upper()] = str((folder / sub).resolve())
    names = sorted({r['test'].replace('.', '::') for r in inventory()[0]})
    with (folder / 'log').open('w') as out, (folder / 'err').open('w') as err:
        subprocess.run(['cargo', 'test', '--locked', '--offline', '--test', 'conformance', '--',
                        '--test-threads=4', '--exact', *names], env=env, stdout=out, stderr=err, check=True)
    subprocess.run([sys.executable, '-B', 'scripts/boolean_controls.py', folder / 'controls'], check=True)


def only_booleans(values):
    return bool(values) and all(type(x) is bool for x in values)


def validate(folder):
    base, mapping = inventory()
    require((folder / 'scope').read_bytes() == lock.read_bytes(), 'Stale focused run')
    names = {r['test'] for r in base}
    check_log((folder / 'log').read_text(), names)
    for sub in ['export', 'observed', 'raw_replies']:
        require({p.name for p in (folder / sub).iterdir()} == {n + '.jsonl' for n in names}, f'Wrong {sub} set')
    with (folder / 'controls/controls.csv').open() as stream:
        controls = list(csv.DictReader(stream))
    require(Counter(map(key, controls)) == Counter(key(r) for r in base if mapping[r['case']]['after'] == 'raw'),
            'Incomplete mutation set')
    for i, control in enumerate(controls):
        require(control['result'] == 'rejected' and (folder / 'controls' / f'{i}.control').read_text() == control['mutation']
                and not (folder / 'controls' / f'{i}.log').exists(), f'Unverified mutation {key(control)}')
    mutations = {key(r): r['mutation'] for r in controls}
    catalog = {r['test']: r['sha256'] for r in rows('corpus')}
    receipts = {}
    for name in names:
        inputs, outputs, raw = [folder / sub / (name + '.jsonl') for sub in ['export', 'observed', 'raw_replies']]
        require(digest(inputs) == catalog[name], f'Stale trace {name}')
        requests, observed, actual = map(read_jsonl, [inputs, outputs, raw])
        check_replies(requests, observed)
        require(len(requests) == len(actual), f'Missing observation {name}')
        for request, reply, original in zip(requests, observed, actual):
            identity = (name, request['case'], str(request['step']))
            require(identity not in receipts and {**original, 'reads': reply['reads']} == reply, f'Wrong envelope {identity}')
            receipts[identity] = request, reply, original
    counts = Counter()
    with (folder / 'classification.csv').open('w') as output:
        writer = csv.writer(output, lineterminator='\n')
        writer.writerow([*base[0], 'kind', 'after', 'normalized_boolean_only', 'raw_sha256', 'mutation', 'reason'])
        for row in base:
            identity = key(row)
            request, reply, original = receipts[identity]
            review = mapping[row['case']]
            require(request['op'][0] == row['operation'], f'Wrong operation {identity}')
            before, after = review['kind'], review['after']
            if after == 'raw':
                require(original['reads'] and not only_booleans(original['reads']), f'Boolean adapter result {identity}')
            else:
                require(only_booleans(original['reads']) and len(original['reads']) == int(row['boolean_count'])
                        and original == reply, f'Changed API or projection {identity}')
            signature = hashlib.sha256(json.dumps(original, sort_keys=True).encode()).hexdigest()
            writer.writerow([*row.values(), before, after, only_booleans(reply['reads']), signature,
                             mutations.get(identity, ''), review['reason']])
            counts[before, after] += 1
    print('Verified', len(names), 'tests and', len(base), 'reviewed reply steps with', len(controls), 'negative controls')
    print(dict(counts))


if __name__ == '__main__':
    verify()
    directory = Path(sys.argv[1]).resolve()
    if sys.argv[2:] == ['--run']:
        run(directory)
    validate(directory)
