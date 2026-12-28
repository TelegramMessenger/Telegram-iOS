import csv
import json
from pathlib import Path
import shutil
import sys
import tempfile

from verify_groups import validate


def exercise(source, evidence):
    validate(source, evidence)
    with tempfile.TemporaryDirectory(dir=source.parent) as tmp:
        work = Path(tmp)
        groups = shutil.copytree(source, work / 'groups')
        with (source / 'receipts.csv').open() as stream:
            rows = list(csv.DictReader(stream))
        for name in ('scope', 'conformance.log', 'conformance.status'):
            shutil.copyfile(evidence / name, work / name)
        for name in ('export', 'observed', 'raw_replies'):
            (work / name).mkdir()
            for test in {row['test'] for row in rows}:
                file = name + '/' + test + '.jsonl'
                shutil.copyfile(evidence / file, work / file)

        def reject(file, edit):
            path = work / file
            original = path.read_text()
            changed = edit(original)
            if original == changed:
                raise ValueError(f'No change to {file}')
            path.write_text(changed)
            try:
                validate(groups, work)
            except (ValueError, KeyError, IndexError, TypeError):
                print(f'Rejected change to {file}')
            else:
                raise ValueError(f'Accepted change to {file}')
            finally:
                path.write_text(original)

        def change_leaf(text):
            data = list(map(json.loads, text.splitlines()))
            data[1]['reads'][3][1] += 1
            return ''.join(json.dumps(line) + '\n' for line in data)

        name = rows[0]['test'] + '.jsonl'
        reject('groups/scope', lambda text: text + '\n')
        reject('scope', lambda text: text + '\n')
        reject('conformance.status', lambda text: '1')
        reject('conformance.log', lambda text: text.replace(' ... ok', ' ... ignored', 1))
        reject('conformance.log', lambda text: text.replace(' ... ok', ' ... FAILED', 1))
        reject('groups/controls/0.control', lambda text: text + 'x')
        reject('groups/controls/controls.csv', lambda text: text.replace('rejected', 'unverified', 1))
        reject('groups/controls/controls.csv', lambda text: text + text.splitlines()[1] + '\n')
        reject('export/' + name, lambda text: text + ' ')
        reject('observed/' + name, lambda text: text.splitlines()[0] + '\n')
        reject('raw_replies/' + name, lambda text: text.splitlines()[0] + '\n')
        reject('raw_replies/' + name, change_leaf)
        reject('groups/receipts.csv', lambda text: text.replace('NI-009', 'NI-010', 1))


if __name__ == '__main__':
    exercise(*(Path(value).resolve() for value in sys.argv[1:]))
