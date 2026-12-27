import csv, hashlib, sys
from pathlib import Path

base = Path(__file__).resolve().parent.parent / 'Postbox'
with open('sources.csv') as f:
    paths = [row['source'] for row in csv.DictReader(f)]
paths += ['Package.swift', 'Tests/FixturePeers.swift']
fingerprints = {name: hashlib.sha256((base/name).read_bytes()).hexdigest() for name in paths}
manifest = Path('baseline.csv')
if sys.argv[1:] == ['--record']:
    with manifest.open('w') as f:
        writer = csv.writer(f,lineterminator='\n')
        writer.writerow(['path','sha256'])
        writer.writerows(sorted(fingerprints.items()))
else:
    with manifest.open() as f:
        old = {row['path']:row['sha256'] for row in csv.DictReader(f)}
    changed = sorted(k for k in old.keys() | fingerprints.keys() if old.get(k) != fingerprints.get(k))
    if changed:
        sys.exit(f'Swift reference changed. Review these paths before updating baseline.csv: {changed}')
    print(f'{len(fingerprints)} reference files verified')
