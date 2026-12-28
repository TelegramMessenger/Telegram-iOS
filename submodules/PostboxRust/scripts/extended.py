import csv
import hashlib
import json
from pathlib import Path

from behavior_scope import digest, rows

pages = {
    'process_exit_during_copy_recovers_the_previous_rows': (2500, 22, 22),
    'process_exit_with_new_version_inside_transaction_rolls_back': (10000, 23, 22),
    'process_exit_after_commit_recovers_the_migrated_rows': (None, 23, 23),
    'short_write_in_final_wal_page_recovers_the_previous_rows': (None, 23, 22),
    'committed_wal_page_recovers_an_overwritten_main_schema_page': (None, 23, 23),
}


def encode(data):
    return json.dumps(data, separators=(',', ':'), sort_keys=True, ensure_ascii=False, allow_nan=False).encode()


def check(condition, message):
    if not condition:
        raise ValueError(message)


def seed_record(row, domain, index):
    seed = ((index % 4) + 1) * 65536 + index // 4
    name = f'D{domain:02}-{seed}'
    steps = row['steps']
    check(encode([row['domain'], row['seed']]) == encode([domain, seed]), f'Wrong seed {name}')
    ops = [op for op, _ in steps]
    expected = [dict(version=1, case=name, step=i, status='ok', reads=reads, events=[])
                for i, (_, reads) in enumerate(steps, 1)]
    check(steps and encode(row['observed']) == encode(expected), f'Mismatched observation {name}')
    control = next((i for i, (_, reads) in enumerate(steps) if reads), None)
    check(control is not None and encode(control) == encode(row['control']), f'Missing control {name}')
    restarts = ops.count(['restart'])
    check(ops[-1] != ['restart'] and restarts == int(domain not in (1, 3, 15) and seed % 16 == 0),
          f'Wrong restart schedule {name}')
    return encode([domain, seed, steps]) + b'\n', encode(ops), len(ops), restarts


def verify_seeds(folder):
    models = rows('seed-models')
    ids = [f'D{i:02}' for i in range(1, 16)]
    check([m['domain'] for m in models] == ids, 'Invalid model inventory')
    check({p.name for p in (folder / 'seeds').iterdir()} == {d + '.jsonl' for d in ids}, 'Incomplete seed files')
    results = []
    for number, model in enumerate(models, 1):
        domain = model['domain']
        path = folder / 'seeds' / (domain + '.jsonl')
        schedules = set()
        operations = reopens = 0
        h = hashlib.sha256()
        with path.open('rb') as stream:
            for index, line in enumerate(stream):
                data, ops, count, restarts = seed_record(json.loads(line), number, index)
                check(ops not in schedules, f'Duplicate operations {domain}')
                schedules.add(ops)
                h.update(data)
                operations += count
                reopens += restarts
        check(len(schedules) == 1000 and model == dict(domain=domain, sequences='1000', operations=str(operations),
              reopens=str(reopens), model_sha256=h.hexdigest()), f'Incomplete or stale model {domain}')
        results.append([domain, len(schedules), operations, reopens, h.hexdigest(), digest(path)])
    with (folder / 'seeded.csv').open('w') as output:
        writer = csv.writer(output, lineterminator='\n')
        writer.writerow(['domain', 'sequences', 'operations', 'reopens', 'model_sha256', 'receipts_sha256'])
        writer.writerows(results)
    print('15000 sequences,', sum(r[2] for r in results), 'steps,', sum(r[3] for r in results), 'process reopens')


def verify_pages(folder):
    actions = ['crash-seed', 'crash-migrate', 'crash-inspect']
    directory = folder / 'pages'
    check({p.name for p in directory.iterdir()} == {f'{case}.{a}.json' for case in pages for a in actions},
          'Missing or extra recovery evidence')
    results = []
    for case, (cutoff, seen, version) in pages.items():
        files = [directory / f'{case}.{a}.json' for a in actions]
        seed, migrate, inspect = [json.loads(p.read_bytes()) for p in files]
        entries = seed[0]['op'][4]
        check(len(entries) == 195, 'Incomplete seed')
        def request(action, *params):
            return dict(case=action, op=['p3mig', action, *params], step=1, version=1)
        def reply(action, reads):
            return dict(case=action, step=1, version=1, status='ok', reads=reads, events=[])
        check(encode(seed) == encode([request(actions[0], 22, 6318, entries), 0, reply(actions[0], [])]), case)
        check(encode(migrate) == encode([request(actions[1], 22, cutoff), 77, ['interrupted', cutoff, seen, 6318]]), case)
        tables = [7, 12, 35, 99, 100]
        keys = {t: [] for t in tables}
        queries = [[t, 'keys'] for t in tables]
        for table, key, _ in entries:
            if version == 23 and table in (7, 12):
                key = key[:-24] + key[-16:-8] + key[-24:-16] + key[-8:]
            keys[table].append(key)
            queries.append([table, key])
        check([len(set(keys[t])) for t in tables] == [96, 96, 3, 0, 0], case)
        reads = [version, 6318] + [sorted(keys[t]) for t in tables] + [v for _, _, v in entries]
        check(encode(inspect) == encode([request(actions[2], queries), 0, reply(actions[2], reads)]), case)
        results.append([case, cutoff, seen, version, *map(digest, files)])
    with (folder / 'pages.csv').open('w') as output:
        writer = csv.writer(output, lineterminator='\n')
        writer.writerow(['case','basis_points','before_exit','reopened','seed_sha256','exit_sha256','inspect_sha256'])
        writer.writerows(results)
    print('3 process interruption cases and 2 simulated file damage cases verified')
