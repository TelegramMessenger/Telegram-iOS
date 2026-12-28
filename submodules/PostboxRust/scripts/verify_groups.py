import csv
import hashlib
import json
from pathlib import Path
import sys

from behavior_scope import digest, lock, rows, verify
from boolean_controls import main as controls
from verify_behavior import check_log, check_replies, read_jsonl, require


def inventory():
    verify()
    groups = rows('adapter-groups')
    catalog = {r['test']: r for r in rows('corpus')}
    require([r['id'] for r in groups] == [f'NI-{i:03}' for i in range(9, 127)], 'Missing or repeated adapter group')
    for r in groups:
        require(r['status'] in ('converted', 'api', 'open') and r['reason'].strip(), f'Unreviewed group {r}')
        require(Path(r['adapter_file']).is_file(), f'Missing adapter {r}')
        if r['status'] != 'open':
            require(r['case'] in catalog[r['test']]['cases'].split('|'), f'Unlinked case {r}')
            require(r['operation'] in catalog[r['test']]['commands'].split('|'), f'Unlinked operation {r}')
            require(1 <= int(r['step']) <= int(catalog[r['test']]['steps']), f'Invalid step {r}')
            require(r['path'] and all(p.isdigit() for p in r['path'].split(':')[0].split('.')), f'Invalid control {r}')
    linked = [r for r in groups if r['status'] != 'open']
    require(len(linked) == len({(r['test'], r['case'], r['step'], r['path']) for r in linked}), 'Duplicate intervention')
    return linked, catalog


def intervene(folder):
    linked, _ = inventory()
    folder.mkdir()
    (folder / 'scope').write_bytes(lock.read_bytes())
    controls(folder / 'controls', groups=linked)


def validate(folder, evidence):
    linked, catalog = inventory()
    for root in (folder, evidence):
        require((root / 'scope').read_bytes() == lock.read_bytes(), 'Stale source or group evidence')
    require((evidence / 'conformance.status').read_text().strip() == '0', 'Failed conformance suite')
    check_log((evidence / 'conformance.log').read_text(), {r['id'] for r in rows('behaviors')}, 3)
    with (folder / 'controls/controls.csv').open() as stream:
        mutations = list(csv.DictReader(stream))
    require(len(mutations) == len(linked), 'Missing controls')
    receipts = []
    require(len(list((folder / 'controls').glob('*.control'))) == len(linked), 'Unexpected control markers')
    for i, (group, actual) in enumerate(zip(linked, mutations)):
        name, case, step = group['test'], group['case'], int(group['step'])
        location = group['path']
        kind = 'snapshot at ' if location.endswith(':snapshot') else ''
        change = f'changed {kind}reads.{location}'
        require(actual == dict(test=name, case=case, step=str(step), mutation=change, result='rejected')
                and (folder / 'controls' / f'{i}.control').read_text() == change
                and not (folder / 'controls' / f'{i}.log').exists(), f'Unverified mutation {group}')
        paths = [evidence / sub / (name + '.jsonl') for sub in ['export', 'observed', 'raw_replies']]
        require(digest(paths[0]) == catalog[name]['sha256'], f'Changed trace {name}')
        requests, replies, raw = map(read_jsonl, paths)
        check_replies(requests, replies)
        request, reply, original = [[r for r in rows if r['case'] == case and r['step'] == step] for rows in (requests, replies, raw)]
        require(len(request) == len(reply) == len(original) == 1, f'No unique observation for {name}/{step}')
        require(request[0]['op'][0] == group['operation'], f'Wrong operation {group}')
        require({**original[0], 'reads': reply[0]['reads']} == reply[0], f'Wrong envelope {name}')
        leaf = original[0]['reads']
        for index in location.split(':')[0].split('.'):
            leaf = leaf[int(index)]
        raw_hash = hashlib.sha256(json.dumps(original[0], sort_keys=True).encode()).hexdigest()
        receipts.append([group['id'], group['status'], name, case, step, location, type(leaf).__name__,
                         raw_hash, digest(paths[0]), digest(paths[1]), actual['result']])
    ledger = folder / 'receipts.csv'
    if ledger.exists():
        with ledger.open() as stream:
            old = list(csv.reader(stream))[1:]
        require(old == [[str(value) for value in row] for row in receipts], 'Changed raw or compared receipts')
    with ledger.open('w') as stream:
        writer = csv.writer(stream, lineterminator='\n')
        writer.writerow(['id', 'status', 'test', 'case', 'step', 'path', 'type', 'raw_reply_sha256',
                         'trace_sha256', 'compared_file_sha256', 'mutation'])
        writer.writerows(receipts)
    print('Verified', len(receipts), 'adapter groups and individual rejected mutations in', len({r[2] for r in receipts}), 'tests')
    if len(receipts) < 118:
        raise SystemExit(f'{118 - len(receipts)} adapter groups remain open')


if __name__ == '__main__':
    directory = Path(sys.argv[1]).resolve()
    if sys.argv[2:] == ['--controls']:
        intervene(directory)
    else:
        validate(directory, Path(sys.argv[2]).resolve())
