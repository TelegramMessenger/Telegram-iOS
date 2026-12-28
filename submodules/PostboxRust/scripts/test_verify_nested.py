from pathlib import Path
import csv
import json
import shutil
import sys
import tempfile

from verify_nested import check, verify


def exercise(source):
    verify()
    check(source)
    with tempfile.TemporaryDirectory(dir=source.parent) as tmp:
        folder = shutil.copytree(source, Path(tmp) / 'receipts')

        def reject(file, mutation):
            path = folder / file
            original = path.read_text()
            changed = mutation(original)
            if changed == original:
                raise ValueError(f'Empty mutation for {file}')
            path.write_text(changed)
            try:
                check(folder)
            except (ValueError, KeyError, IndexError, TypeError):
                print(f'Rejected mutation for {file}')
            else:
                raise ValueError(f'Accepted mutation for {file}')
            finally:
                path.write_text(original)

        with (folder / 'nested.csv').open() as stream:
            name = next(row['test'] for row in csv.DictReader(stream) if row['case'] == 'P2A44') + '.jsonl'
        reject('scope', lambda text: text + '\n')
        reject('cleanup_schedule.log', lambda text: text.replace(' ... ok', ' ... ignored', 1))
        reject('conformance.log', lambda text: text.replace(' ... ok', ' ... FAILED', 1))
        reject('controls/0.control', lambda text: 'different control')
        reject('controls/controls.csv', lambda text: text.replace('rejected', 'unverified', 1))
        reject('controls/controls.csv', lambda text: text + text.splitlines()[1] + '\n')
        reject('export/' + name, lambda text: text + ' ')
        reject('observed/' + name, lambda text: json.dumps(dict(json.loads(text), reads=[2])))
        reject('raw_replies/' + name, lambda text: json.dumps(dict(json.loads(text), reads=[True])))
        reject('raw_replies/' + name, lambda text: json.dumps(dict(json.loads(text), step=2)))


if __name__ == '__main__':
    exercise(Path(sys.argv[1]).resolve())
