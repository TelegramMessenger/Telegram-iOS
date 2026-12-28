import csv
import os
from pathlib import Path
import subprocess
import sys

from behavior_scope import digest, lock, rows, verify
from verify_behavior import check_log, check_replies, read_jsonl, require
from boolean_controls import main as controls


def inventory():
    cases = rows('nested-controls')
    names = {row['test'] for row in cases}
    expected = {row['test']: row for row in rows('corpus') if row['test'] in names}
    require(len(expected) == len(names) == 9 and len(cases) == 58, 'Incomplete nested inventory')
    for row in cases:
        spec = expected[row['test']]
        require(spec['cases'] == row['case'] and spec['steps'] == row['step'] == '1', 'Wrong control identity')
    return cases, expected


def run(folder):
    _, expected = inventory()
    folder.mkdir()
    (folder / 'scope').write_bytes(lock.read_bytes())
    env = dict(os.environ, POSTBOX_BACKEND='swift', LLVM_PROFILE_FILE=os.devnull)
    env.pop('POSTBOX_PROFILES', None)
    for key in ('export', 'observed', 'raw_replies'):
        (folder / key).mkdir()
        env['POSTBOX_' + key.upper()] = str(folder / key)
    for suite, args in [('cleanup_schedule', ['--test-threads=3']),
                        ('conformance', ['--test-threads=4', '--exact', *sorted(n.replace('.', '::') for n in expected)])]:
        with (folder / (suite + '.log')).open('w') as out, (folder / (suite + '.err')).open('w') as err:
            subprocess.run(['cargo', 'test', '--offline', '--locked', '--test', suite, '--', *args],
                           env=env, stdout=out, stderr=err, check=True)
    controls(folder / 'controls', nested=True)


def check(folder):
    cases, expected = inventory()
    require((folder / 'scope').read_bytes() == lock.read_bytes(), 'Stale nested scope')
    check_log((folder / 'cleanup_schedule.log').read_text(), [
        'release_after_both_stores_report_size', 'release_before_cache_open', 'release_before_storage_open'])
    check_log((folder / 'conformance.log').read_text(), expected.keys())
    for key in ('export', 'observed', 'raw_replies'):
        require({p.name for p in (folder / key).iterdir()} == {n + '.jsonl' for n in expected}, f'Wrong {key} set')
    with (folder / 'controls/controls.csv').open() as stream:
        evidence = list(csv.DictReader(stream))
    require(len(evidence) == len(cases), 'Incomplete negative controls')
    for index, (row, actual) in enumerate(zip(cases, evidence)):
        path = row['path']
        kind = 'snapshot at ' if path.endswith(':snapshot') else ''
        description = f'changed {kind}reads.{path}'
        wanted = dict(test=row['test'], case=row['case'], step=row['step'], mutation=description, result='rejected')
        require(wanted == actual and (folder / 'controls' / f'{index}.control').read_text() == description
                and not (folder / 'controls' / f'{index}.log').exists(), f'Unconfirmed control {index}')
    with (folder / 'nested.csv').open('w') as stream:
        writer = csv.writer(stream, lineterminator='\n')
        writer.writerow(['case', 'test', 'controls', 'trace_sha256', 'reply_sha256', 'raw_sha256'])
        for name, spec in sorted(expected.items()):
            paths = [folder / sub / (name + '.jsonl') for sub in ('export', 'observed', 'raw_replies')]
            require(digest(paths[0]) == spec['sha256'], f'Stale trace {name}')
            inputs, outputs, raw = map(read_jsonl, paths)
            check_replies(inputs, outputs)
            require(len(raw) == 1 and {**raw[0], 'reads': outputs[0]['reads']} == outputs[0], f'Wrong envelope {name}')
            selected = [row for row in cases if row['test'] == name]
            for row in selected:
                value = raw[0]['reads']
                for index in row['path'].split(':')[0].split('.'):
                    value = value[int(index)]
                require(not isinstance(value, (list, dict)), f'Expected a leaf for {row}')
            writer.writerow([spec['cases'], name, len(selected), *map(digest, paths)])
    print('Verified 9 baseline traces, 3 cleanup schedules and 58 rejected mutations')


if __name__ == '__main__':
    verify()
    directory = Path(sys.argv[1]).resolve()
    if sys.argv[2:] == ['--run']:
        run(directory)
    check(directory)
