import csv
from collections import Counter
from functools import lru_cache
import hashlib
import json
from pathlib import Path
import subprocess
import sys

from behavior_scope import digest, rows, verify
from extended import check, encode


def review():
    api = rows('api_evidence')
    traces = {r['test']: int(r['steps']) for r in rows('corpus')}
    check(len(api) == 1132, 'Wrong overload denominator')
    result = []
    for group in range(1, 11):
        entries = rows(f'overloads-{group}')
        low = (group - 1) * 113 + 1
        high = 1132 if group == 10 else group * 113
        check([r['id'] for r in entries] == list(map(str, range(low, high + 1))), f'Incomplete source group {group}')
        for r in entries:
            label = r['id']
            check(None not in r and all(r[k].strip() for k in ('inputs', 'checked', 'effects')), 'Missing review ' + label)
            check(r['status'] in ('complete', 'partial', 'unsupported', 'unresolved'), 'Unknown status ' + label)
            check(bool(r['gaps'].strip()) == (r['status'] != 'complete'), 'Missing or contradictory gap ' + label)
            if r['status'] in ('complete', 'partial'):
                check(r['rust_case'] in traces and 1 <= int(r['step']) <= traces[r['rust_case']], 'Unknown assertion ' + label)
            else:
                check(not r['rust_case'] and not r['step'], 'Unexpected evidence ' + label)
            decl = api[int(label) - 1]
            result.append(dict(r, **{k: decl[k] for k in ('file', 'line', 'symbol')}))
    limits = rows('overload-limits')
    check({r['id'] for r in limits} == {'505', '563', '587', '676', '677', '678', '784', '995', '1125'}
          and len(limits) == 9, 'Incomplete restrictions and unresolved partitions')
    for item in limits:
        check(item['partition'].strip() and item['reason'].strip() and
              item['status'] in ('unresolved', 'diagnostic-only', 'unsupported'), 'Invalid partition review')
        check(result[int(item['id']) - 1]['status'] != 'complete', 'Unsupported complete claim ' + item['id'])
    return result


def effects():
    catalog = {r['cases']: r['test'] for r in rows('corpus') if r['test'].startswith(('overload_effects.', 'filtered_pages.'))}
    api = rows('api_evidence')
    seen = set()
    for r in rows('overload-effects'):
        number = int(r['id'])
        check((number, r['case']) not in seen and 1 <= number <= len(api) and r['assertion'].strip(), 'Invalid supplemental link')
        seen.add((number, r['case']))
        decl = api[number - 1]
        yield dict(id=r['id'], file=decl['file'], line=decl['line'], symbol=decl['symbol'],
                   status='supplemental', checked=r['assertion'], rust_case=catalog[r['case']], step=r['step'])
    check(len(seen) == 52 and len({n for n, _ in seen}) == 36, 'Missing supplemental links')


def receipt(folder, test, sha):
    source = folder / 'export' / (test + '.jsonl')
    check(digest(source) == sha, 'Changed Rust contract ' + test)
    operations = [json.loads(line) for line in source.read_bytes().splitlines()]
    observed = [json.loads(line) for line in (folder / 'observed' / source.name).read_bytes().splitlines()]
    check(len(observed) == sum(r['op'][0] != 'interrupt' for r in operations), 'Reply count ' + test)
    replies = iter(observed)
    for r in operations:
        if r['op'][0] != 'interrupt':
            expected = dict(r['expect'], **{k: r[k] for k in ('version', 'case', 'step')})
            actual = next(replies)
            check(encode(actual) == encode(expected), 'Wrong observation ' + test)
            yield r, expected, actual
        else:
            yield r, None, None


def control_paths(reply):
    paths = []
    for key in ('reads', 'events'):
        paths.extend([f'/{key}/{i}' for i in range(len(reply[key]))] or ['/' + key])
    return paths + ['/status'] + (['/error'] if 'error' in reply else [])


def verify_overloads(folder):
    records = review()
    catalog = {r['test']: r['sha256'] for r in rows('corpus')}

    @lru_cache(maxsize=16)
    def trace(name):
        return list(receipt(folder, name, catalog[name]))

    selected = {}
    additions = list(effects())
    for row in records + additions:
        name = row['rust_case']
        if not name:
            continue
        index = int(row['step']) - 1
        req, expected, actual = trace(name)[index]
        check(actual is not None and req['op'][0] != 'restart', 'No ordinary reply ' + row['id'])
        key = name, index
        if key not in selected:
            selected[key] = (len(selected) + 1, expected, actual)
        if row['status'] == 'supplemental':
            check(actual['reads'] or actual['events'], 'Empty supplemental assertion ' + row['id'])
            row.update(inputs=encode(req['op']).decode(), effects=encode(actual).decode())
        row.update(case=req['case'], request_step=req['step'], operation=req['op'][0],
                   reply_sha256=hashlib.sha256(encode(actual)).hexdigest(), control_id=selected[key][0])
    check(selected, 'No assertion witnesses')
    data = b''.join(encode(record) + b'\n' for record in selected.values())
    output = subprocess.check_output(['cargo', 'run', '--locked', '--offline', '--quiet', '--example', 'overload_controls'], input=data)
    controls = list(map(json.loads, output.splitlines()))
    check(encode(controls) == encode([[i, control_paths(actual)] for i, _, actual in selected.values()]), 'Missing overload controls')
    with (folder / 'overload-controls.csv').open('w') as stream:
        writer = csv.writer(stream, lineterminator='\n')
        writer.writerow(['control_id', 'test', 'trace_row', 'rejected_paths'])
        for (name, index), (number, paths) in zip(selected, controls):
            writer.writerow([number, name, index + 1, ' '.join(paths)])
    with (folder / 'overload-evidence.csv').open('w') as stream:
        writer = csv.DictWriter(stream, fieldnames='id file line symbol status inputs checked effects gaps rust_case step case request_step operation reply_sha256 control_id'.split(), lineterminator='\n')
        writer.writeheader()
        writer.writerows(records + additions)
    print('Overload reviews', dict(Counter(r['status'] for r in records)), len(selected), 'distinct replies,',
          sum(len(p) for _, p in controls), 'rejected comparator changes')


if __name__ == '__main__':
    verify()
    verify_overloads(Path(sys.argv[1]))
