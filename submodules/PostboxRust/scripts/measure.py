import csv, json, re, subprocess, sys
from pathlib import Path

directory = Path(sys.argv[1])
debug = Path(sys.argv[2])
base = Path(__file__).resolve().parents[2] / 'Postbox'
with open('resources/sources.csv') as f:
    rows = list(csv.DictReader(f))
known = {(base / r['source']).resolve() for r in rows}
built = {Path(p).resolve() for p in (debug/'Postbox.build/sources').read_text().splitlines()}
found = {p.resolve() for p in (base/'Sources').rglob('*.swift')}
if built != known or known != found or len(known) != len(rows):
    sys.exit(f'Source mismatch {built ^ known} {known ^ found}')
raw = [p for p in directory.glob('*.profraw') if p.stat().st_size]
completed = {p.stem for p in directory.glob('*.completed')}
if not completed or {p.name.split('-')[0] for p in raw} != completed or len(raw) != len(completed):
    sys.exit('Missing, unexpected or duplicate process profiles')
print(f'{len(completed)} verified Swift process profiles')
guards = {p.stem for p in directory.glob('*.completed') if p.read_text().startswith('Postbox/')}
ordinary = [p for p in raw if p.name.split('-')[0] not in guards]
diagnostics = [p for p in raw if p.name.split('-')[0] in guards]
if not ordinary:
    sys.exit('No conformance profiles')

def merge(paths, target):
    inputs = directory / 'profiles.txt'
    inputs.write_text(''.join(f'{path.resolve()}\n' for path in paths))
    subprocess.run(['xcrun','llvm-profdata','merge','-sparse',f'--input-files={inputs}','-o',target],check=True)

def line_counts(profile):
    report = subprocess.check_output(['xcrun','llvm-cov','show',debug/'PostboxProbe','-instr-profile',profile,
                                      '-show-instantiations=false','-show-line-counts','-use-color=false',base/'Sources'],text=True)
    files = {}
    current = None
    for line in report.splitlines():
        if line.startswith('/') and line.endswith('.swift:'):
            current = Path(line[:-1]).resolve()
            if current not in known:
                sys.exit(f'Unknown source {current}')
            files.setdefault(current, {})
        elif match := re.match(r'^\s*(\d+)\|\s*([^| ]+)\|',line):
            number, counter = match.groups()
            if not re.fullmatch(r'[0-9]+(?:[.][0-9]+)?[kMGTPE]?',counter):
                sys.exit(f'Unknown counter {counter}')
            files[current][int(number)] = files[current].get(int(number), False) or counter != '0'
    return files

profile = directory / 'run.profdata'
regular_profile = directory / 'conformance.profdata' if diagnostics else profile
merge(ordinary, regular_profile)
regular = line_counts(regular_profile)
if diagnostics:
    merge([regular_profile, *diagnostics], profile)
    files = line_counts(profile)
else:
    files = regular
if files.keys() != regular.keys() or any(files[path].keys() != regular[path].keys() for path in files):
    sys.exit('Guard run changed the set of mapped source lines')
for path in regular:
    if any(hit and not files[path][n] for n, hit in regular[path].items()):
        sys.exit(f'Coverage lost while merging guards for {path}')
summary = json.loads(subprocess.check_output([
    'xcrun', 'llvm-cov', 'export', debug/'PostboxProbe', '-instr-profile', profile,
    '-summary-only', base/'Sources'
]))['data'][0]
if {Path(row['filename']).resolve() for row in summary['files']} != set(files):
    sys.exit('LLVM summary and source listing disagree')
metrics = {key: {field: summary['totals'][key][field] for field in ('count','covered')}
           for key in ('functions','regions','branches')}
metrics['guard_processes'] = len(guards)
metrics['conformance_lines'] = {'covered': sum(sum(lines.values()) for lines in regular.values()),
                                'count': sum(len(lines) for lines in regular.values())}
Path('reports/metrics.json').write_text(json.dumps(metrics, indent=2)+'\n')
total = hits = 0
missing = []
for r in rows:
    counters = files.get((base/r['source']).resolve(), {})
    counts = dict(count=len(counters), covered=sum(counters.values()))
    if not counts or not counts['count']:
        missing.append(r['source'])
        r['measurement'] = 'review-no-counters'
        continue
    total += counts['count']
    hits += counts['covered']
    r.update(measurement='swift-debug',executable_lines=counts['count'],missed_lines=counts['count']-counts['covered'],evidence='Rust conformance and Swift guards' if sum(regular[(base/r['source']).resolve()].values()) < counts['covered'] else 'Rust conformance suite')
if not hits:
    sys.exit('No Postbox lines hit')
with open('reports/coverage.csv','w') as f:
    writer = csv.DictWriter(f,fieldnames=list(rows[0]),lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)
print(f'{hits}/{total} mapped lines ({100*hits/total:.2f}%), {total-hits} missed, {len(missing)} files without counters',*missing,sep='\n')

def compress(numbers):
    ranges = []
    for n in sorted(numbers):
        if ranges and ranges[-1][1] + 1 == n:
            ranges[-1][1] = n
        else:
            ranges.append([n, n])
    return ' '.join(str(a) if a == b else f'{a}-{b}' for a,b in ranges)

with open('reports/misses.csv','w') as f:
    writer = csv.writer(f,lineterminator='\n')
    writer.writerow(['task','source','missed','line_ranges','unhit_explicit_traps'])
    for r in sorted(rows, key=lambda r:-int(r['missed_lines'] or 0)):
        path = (base/r['source']).resolve()
        lines = path.read_text().splitlines()
        gaps = [n for n,hit in files.get(path,{}).items() if not hit]
        traps = [n for n in gaps if re.match(r'^\s*(preconditionFailure|fatalError|assertionFailure)\(', lines[n-1])]
        if gaps or not files.get(path):
            writer.writerow([r['task'],r['source'],r['missed_lines'],compress(gaps),compress(traps)])

with open('resources/targets.csv') as f:
    targets = list(csv.DictReader(f))
if len(targets) != 46 or len({(r['source'], r['line']) for r in targets}) != 46:
    sys.exit('Expected the 46 distinct lines from the original unresolved set')
with open('resources/corpus.csv') as f:
    case_ids = {case for row in csv.DictReader(f) for case in row['cases'].split('|')}
target_hits = 0
for row in targets:
    path = (base / row['source']).resolve()
    number = int(row['line'])
    if number not in files.get(path, {}):
        sys.exit(f"Target no longer mapped: {path}:{number}")
    if row['cases'] and not set(row['cases'].split('|')) <= case_ids:
        sys.exit(f"Missing target case for {path}:{number}")
    hit = files[path][number]
    target_hits += int(hit)
    row['result'] = 'hit' if hit else 'missed'
with open('reports/target-results.csv','w') as f:
    writer = csv.DictWriter(f,fieldnames=['source','line','result','cases','evidence'],lineterminator='\n')
    writer.writeheader()
    writer.writerows(targets)
print(f'{target_hits}/{len(targets)} original unresolved lines executed')
