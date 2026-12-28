import csv
import io
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from verify_phases import events


class PhaseOrder(unittest.TestCase):
    def setUp(self):
        with Path('reports/phase-focused.csv').open() as stream:
            self.rows = list(csv.DictReader(stream))

    def check(self):
        text = '\n'.join('PBPHASE {pid} {relative_ns} {event}'.format(**row) for row in self.rows)
        with redirect_stdout(io.StringIO()):
            list(events(text))

    def test_recorded(self):
        self.check()

    def test_missing_signal(self):
        self.rows = [r for r in self.rows if 'migration2 signal' not in r['event']]
        self.assertRaises(ValueError, self.check)

    def test_out_of_order(self):
        next(r for r in self.rows if 'result callback start' in r['event'])['relative_ns'] = '1'
        self.assertRaises(ValueError, self.check)

    def test_timeout(self):
        next(r for r in self.rows if 'migration2 wait success' in r['event'])['event'] = 'P1M07 migration2 wait timeout'
        self.assertRaises(ValueError, self.check)

    def test_unrelated_process(self):
        next(r for r in self.rows if 'transaction callback end' in r['event'])['pid'] = '0'
        self.assertRaises(ValueError, self.check)

    def test_duplicate_submission(self):
        self.rows.append(next(r for r in self.rows if 'subscribe' in r['event']))
        self.assertRaises(ValueError, self.check)


if __name__ == '__main__':
    unittest.main()
