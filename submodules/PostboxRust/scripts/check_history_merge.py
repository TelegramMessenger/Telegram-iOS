import csv
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from behavior_scope import digest, rows, verify
from verify_behavior import check_log, check_replies, read_jsonl, require

name = 'history.history_interleaves_namespaces_above_anchor_without_duplicates'
source = Path('../Postbox/Sources/MessageHistoryViewState.swift').resolve()


def counts(probe, folder):
    marker, = folder.glob('*.completed')
    profile, = folder.glob('*.profraw')
    require(marker.read_text() == '"HV04":1' and profile.name.startswith(marker.stem + '-'), 'Wrong profile')
    merged = folder / 'merge.profdata'
    subprocess.run(['xcrun', 'llvm-profdata', 'merge', '-sparse', profile, '-o', merged], check=True)
    listing = subprocess.check_output(['xcrun', 'llvm-cov', 'show', probe, '-instr-profile', merged,
                                       '-show-instantiations=false', '-show-line-counts', '-use-color=false', source],
                                      text=True)
    hits = dict(re.findall(r'^\s*(587|588)\|\s*(\d+)\|', listing, re.M))
    require(set(hits) == {'587', '588'} and all(int(n) > 0 for n in hits.values()), f'Uncovered merge {hits}')
    return marker.stem, hits['587'], hits['588']


def run(root):
    verify()
    root.mkdir()
    probe = Path(os.environ['POSTBOX_SWIFT']).resolve(strict=True)
    spec, = [r for r in rows('corpus') if r['test'] == name]
    with Path('reports/comparisons.csv').open() as stream:
        reference, = [r for r in csv.DictReader(stream) if r['test'] == name]
    build = subprocess.check_output(['cargo', 'test', '--offline', '--locked', '--no-run',
                                     '--test', 'conformance', '--message-format=json'], text=True)
    binary, = [json.loads(line)['executable'] for line in build.splitlines() if json.loads(line).get('executable')]
    evidence = []
    for index in range(12):
        folder = root / str(index)
        folder.mkdir()
        env = dict(os.environ, POSTBOX_BACKEND='swift', POSTBOX_SWIFT=str(probe), LLVM_PROFILE_FILE=os.devnull)
        for key in ('EXPORT', 'OBSERVED', 'RAW_REPLIES', 'PROFILES'):
            path = folder / key
            path.mkdir()
            env['POSTBOX_' + key] = str(path)
        with (folder / 'stderr').open('w') as err:
            result = subprocess.run([binary, '--exact', name.replace('.', '::')], env=env,
                                    stdout=subprocess.PIPE, stderr=err, text=True)
        (folder / 'stdout').write_text(result.stdout)
        require(result.returncode == 0, f'Failed launch {index} in {folder}')
        check_log(result.stdout, [name])
        requests, replies, raw = [folder / sub / (name + '.jsonl') for sub in ('EXPORT', 'OBSERVED', 'RAW_REPLIES')]
        require(digest(requests) == spec['sha256'], 'Wrong input or oracle')
        require(digest(replies) == reference['observed_sha256'] and replies.read_bytes() == raw.read_bytes(),
                'Changed or normalized reply')
        require(check_replies(read_jsonl(requests), read_jsonl(replies))['replies'] == 4, 'Missing response')
        evidence.append([index, *counts(probe, folder / 'PROFILES'), digest(replies)])
    require(len({r[1] for r in evidence}) == len(evidence), 'Repeated Swift PID')
    with (root / 'launches.csv').open('w') as out:
        writer = csv.writer(out, lineterminator='\n')
        writer.writerow(['launch', 'pid', 'line587', 'line588', 'observed_sha256'])
        writer.writerows(evidence)
    print('Verified 12 distinct processes, both merge lines in every isolated profile and 48 exact replies')


if __name__ == '__main__':
    run(Path(sys.argv[1]).resolve())
