import json
from pathlib import Path
import shutil
import sys
import tempfile

from verify_booleans import validate, verify


def check(source):
    verify()
    validate(source)
    with tempfile.TemporaryDirectory(dir=source.parent) as temp:
        folder = shutil.copytree(source, Path(temp) / 'evidence')

        def reject(name, substitute):
            path = folder / name
            before = path.read_text()
            after = substitute(before)
            if after == before:
                raise ValueError(f'Invalid test mutation {name}')
            if after is None:
                path.unlink()
            else:
                path.write_text(after)
            try:
                validate(folder)
            except (ValueError, FileNotFoundError, KeyError):
                print(f'Rejected change to {name}')
            else:
                raise ValueError(f'Accepted change to {name}')
            finally:
                path.write_text(before)

        case = 'adapted.array_record_preserves_three_mib_between_small_chunks.jsonl'
        reject('scope', lambda text: text + ' ')
        reject('log', lambda text: text.replace(' ... ok', ' ... ignored', 1))
        reject('log', lambda text: text.replace(' ... ok', ' ... FAILED', 1))
        reject('controls/0.control', lambda text: None)
        reject('controls/controls.csv', lambda text: text + text.splitlines()[1] + '\n')
        reject('controls/controls.csv', lambda text: text.replace('rejected', 'unverified', 1))
        reject('export/' + case, lambda text: text + '\n')
        reject('observed/' + case, lambda text: None)
        reject('observed/' + case, lambda text: json.dumps(dict(json.loads(text), reads=[False])))
        reject('raw_replies/' + case, lambda text: json.dumps(dict(json.loads(text), reads=[True])))
        reject('raw_replies/' + case, lambda text: json.dumps(dict(json.loads(text), case='A03')))


if __name__ == '__main__':
    check(Path(sys.argv[1]).resolve())
