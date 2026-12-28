from copy import deepcopy
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from extended import pages, seed_record, verify_pages


def rejected(check, label):
    try:
        check()
    except ValueError:
        return
    raise ValueError(f'Accepted mutation {label}')


def main(folder):
    verify_pages(folder)
    with TemporaryDirectory(dir=folder) as scratch:
        root = Path(scratch)
        directory = root / 'pages'
        directory.mkdir()
        for original in (folder / 'pages').iterdir():
            (directory / original.name).write_bytes(original.read_bytes())
        for name in pages:
            path = directory / (name + '.crash-inspect.json')
            original = path.read_bytes()
            for index, replacement in [(0, -1), (1, 0), (2, []), (3, []), (4, []), (5, ['stale']),
                                       (6, ['stale']), (7, 'ff'), (-1, None)]:
                record = json.loads(original)
                record[2]['reads'][index] = replacement
                path.write_text(json.dumps(record))
                rejected(lambda: verify_pages(root), (name, index))
            path.write_bytes(original)
            marker = directory / (name + '.crash-migrate.json')
            original = marker.read_bytes()
            record = json.loads(original)
            record[1] = 0
            marker.write_text(json.dumps(record))
            rejected(lambda: verify_pages(root), name)
            marker.write_bytes(original)
    print('50 exit, metadata, row, key-set, temporary-table and neighbor mutations rejected')
    for number in range(1, 16):
        path = folder / 'seeds' / f'D{number:02}.jsonl'
        with path.open() as stream:
            original = json.loads(next(stream))
        seed_record(original, number, 0)
        for kind in ['missing', 'extra', 'reordered', 'wrong-status', 'missing-read', 'extra-event']:
            row = deepcopy(original)
            replies = row['observed']
            if kind == 'missing':
                replies.pop()
            elif kind == 'extra':
                replies.append(replies[0])
            elif kind == 'reordered':
                replies.reverse()
            elif kind == 'wrong-status':
                replies[0]['status'] = 'error'
            elif kind == 'missing-read':
                replies[row['control']]['reads'] = []
            else:
                replies[0]['events'].append('wrong')
            rejected(lambda: seed_record(row, number, 0), (number, kind))
    print('90 missing, extra, reordered, status, read and event mutations rejected')


if __name__ == '__main__':
    main(Path(sys.argv[1]))
