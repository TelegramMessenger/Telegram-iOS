import csv
import json
from pathlib import Path
import sys

from behavior_scope import rows, verify
from extended import check, encode
from verify_overloads import receipt


def verify_hash(actions, raw, observed):
    check(len(actions) == len(raw) == len(observed) == 45, 'Incomplete equal-key pairs')
    combinations = set()
    for action, result, normalized in zip(actions, raw, observed):
        command, left, right, prefix = action
        check(command == 'hashPair' and bytes.fromhex(left) == bytes.fromhex(right), 'Different key inputs')
        combinations.add((len(bytes.fromhex(left)), prefix))
        equal, a, b = result
        check(equal is True and isinstance(a, str) and isinstance(b, str) and int(a) == int(b)
              and encode(normalized) == b'[true,true]', 'Broken equal-key hash result')
    check(combinations == {(length, prefix) for length in (0, 1, 2, 7, 8, 9, 15, 16, 17, 31, 32, 33, 255, 256, 257)
                           for prefix in (None, 0, -19)}, 'Missing hash length or state')


def verify_pages_and_keys(folder):
    catalog = {r['cases']: r for r in rows('corpus') if r['test'].startswith('filtered_pages.')}
    scans = {'FILTER-BA', 'FILTER-BD', 'FILTER-SA', 'FILTER-SD'}
    check(set(catalog) == scans | {'FILTER-COUNT', 'KEY-PAIR'}, 'Missing filter or equal-key case')
    results = []
    for case, spec in sorted(catalog.items()):
        name = spec['test']
        records = list(receipt(folder, name, spec['sha256']))
        raw = [json.loads(line) for line in (folder / 'raw_replies' / (name + '.jsonl')).read_bytes().splitlines()]
        check(len(raw) == len(records), 'Missing raw observations ' + case)
        if case == 'KEY-PAIR':
            check(len(records) == 1, 'Unexpected hash request count')
            req, _, reply = records[0]
            check(encode(dict(raw[0], reads=reply['reads'])) == encode(reply), 'Unexpected hash envelope')
            verify_hash(req['op'][2:], raw[0]['reads'], reply['reads'])
            continue
        check(encode(raw) == encode([r[2] for r in records]), 'Modified filter observations ' + case)
        if case == 'FILTER-COUNT':
            check(raw[-1]['reads'] == [10000, 10001, 10000, 9999], 'Unexpected public count')
            continue
        check(len(records) == 19 and records[1][0]['op'] == ['restart'], 'Incomplete page matrix')
        for req, _, reply in records[2:]:
            _, layout, values, keys = req['op']
            check(values[0] == 'filteredRange' and keys[0] == 'filteredRangeKeys'
                  and values[1:] == keys[1:], 'Mismatched overload inputs')
            _, start, end, limit, skipped, stop = values
            (pairs, value_visits), (accepted, key_visits) = reply['reads']
            projection = [p[0] for p in pairs]
            check(accepted[:len(projection)] == projection and key_visits[:len(value_visits)] == value_visits,
                  'Overloads disagree before reaching the accepted count')
            check(limit == 0 or len(pairs) <= limit, 'Values exceeded the accepted count')
            results.append([case, req['step'], layout, start, end, limit, ' '.join(skipped), stop,
                            ' '.join(value_visits), ' '.join(projection), ' '.join(key_visits), ' '.join(accepted),
                            len(accepted) - len(pairs)])
    with (folder / 'filtered-pages.csv').open('w') as stream:
        writer = csv.writer(stream, lineterminator='\n')
        writer.writerow('case step layout start end limit skipped stop values_visited values_accepted keys_visited keys_accepted extra'.split())
        writer.writerows(results)
    print('45 equal-key pairs,', len(results), 'paired ranges,', sum(r[-1] > 0 for r in results),
          'key-only overages, four public counts')


if __name__ == '__main__':
    verify()
    verify_pages_and_keys(Path(sys.argv[1]))
