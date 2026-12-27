from pathlib import Path
import csv
import hashlib
import os
import re
import subprocess
import tempfile

def read(path):
    with open(path) as f:
        return list(csv.DictReader(f))

exe = Path(os.environ['POSTBOX_SWIFT'])
source = Path(__file__).resolve().parents[2] / 'Postbox'
work = Path(os.environ['CARGO_TARGET_DIR']).parent
targets = read('resources/targets.csv')
corpus = read('resources/corpus.csv')
wanted = {case for row in targets for case in row['cases'].split('|') if case}
observed = set()
reports = []
for case in sorted(wanted):
    matches = [r for r in corpus if r['cases'] == case]
    if len(matches) != 1:
        raise SystemExit(f'Expected one trace for {case}')
    test = matches[0]['test']
    with tempfile.TemporaryDirectory(dir=work) as folder:
        path = Path(folder)
        export = path / 'traces'
        export.mkdir()
        env = dict(os.environ, POSTBOX_PROFILES=folder, POSTBOX_EXPORT=str(export))
        subprocess.run(['cargo', 'test', '--offline', '--locked', '--test', 'conformance',
                        test.replace('.', '::'), '--', '--exact'], env=env, check=True)
        if hashlib.sha256((export / f'{test}.jsonl').read_bytes()).hexdigest() != matches[0]['sha256']:
            raise SystemExit(f'Unexpected trace change for {case}')
        raw = [p for p in path.glob('*.profraw') if p.stat().st_size]
        completed = {p.stem for p in path.glob('*.completed')}
        if not raw or len(raw) != len(completed) or {p.name.split('-')[0] for p in raw} != completed:
            raise SystemExit(f'Incomplete profiles for {case}')
        profile = path / 'run.profdata'
        subprocess.run(['xcrun', 'llvm-profdata', 'merge', '-sparse', *raw, '-o', profile], check=True)
        for name in sorted({r['source'] for r in targets if case in r['cases'].split('|')}):
            report = subprocess.check_output(['xcrun', 'llvm-cov', 'show', exe, '-instr-profile', profile,
                '-show-instantiations=false', '-show-line-counts', '-use-color=false', source / name], text=True)
            hits = {n for n, c in re.findall(r'^\s*(\d+)\|\s*([^| ]+)\|', report, re.M) if c != '0'}
            lines = [r['line'] for r in targets if r['source'] == name and r['line'] in hits]
            observed.update((name, line) for line in lines)
            reports.append([case, test, name, ' '.join(lines)])

with open('reports/individual.csv', 'w') as f:
    writer = csv.writer(f, lineterminator='\n')
    writer.writerow(['case', 'test', 'source', 'lines'])
    writer.writerows(reports)
print(f'{len(observed)}/{len(targets)} original unresolved lines executed in isolated cases')
for row in targets:
    if row['cases'] and (row['source'], row['line']) not in observed:
        raise SystemExit(f"Expected hit missing at {row['source']}:{row['line']}")
