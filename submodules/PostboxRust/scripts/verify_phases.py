import csv
import sys
from collections import Counter, defaultdict
from pathlib import Path

from behavior_scope import digest, lock, rows, verify
from verify_behavior import batches, check_log, check_replies, profile_evidence, read_jsonl, require

targets = ('begin P1M07 1', 'begin P2C-PITR-06 69')


def events(text):
    processes = defaultdict(list)
    for line in text.splitlines():
        if line.startswith('PBPHASE '):
            _, pid, nanos, label = line.split(' ', 3)
            processes[int(pid)].append((int(nanos), label))
    for target in targets:
        matches = [(pid, sorted(seq)) for pid, seq in processes.items() if any(label == target for _, label in seq)]
        require(len(matches) == 1, f'Missing or repeated {target}')
        pid, seq = matches[0]
        times = {event: tick for tick, event in seq}
        require(len(times) == len(seq), f'Duplicate event for {target}')
        expected = {target, 'observed'}

        def order(*labels):
            expected.update(labels)
            require(all(label in times for label in labels), f'Missing phase in {labels}')
            require(all(times[a] <= times[b] for a, b in zip(labels, labels[1:])), f'Invalid order in {labels}')

        prior = target
        for i in ((1, 2) if target == targets[0] else (1,)):
            if target == targets[0]:
                setup = ['representations=1000', 'aliases=120 blockedIndex=63'][i-1]
                resource = ['res:0', 'res'][i-1]
                p = f'P1M07 migration{i} '
                submit, wait = p + 'submit', p + 'wait entry'
                order(prior, 'P1M07 setup ' + setup, submit, p + 'willCommit start ' + resource,
                      p + 'willCommit end', p + f'signal encrypted={i-1} deferred={2-i} failed=0', p + 'wait success')
            else:
                p = 'P2C-PITR-06 removeIn threadOwn batch 0..<464 of 464 '
                submit, wait = p + 'subscribe', p + 'wait entry (30s)'
                signal = p + 'signaling completion semaphore'
                order(prior, submit, p + 'transaction callback start', p + 'transaction callback end',
                      p + 'result callback start', signal, p + 'wait success')
                order(signal, p + 'result callback end')
            prior = p + 'wait success'
            order(submit, wait, prior)
            print(p, 'wait ms', round((times[prior] - times[wait]) / 1e6, 3))
        order(prior, 'observed')
        require(set(times) == expected, f'Unexpected phase in {target}')
        for tick, label in seq:
            yield pid, tick - times[target], label


def check(folder, mode):
    scope = verify()
    require((folder / 'scope').read_bytes() == lock.read_bytes(), 'Stale run')
    full = mode == 'full'
    traces = {r['test']: r for r in rows('corpus') if full or r['cases'] in {'P1M07', 'P2C-PITR-06'}}
    names = [r['id'] for r in rows('behaviors')] if full else traces
    for suite in (['conformance', 'guards', 'regressions', 'measure', 'traces', 'api'] if full else ['conformance']):
        require((folder / f'{suite}.status').read_text().strip() == '0', f'{suite} failed')
    check_log((folder / 'conformance.log').read_text(), names, 3 if full else 1)
    for directory in ['observed', 'export']:
        require({p.name for p in (folder / directory).iterdir()} == {n + '.jsonl' for n in traces}, directory)
    with Path('reports/comparisons.csv').open() as stream:
        baseline = {r['test']: r['observed_sha256'] for r in csv.DictReader(stream)}
    expected, totals = Counter(), Counter()
    for name, spec in traces.items():
        path = folder / 'export' / (name + '.jsonl')
        observed = folder / 'observed' / path.name
        require(digest(path) == spec['sha256'] and digest(observed) == baseline[name], f'Changed {name}')
        requests = read_jsonl(path)
        totals.update(check_replies(requests, read_jsonl(observed)))
        expected.update(batches(requests))
        if spec['cases'] == 'P2C-PITR-06':
            require(requests[68]['step'] == 69 and requests[68]['op'] ==
                    ['p2indexc', 'pitr-one-space', 'removeIn', 'threadOwn', 0, 16], 'Wrong step 69')
            raw = read_jsonl(folder / 'raw_replies' / path.name)
            require([(r['case'], r['step']) for r in raw] == [('P2C-PITR-06', n) for n in range(1, 90)], 'Raw schedule')
            reads = raw[68]['reads']
            intervals = [(lo, hi) for lo in range(1, 8) for hi in range(lo, 8)] + [(4, 3)]
            require([r[0] for r in reads] == ['build', 'apply'] * 464, 'Missing build or apply')
            require([r[2] for r in reads[1::2]] == [f'removeIn 11/0 {lo}-{hi}' for lo, hi in intervals] * 16, 'Slice operations')
        if spec['cases'] == 'P1M07':
            require(read_jsonl(folder / 'raw_replies' / path.name) == read_jsonl(observed), 'Changed migration observations')
            require(requests[0]['op'][-3:] == [1000, 120, 63], 'Wrong migration fixture')
    if full:
        for suite in ('guards', 'regressions'):
            check_log((folder / f'{suite}.log').read_text(), scope[suite])
        profile_evidence(folder, expected, len(scope['guards']))
        with (folder / 'api-profiles.csv').open() as source:
            profiles = list(csv.DictReader(source))
        keys = ('file', 'line', 'symbol', 'rust_case')
        def identity(r):
            return tuple(r[k] for k in keys)
        require(Counter(map(identity, profiles)) == Counter(identity(r) for r in rows('api_evidence') if r['rust_case'])
                and all(r['declaration_counter'] in ('executed', 'body executed') for r in profiles), 'API counters')
    data = list(events((folder / 'conformance.err').read_text()))
    with Path(f'reports/phase-{mode}.csv').open('w') as output:
        writer = csv.writer(output, lineterminator='\n')
        writer.writerow(['pid', 'relative_ns', 'event'])
        writer.writerows(data)
    print(mode, len(names), 'tests', len(traces), 'traces', totals)


if __name__ == '__main__':
    if len(sys.argv) != 3 or sys.argv[1] not in ('full', 'focused'):
        sys.exit('Usage: verify_phases.py focused|full RUN_DIRECTORY')
    check(Path(sys.argv[2]), sys.argv[1])
