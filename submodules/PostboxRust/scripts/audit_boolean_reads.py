from collections import Counter
import csv
from pathlib import Path
import sys

from behavior_scope import rows, verify, digest
from verify_behavior import check_replies, read_jsonl, require


def audit(folder):
    verify()
    tasks = {r['id']: r['primary_task'] for r in rows('behaviors')}
    entries = []
    totals = Counter()
    for r in rows('corpus'):
        name = r['test']
        path = folder / 'export' / (name + '.jsonl')
        require(digest(path) == r['sha256'], f'Wrong trace {name}')
        requests = read_jsonl(path)
        replies = read_jsonl(folder / 'observed' / path.name)
        check_replies(requests, replies)
        for row in requests:
            op = row['op']
            if op[0] == 'interrupt':
                continue
            expected = row['expect']
            reads = expected['reads']
            if reads and all(isinstance(r, bool) for r in reads) and not expected['events']:
                entries.append([tasks[name], name, row['case'], row['step'], op[0],
                                op[1] if len(op) > 1 and isinstance(op[1], str) and len(op[1]) <= 48 else '',
                                len(reads)])
                totals[len(reads)] += 1
    with (folder / 'boolean-reads.csv').open('w') as output:
        writer = csv.writer(output, lineterminator='\n')
        writer.writerow(['domain', 'test', 'case', 'step', 'operation', 'argument', 'boolean_count'])
        writer.writerows(entries)
    print(len(entries), 'boolean-only reply steps in', len({r[1] for r in entries}), 'tests,', totals[1], 'single booleans')


if __name__ == '__main__':
    audit(Path(sys.argv[1]))
