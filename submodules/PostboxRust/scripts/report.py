from pathlib import Path
import csv, hashlib, json, sys

source = Path(sys.argv[1])
paths = sorted(source.glob('*.jsonl'))
if not paths:
    sys.exit("No trace exports")
registry = []
operations = {}
for path in paths:
    data = path.read_bytes()
    rows = [json.loads(x) for x in data.splitlines()]
    for n, row in enumerate(rows):
        if row['version'] != 1 or (row['step'] != 1 and (not n or row['step'] != rows[n-1]['step']+1 or row['case'] != rows[n-1]['case'])):
            sys.exit(f'Invalid sequence in {path}:{n+1}')
    requests = json.dumps([row['op'] for row in rows], sort_keys=True).encode()
    key = hashlib.sha256(requests).digest()
    if key in operations:
        sys.exit(f'Duplicate operations in {operations[key]} and {path.stem}')
    operations[key] = path.stem
    ids = sorted({r['case'] for r in rows})
    domains = sorted({r['op'][0] for r in rows} - {'restart'})
    registry.append([path.stem, '|'.join(ids), '|'.join(domains), len(rows), sum(r['step']==1 for r in rows), hashlib.sha256(data).hexdigest()])
fields = ['test','cases','commands','steps','fresh_stores','sha256']
if len(sys.argv) > 2:
    with open(sys.argv[2]) as f:
        frozen = list(csv.reader(f))
    now = [fields]+[[str(x) for x in r] for r in registry]
    if frozen != now:
        sys.exit('Corpus changed. Inspect the following tests before accepting changes: '+str(sorted({r[0] for r in set(map(tuple,now)) ^ set(map(tuple,frozen))})))
else:
    if Path('resources/corpus.csv').exists():
        with open('resources/corpus.csv') as f:
            missing = {row['test'] for row in csv.DictReader(f)} - {row[0] for row in registry}
        if missing:
            sys.exit(f'Refusing to replace the catalog with a partial run missing {len(missing)} tests')
    with open('resources/corpus.csv','w') as f:
        writer = csv.writer(f,lineterminator='\n')
        writer.writerow(fields)
        writer.writerows(registry)
print(len(registry),'Rust trace files,',sum(r[3] for r in registry),'steps,',sum(r[4] for r in registry),'fresh stores')
