import csv
import json
import os
from pathlib import Path
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor


def change(case, reads):
    if case == 'A02':
        middle = reads[0]['values'][1]
        data = middle['data']
        i = len(data) // 2
        middle['data'] = data[:i] + ('A' if data[i] != 'A' else 'B') + data[i+1:]
        return 'changed middle payload byte'
    if case == 'A03':
        reads[1] = reads[0]
        return 'accepted damaged record'
    if case == 'E03':
        reads[2][1][1] = str(int(reads[2][1][1])+1)
        return 'different alias inode'
    if case == 'P2D62':
        reads[1][1] = str(int(reads[1][1])+1)
        return 'inconsistent hash'
    if case == 'P1-D02-open-trystep-failures':
        reads[1][2] = reads[1][2][:1]
        return 'missing busy retry'
    if case == 'P2A44':
        reads[0][0][0][0] = False
        return 'failed first operation'
    if case == 'P2MB73':
        reads[2][150] = '00'
        return 'wrong rollback row'
    if case == 'P2MB78':
        reads[2][1] = 0
        return 'incorrect key probe result'
    if case == 'P2MB43':
        reads[2][1][1] = False
        return 'overlapping scans'
    if case == 'P2MB81':
        reads[9] += 1
        return 'changed reopened row count'
    if case.startswith('P2MB') and case[-2:] in ('37','38','39','40','41'):
        reads[0] = 0
        return 'no completed scan'
    if case == 'media-cache':
        reads[0] += '.stale'
        return 'stale cache callback path'
    if case == 'P2MB53':
        reads[1] += '.new'
        return 'different lease path'
    replacements = {
        'audit-chat-validation': (0, [[0, 0]]), 'D11-CHECK-RELEASED-OWNER': (0, [True, False]),
        'P1CTX-07': (2, [0, 0]), 'P1M04': (3, 0), 'P1-D02-slow-probe-warning': (1, []),
        'P1-D02-open-fresh-recovery': (2, [True, True, []]), 'P1-D02-open-probe-unavailable': (0, [False, []]),
        'P2C-MCI-05': (2, 3), 'P4API03': (7, 'SQL error other'), 'WAL-PATH': (1, 0),
        'P2A15': (0, 'timeout'), 'P2A22': (0, 'timeout'), 'P2A23': (0, 'timeout'),
        'P2A31': (0, 'ordinary-file'), 'P2A37': (2, []), 'P2A47': (0, '00'),
        'P2A48': (1, '00'), 'P2A52': (2, 0), 'P2A54': (3, '00'), 'P2A56': (1, '00'),
        'P2A62': (0, []), 'P2A71': (3, '00'), 'P2MB24': (1, 'success'),
        'P2MB35': (1, 0), 'P2MB36': (2, 17), 'P2MB44': (2, []), 'P2MB46': (2, ['NSCocoaErrorDomain', 516]),
        'P2MB47': (1, '00'), 'P2MB51': (1, None), 'P2MB54': (5, 1),
        'P2MB58': (3, ['NSCocoaErrorDomain', 516]), 'P2MB60': (1, '00'), 'P2MB63': (1, 'wrong path'),
    }
    index, wrong = replacements[case]
    reads[index] = wrong
    return f'wrong reads[{index}]'


def perturb(reads, location):
    path, _, kind = location.partition(':')
    indices = [int(part) for part in path.split('.')]
    target = reads
    for index in indices[:-1]:
        target = target[index]
    last = indices[-1]
    value = target[last]
    if kind == 'snapshot':
        root = Path(sys.argv[1]).resolve()
        snapshot = root / value
        if snapshot.resolve().parent != root or snapshot.is_symlink() or not snapshot.name.startswith('p2mb'):
            raise ValueError('Expected an isolated snapshot')
        with snapshot.open('r+b') as stream:
            byte = stream.read(1)
            stream.seek(0)
            stream.write(bytes([byte[0] ^ 1]))
        return f'changed snapshot at reads.{location}'
    if kind == 'wal':
        target[last] = 0 if value else 1
    elif kind == 'blank':
        target[last] = ''
    elif kind == 'zero':
        target[last] = 0
    elif kind == 'empty':
        target[last] = []
    elif kind == 'null':
        target[last] = None
    elif kind == 'reserved':
        target[last] = value[:144] + '01' + value[146:]
    elif type(value) is bool:
        target[last] = not value
    elif type(value) in (int, float):
        target[last] = value + 1
    elif isinstance(value, str) and value:
        middle = len(value) // 2
        target[last] = value[:middle] + ('1' if value[middle] == '0' else '0') + value[middle + 1:]
    elif value is None:
        target[last] = 99
    else:
        raise ValueError(f'Unsupported control at {location}')
    return f'changed reads.{location}'


def proxy():
    response = subprocess.run([os.environ['REAL_PROBE'], *sys.argv[1:]], input=sys.stdin.buffer.read(),
                              stdout=subprocess.PIPE, check=True)
    for line in response.stdout.splitlines():
        row = json.loads(line)
        if row['case'] == os.environ['TARGET_CASE'] and row['step'] == int(os.environ['TARGET_STEP']):
            before = json.dumps(row['reads'])
            path = os.environ.get('NESTED_LOCATION')
            description = perturb(row['reads'], path) if path else change(row['case'], row['reads'])
            if before == json.dumps(row['reads']) and not path.endswith(':snapshot'):
                raise ValueError('Control did not change the observation')
            with Path(os.environ['CONTROL_FILE']).open('x') as stream:
                stream.write(description)
        print(json.dumps(row, separators=(',', ':'), ensure_ascii=False))


def main(output, nested=False, groups=None):
    from behavior_scope import rows, verify
    from verify_behavior import require
    verify()
    output = output.resolve()
    output.mkdir()
    wrapper = output / 'mutate'
    wrapper.write_text('#!/usr/bin/env python3\n' + Path(__file__).read_text())
    wrapper.chmod(0o700)
    table = {r['case']: r for r in rows('boolean-contracts')}
    if groups is not None:
        cases = groups
    elif nested:
        cases = rows('nested-controls')
        require({r['case'] for r in cases} == {'P2A44', 'P2MB44', 'P2MB75', 'P2MB76', 'P2MB77',
                                              'P2MB79', 'P2MB80', 'P2MB83', 'P2MB84'}, 'Missing nested case')
        require(len({(r['case'], r['path']) for r in cases}) == len(cases), 'Duplicate nested control')
    else:
        cases = [r for r in rows('boolean-baseline') if table[r['case']]['after'] == 'raw']
        require(len(cases) == 62, 'Unexpected boolean inventory')
    exe, = [json.loads(line)['executable'] for line in subprocess.check_output([
        'cargo', 'test', '--offline', '--locked', '--test', 'conformance', '--no-run', '--message-format=json'
    ], text=True).splitlines() if json.loads(line).get('executable')]
    def run(item):
        index, row = item
        name = row['test'].replace('.', '::')
        marker = output / f'{index}.control'
        env = dict(os.environ, POSTBOX_SWIFT=str(wrapper), REAL_PROBE=os.environ['POSTBOX_SWIFT'],
                   TARGET_CASE=row['case'], TARGET_STEP=row['step'], CONTROL_FILE=str(marker),
                   NESTED_LOCATION=row.get('path', ''),
                   POSTBOX_BACKEND='swift', LLVM_PROFILE_FILE=os.devnull)
        for key in ('POSTBOX_OBSERVED', 'POSTBOX_EXPORT', 'POSTBOX_PROFILES', 'POSTBOX_RAW_REPLIES'):
            env.pop(key, None)
        result = subprocess.run([exe, '--exact', name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
        log = result.stdout.decode(errors='replace')
        passed = (marker.exists() and result.returncode == 101 and 'panicked at tests/' in log
                  and f'test {name} ... FAILED' in log and '0 passed; 1 failed;' in log
                  and not any(s in log for s in ['timeout at batch', 'Traceback (most recent call last)', 'signal: ', 'exit status: ']))
        if not passed:
            (output / f'{index}.log').write_bytes(result.stdout)
        return [row['test'], row['case'], row['step'], marker.read_text() if marker.exists() else 'missing',
                'rejected' if passed else 'unverified']
    with ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(run, enumerate(cases)))
    with (output / 'controls.csv').open('w') as stream:
        writer = csv.writer(stream, lineterminator='\n')
        writer.writerow(['test', 'case', 'step', 'mutation', 'result'])
        writer.writerows(results)
    require(len(results) == len(cases) and all(r[-1] == 'rejected' for r in results), 'Unverified controls')
    print(len(results), 'real responses changed individually and rejected by Rust')


if __name__ == '__main__':
    if Path(sys.argv[0]).name == 'mutate':
        proxy()
    else:
        main(Path(sys.argv[1]), sys.argv[2:] == ['--nested'])
