import copy
import hashlib
from collections import Counter
import unittest
from unittest.mock import patch

import behavior_scope
from extended import seed_record, encode
from seed_partitions import inventory, validate_record
from verify_overloads import control_paths, receipt, review
from verify_filtered_pages import verify_hash
from pathlib import Path
from tempfile import TemporaryDirectory

from behavior_scope import unique
from verify_behavior import batches, check_log, check_replies


class BehaviorChecks(unittest.TestCase):
    def setUp(self):
        self.rows = [dict(case='B', step=1, version=1, op=['tx'],
                          expect=dict(status='ok', reads=[True, None], events=[1, 2]))]
        self.observed = [dict(case='B', step=1, version=1, status='ok', reads=[True, None], events=[1, 2])]
        self.log = 'test module::example ... ok\ntest result: ok. 1 passed; 0 failed; 0 ignored; 0 measured;'

    def test_complete_evidence(self):
        check_log(self.log, ['module.example'])
        self.assertEqual(check_replies(self.rows, self.observed)['eventful'], 1)

    def test_missing_changed_duplicated_replies(self):
        for obs in ([], self.observed * 2):
            with self.assertRaises(ValueError):
                check_replies(self.rows, obs)
        for key, value in [('step', 2), ('case', 'C'), ('reads', [1, None]), ('events', [2, 1]),
                           ('events', []), ('events', [1, 2, 2]), ('status', 'error')]:
            obs = copy.deepcopy(self.observed)
            obs[0][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                check_replies(self.rows, obs)

    def test_ignored_failed_repeated_missing_or_stale_tests(self):
        for text in ['', self.log * 2, self.log.replace('... ok', '... FAILED'),
                     self.log.replace('... ok', '... ignored'), self.log.replace('example', 'other'),
                     self.log.replace('0 ignored', '1 ignored')]:
            with self.subTest(text=text), self.assertRaises(ValueError):
                check_log(text, ['module.example'])

    def test_process_boundaries(self):
        def sequence(case, *ops):
            return [dict(case=case, step=i+1, op=[op]) for i, op in enumerate(ops)]
        self.assertEqual(batches(sequence('P05', 'tx', 'interrupt', 'tx', 'restart', 'tx')),
                         Counter({('P05', 3): 1, ('P05', 5): 1}))
        self.assertEqual(batches(sequence('D04-MEDIA-DELETE', 'references', 'references', 'references')),
                         Counter({('D04-MEDIA-DELETE', 1): 1, ('D04-MEDIA-DELETE', 3): 1}))
        self.assertEqual(batches(sequence('A', 'tx') + sequence('A', 'tx')), Counter({('A', 1): 2}))

    def test_seed_mismatches(self):
        row = dict(domain=1, seed=65536, steps=[[["decode", "00"], [True]]], control=0,
                   observed=[dict(case="D01-65536", version=1, step=1, status="ok", events=[], reads=[True])])
        self.assertEqual(seed_record(row, 1, 0)[2:], (1, 0))
        for key, value in [('seed', 65537), ('domain', 2), ('control', False), ('observed', []),
                           ('steps', [[["restart"], [True]]]), ('steps', [[["decode", "00"], [1]]])]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                seed_record({**row, key: value}, 1, 0)

    def test_partition_records(self):
        name = 'SP-D04-control'
        steps = [[['tx', ['get', '01']], [None, ['ab', True]]]]
        spec = dict(witness=name, steps='1', reopens='0', sha256=hashlib.sha256(encode([name, steps])).hexdigest())
        reply = dict(case=name, version=1, step=1, status='ok', events=[], reads=steps[0][1])
        row = dict(id=name, steps=steps, observed=[reply],
                   controls=[['/reads/0', '/reads/1/0', '/reads/1/1', '/events', '/status']])
        self.assertEqual(validate_record(row, spec), 5)
        for key, value in [('id', 'SP-D04-other'), ('steps', [[['tx'], []]]), ('controls', [[]]),
                           ('observed', [dict(reply, reads=[None, ['ab', 1]])]), ('observed', []),
                           ('observed', [dict(reply, events=['extra'])]), ('observed', [dict(reply, step=2)])]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_record({**row, key: value}, spec)
        with self.assertRaises(ValueError):
            validate_record(row, dict(spec, reopens='1'))

    def test_missing_partition(self):
        with patch('seed_partitions.rows', return_value=[]), self.assertRaises(ValueError):
            inventory()

    def test_hash_pair_controls(self):
        actions = [['hashPair', 'ab' * n, 'AB' * n, prefix]
                   for n in (0, 1, 2, 7, 8, 9, 15, 16, 17, 31, 32, 33, 255, 256, 257)
                   for prefix in (None, 0, -19)]
        raw = [[True, str(i), str(i)] for i in range(45)]
        normalized = [[True, True] for _ in raw]
        verify_hash(actions, raw, normalized)
        for bad in (raw[:-1], [[False, '0', '0']] + raw[1:], [[True, '1', '0']] + raw[1:]):
            with self.assertRaises(ValueError):
                verify_hash(actions, bad, normalized)
        with self.assertRaises(ValueError):
            verify_hash(actions, raw, [[True, False]] + normalized[1:])

    def test_overload_receipt(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            for folder in ('observed', 'export'):
                (root / folder).mkdir()
            path = root / 'export' / 'fixture.jsonl'
            path.write_bytes(encode(self.rows[0]) + b'\n')
            digest = behavior_scope.digest(path)
            output = root / 'observed' / path.name
            output.write_bytes(encode(self.observed[0]) + b'\n')
            self.assertEqual(list(receipt(root, 'fixture', digest))[0][-1], self.observed[0])
            self.assertEqual(control_paths(self.observed[0]), ['/reads/0', '/reads/1', '/events/0', '/events/1', '/status'])
            with self.assertRaises(ValueError):
                list(receipt(root, 'fixture', 'stale'))
            for bad in [b'', output.read_bytes() * 2, encode(dict(self.observed[0], reads=[1, None]))]:
                output.write_bytes(bad)
                with self.assertRaises(ValueError):
                    list(receipt(root, 'fixture', digest))

    def test_overload_register(self):
        def changed(patch):
            def read(name):
                records = behavior_scope.rows(name)
                if name == 'overloads-1':
                    records[0].update(patch)
                return records
            return read

        for change in [dict(id='2'), dict(status='complete', gaps='unknown'), dict(status='partial', gaps=''),
                       dict(status='unsupported', rust_case='stale'), dict(status='partial', step='0', gaps='missing')]:
            with self.subTest(change=change), patch('verify_overloads.rows', side_effect=changed(change)), self.assertRaises(ValueError):
                review()

    def test_stale_source(self):
        with patch.object(behavior_scope, 'scope', return_value={'files': {'stale.swift': 'modified'}}):
            with self.assertRaisesRegex(ValueError, 'Stale behavior scope'):
                behavior_scope.verify()

    def test_invalid_inventory(self):
        for entries in [[dict(id='')], [dict(id='A')] * 2]:
            with self.assertRaises(ValueError):
                unique(entries, ('id',))


if __name__ == '__main__':
    unittest.main()
