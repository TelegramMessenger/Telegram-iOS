from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import subprocess
import sys

from behavior_scope import verify
from verify_behavior import check_log, require


def main(folder):
    verify()
    folder.mkdir()
    build = subprocess.check_output(['cargo', 'test', '--offline', '--locked', '--test', 'cleanup_schedule',
                                     '--no-run', '--message-format=json'], text=True)
    exe, = [r['executable'] for r in map(json.loads, build.splitlines()) if r.get('executable')]

    def group(index):
        with (folder / f'schedule-{index}.log').open('w') as out, (folder / f'schedule-{index}.err').open('w') as err:
            return subprocess.run([exe, '--test-threads=3'], stdout=out, stderr=err).returncode

    with ThreadPoolExecutor(max_workers=4) as pool:
        codes = list(pool.map(group, range(4)))
    print('Concurrent exit codes', codes)
    require(codes == [0] * 4, 'Cleanup schedule failure')
    for index in range(4):
        log = (folder / f'schedule-{index}.log').read_text()
        check_log(log, ['release_after_both_stores_report_size', 'release_before_storage_open', 'release_before_cache_open'])
        print('Schedule group', index, log.strip().splitlines()[-1])


if __name__ == '__main__':
    main(Path(sys.argv[1]).resolve())
