import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from behavior_scope import lock, root, verify
from verify_behavior import check_run, strict_gaps


def main():
    os.chdir(root)
    verify()
    env = dict(os.environ, CARGO_NET_OFFLINE='true', POSTBOX_BACKEND='swift', LLVM_PROFILE_FILE=os.devnull)
    for key in ('POSTBOX_EXPORT', 'POSTBOX_PROFILES', 'POSTBOX_OBSERVED', 'POSTBOX_STORE_GUARD', 'POSTBOX_CANDIDATE', 'POSTBOX_SEED_COUNT', 'POSTBOX_SEED_RESULTS', 'POSTBOX_PAGE_RESULTS', 'POSTBOX_PARTITIONS'):
        env.pop(key, None)
    parent = root / '.build'
    parent.mkdir(exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix='behavior.', dir=parent))
    print(f'Evidence directory {work}', flush=True)
    probe = work / 'swift/debug/PostboxProbe'
    env.update(CARGO_TARGET_DIR=str(work / 'rust'), POSTBOX_SWIFT=str(probe))
    shutil.copyfile(lock, work / 'scope')
    for name in ('export', 'observed', 'raw_replies', 'profiles', 'seeds', 'pages', 'partitions'):
        (work / name).mkdir()
    problems = []

    def execute(label, cmd, extra=None, output=None):
        print(label, flush=True)
        with (work / (output or label + '.log')).open('w') as out, (work / (label + '.err')).open('w') as err:
            result = subprocess.run(cmd, env={**env, **(extra or {})}, stdout=out, stderr=err)
        (work / (label + '.status')).write_text(str(result.returncode) + '\n')
        if result.returncode:
            problems.append(label)
            print(f'{label} failed, see {work}/{label}.err', file=sys.stderr)
        return result.returncode == 0

    def script(name, *args):
        return [sys.executable, '-B', f'scripts/{name}.py', *args]

    if not execute('baseline', script('baseline')):
        sys.exit('Stale baseline')
    fixture = root / 'TestSupport/adapter/FixturePeers.swift'
    original = root / '../Postbox/Tests/FixturePeers.swift'
    if fixture.exists() and fixture.read_bytes() != original.read_bytes():
        sys.exit('Local peer fixture differs from pinned Swift source')
    if not fixture.exists():
        shutil.copyfile(original, fixture)
    if not execute('build', ['swift', 'build', '--disable-automatic-resolution', '--package-path', 'TestSupport',
                            '--build-system', 'native', '--scratch-path', work / 'swift', '-j', '8',
                            '-Xswiftc', '-enable-testing', '-Xswiftc', '-profile-generate',
                            '-Xswiftc', '-profile-coverage-mapping']):
        sys.exit('Probe build failed')
    profiles = {'POSTBOX_PROFILES': str(work / 'profiles')}
    execute('conformance', script('parallel'), dict(profiles, POSTBOX_EXPORT=str(work / 'export'),
                                                   POSTBOX_OBSERVED=str(work / 'observed'), POSTBOX_RAW_REPLIES=str(work / 'raw_replies')))
    cargo = ['cargo', 'test', '--locked', '--test']
    execute('guards', cargo + ['swift_guards', '--', '--ignored', '--test-threads=2'], profiles)
    execute('regressions', cargo + ['regressions'])
    execute('page_crash', cargo + ['page_crash', '--', '--test-threads=2'], dict(POSTBOX_PAGE_RESULTS=str(work / 'pages')))
    execute('seeded', cargo + ['seeded', '--', '--test-threads=12'], dict(POSTBOX_SEED_RESULTS=str(work / 'seeds')))
    execute('seed_partitions', cargo + ['seed_partitions', '--', '--test-threads=3'], dict(POSTBOX_PARTITIONS=str(work / 'partitions')))
    execute('traces', script('report', work / 'export', 'resources/corpus.csv'))
    if execute('measure', script('measure', work / 'profiles', probe.parent)):
        execute('classify', script('classify'))
        execute('adjusted', ['cargo', 'run', '--locked', '--example', 'adjusted'])
        execute('progress', script('progress', '--strict'))
    execute('api', script('check_api_profiles', work / 'profiles', probe), output='api-profiles.csv')
    for name in ['verify_references', 'verify_public_api', 'verify_migrations', 'verify_storage_format']:
        execute(name, script(name, '--strict'))
    execute('skip-tests', ['cargo', 'test', '--locked', '--example', 'adjusted'])
    for name in ['test_verify_public_api', 'test_verify_behavior', 'faults']:
        execute(name, script(name))
    execute("group-controls", script("verify_groups", work / "groups", "--controls"))
    execute("group-results", script("verify_groups", work / "groups", work))
    execute('group-rejections', script('test_verify_groups', work / 'groups', work))
    execute('operator-controls', script('check_chat_operator', work / 'operator'))
    check_run(work)
    problems.extend(strict_gaps())
    if problems:
        sys.exit('Unresolved: ' + ', '.join(problems))


if __name__ == '__main__':
    main()
