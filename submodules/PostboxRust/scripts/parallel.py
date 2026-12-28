import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

cargo = ['cargo', 'test', '--locked', '--test', 'conformance', '--']
long_filters = ['five_minute_lock_timeout', 'corelast::periodic_trim_', 'corelast::cancelled_reindex_']
disk_filters = ['mediaaudit::mediaaudit_low_impact_index_removes_binary_and_stale_ids_across_pages',
                'phase1_media::encryption_migration_handles_cross_device_rename_suspension_and_secondary_link_failure']
other_filters = [arg for name in long_filters + disk_filters for arg in ('--skip', name)]


def discover(filters):
    output = subprocess.check_output(cargo + ['--list', *filters], text=True)
    return {line[:-6] for line in output.splitlines() if line.endswith(': test')}


def run(name, filters, count, threads):
    result = subprocess.run(cargo + [f'--test-threads={threads}', *filters],
                            stdout=subprocess.PIPE, stderr=None, text=True)
    print(result.stdout, flush=True)
    if result.returncode or not re.search(rf'^test result: ok\. {count} passed; 0 failed; 0 ignored; 0 measured;', result.stdout, re.M):
        return f'{name} failed or incomplete, expected {count}'


def main():
    if not os.environ.get('POSTBOX_EXPORT') or any(Path(os.environ['POSTBOX_EXPORT']).glob('*.jsonl')):
        sys.exit('Set POSTBOX_EXPORT to an empty trace directory')
    all_tests = discover([])
    slow = discover(long_filters)
    other = discover(other_filters)
    disk = discover(disk_filters)
    groups = (slow, other, disk)
    if not all(groups) or sum(map(len, groups)) != len(all_tests) or set.union(*groups) != all_tests:
        sys.exit('The three groups must partition all discovered conformance tests')
    disk_error = run('serial disk tests', disk_filters, len(disk), 1)
    print(f'Running {len(slow)} timed tests alongside {len(other)} other tests', flush=True)
    with ThreadPoolExecutor(max_workers=2) as pool:
        timers = pool.submit(run, 'timed tests', long_filters, len(slow), len(slow))
        remaining = pool.submit(run, 'other tests', other_filters, len(other), 6)
        errors = [e for e in (disk_error, remaining.result(), timers.result()) if e]
    if errors:
        sys.exit('\n'.join(errors))
    print(f'All {len(all_tests)} conformance tests passed exactly once')


if __name__ == '__main__':
    main()
