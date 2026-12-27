import csv, json, sys
from collections import defaultdict

with open('reports/coverage.csv') as f:
    files = list(csv.DictReader(f))
with open('resources/corpus.csv') as f:
    tests = list(csv.DictReader(f))
totals = defaultdict(lambda: [0,0])
for f in files:
    for name in ['Overall',f['task']]:
        totals[name][0] += int(f['executable_lines'] or 0)
        totals[name][1] += int(f['missed_lines'] or 0)
with open('resources/no-counters.csv') as f:
    reasons = {r['source']:r['review'] for r in csv.DictReader(f)}
unmapped = {f['source'] for f in files if not f['executable_lines']}
if unmapped != reasons.keys():
    sys.exit(f'Counter mapping changed. Review {sorted(unmapped ^ reasons.keys())}')
with open('reports/reachability.csv') as f:
    ledger = list(csv.DictReader(f))
review_totals = defaultdict(int)
for line in ledger:
    review_totals[line['classification']] += int(line['lines'])
if sum(review_totals.values()) != totals['Overall'][1]:
    sys.exit('The missed-line review is out of date. Run scripts/classify.py.')
with open('reports/metrics.json') as f:
    metrics = json.load(f)
mapped, gap = totals['Overall']
if metrics['conformance_lines']['count'] != mapped:
    sys.exit('Mismatched source line totals')
with open('reports/progress.md','w') as out:
    print('# Measured coverage by task\n',file=out)
    print('See [task definitions](../docs/tasks.md), [line ranges](misses.csv), [reachability review](reachability.csv) and [release blockers](STATUS.md).\n',file=out)
    with open('reports/target-results.csv') as f:
        targets = list(csv.DictReader(f))
    hits = sum(r['result'] == 'hit' for r in targets)
    print(f"**{hits} of the original {len(targets)} unresolved lines executed.** See [per-line results](target-results.csv) and [isolated case profiles](individual.csv). The overall measure includes all mapped lines.\n", file=out)
    print('| Metric | Hit | Mapped | Coverage |\n|---|---:|---:|---:|',file=out)
    for key, label in [('conformance_lines', 'Lines from conformance tests alone'), ('functions', 'Functions'), ('regions', 'Source regions'), ('branches', 'Branches')]:
        hit, count = metrics[key]['covered'], metrics[key]['count']
        percent = f'{100*hit/count:.2f}%' if count else 'Unmeasured'
        print(f'| {label} | {hit} | {count} | {percent} |', file=out)
    extra = mapped - gap - metrics['conformance_lines']['covered']
    print(f"\n{metrics['guard_processes']} isolated Swift guard checks contributed {extra} additional lines. Function and region totals include those profiles. The Swift build emits no branch counters when the mapped branch count is zero.\n", file=out)
    print('| Task | Hit | Mapped | Missed | Coverage |\n|---|---:|---:|---:|---:|',file=out)
    for name,(mapped,gap) in sorted(totals.items()):
        percent = f'{100*(mapped-gap)/mapped:.2f}%' if mapped else 'Unmapped'
        print(f'| {name} | {mapped-gap} | {mapped} | {gap} | {percent} |',file=out)
    n = sum(not f['executable_lines'] for f in files)
    print(f'\n{n} of {len(files)} files have no line counters. They receive no coverage credit.',file=out)
    print('See the [source review](../resources/no-counters.csv) for each unmapped file.',file=out)
    print(f"\n{len(tests)} traces contain {sum(int(t['steps']) for t in tests)} steps across {sum(int(t['fresh_stores']) for t in tests)} store sequences.",file=out)
    print('\n## Missed lines by review status\n',file=out)
    print('The largest categories appear below. The [complete review](reachability.csv) records each range. None of these classifications change the coverage calculation. A line marked open still needs a reliable input or a proof that execution is impossible. Other categories can also need investigation.\n',file=out)
    groups = sorted(review_totals.items(), key=lambda row: (-row[1],row[0]))
    print('| Classification | Lines |\n|---|---:|',file=out)
    for kind, amount in groups[:12]:
        print(f'| {kind} | {amount} |',file=out)
    print(f'| All other categories | {sum(n for _,n in groups[12:])} |',file=out)
    print(f"| **Total missed** | **{totals['Overall'][1]}** |",file=out)
mapped,gap = totals['Overall']
print(f'Overall progress: {100*(mapped-gap)/mapped:.2f}%. {mapped-gap}/{mapped} mapped Swift lines.')
if '--strict' in sys.argv:
    failures = [f'Uncovered lines: {gap}'] if gap else []
    for key in ('functions', 'regions', 'branches'):
        covered, count = metrics[key]['covered'], metrics[key]['count']
        if count == 0:
            failures.append(f'Unmeasured {key}')
        elif covered != count:
            failures.append(f'Uncovered {key}: {count-covered}')
    if failures:
        sys.exit('\n'.join(failures))
