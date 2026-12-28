from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys

from behavior_scope import root, verify
from verify_behavior import check_log, check_replies, read_jsonl


def main():
    os.chdir(root)
    verify()
    folder = Path(sys.argv[1]).resolve()
    folder.mkdir()
    name = 'phase1_media::encryption_migration_handles_cross_device_rename_suspension_and_secondary_link_failure'
    exe, = [json.loads(line)['executable'] for line in subprocess.check_output([
        'cargo', 'test', '--offline', '--locked', '--test', 'conformance', '--no-run', '--message-format=json'
    ], text=True).splitlines() if json.loads(line).get('executable')]
    def run(index):
        path = folder / str(index)
        path.mkdir()
        for sub in ('observed', 'export'):
            (path / sub).mkdir()
        env = dict(os.environ, LLVM_PROFILE_FILE=os.devnull, POSTBOX_BACKEND='swift',
                   POSTBOX_EXPORT=str(path / 'export'), POSTBOX_OBSERVED=str(path / 'observed'))
        env.pop('POSTBOX_PROFILES', None)
        with (path / 'run.log').open('w') as output:
            return subprocess.run([exe, '--exact', name], env=env, stdout=output, stderr=subprocess.STDOUT).returncode
    with ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(run, range(8)))
    if any(results):
        raise SystemExit(f'Media load failures {results}')
    test = name.replace('::', '.')
    for i in range(8):
        path = folder / str(i)
        check_log((path / 'run.log').read_text(), [test])
        check_replies(*(read_jsonl(path / sub / (test + '.jsonl')) for sub in ('export', 'observed')))
    print('Eight simultaneous P1M07 comparisons passed')


if __name__ == '__main__':
    main()
