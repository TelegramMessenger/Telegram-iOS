#!/usr/bin/env python3
"""Tests of tools/launch_sync_timeline.py: python3 -m unittest tools/launch_sync_timeline_test.py -v"""

import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import launch_sync_timeline as lst  # noqa: E402

P = 1795162515000


def log(*lines, p=P, label='7156'):
    """Lines as `Logger` writes them to a file."""
    return ['[LaunchSync] 2026-11-23 10:00:00.000 %s %s p=%d' % (label, line, p) for line in lines]


ONE_LAUNCH = log(
    'postboxOpened +230',
    'networkCreated +470',
    'state connecting +480',
    'state updating +500',
    'chatListUpdating on +500',
    'chainStart launch +840',
    'poll 1 queued +1040',
    'masterAlways +1435',
    'masterClient +1436',
    'connectionResumed +1440',
    'connected +1670',
    'poll 1 answered +2170',
    'chatListUpdating off +2190',
    'state online +2190',
    'titleCleared +2190',
    'summary path=core polls=1 requestsBeforeTitle=20 methods=stories.getAllStories:2,help.getConfig:1 '
    'marks=postboxOpened:+230,networkCreated:+470,masterAlways:+1435,masterClient:+1436,connectionResumed:+1440,'
    'connected:+1670,titleCleared:+2190',
    'idle +2300',
)


class LaunchSyncTimelineTests(unittest.TestCase):
    def test_one_launch_is_reported_with_its_intervals(self):
        launches = lst.parse_lines(ONE_LAUNCH)
        self.assertEqual(list(launches.keys()), [('7156', P)])
        numbers = lst.launch_numbers(launches[('7156', P)])
        self.assertEqual(numbers['titleCleared'], 2190)
        self.assertEqual(numbers['poll1Queued->connectionResumed'], 400)
        self.assertEqual(numbers['poll1Sent->poll1Answered'], 500)
        self.assertEqual(numbers['masterAlways->connectionResumed'], 5)
        self.assertEqual(numbers['postboxOpened->masterAlways'], 1205)
        self.assertEqual(numbers['updatingMs'], 1690)
        self.assertEqual(numbers['notOnlineMs'], 1710)
        self.assertEqual(numbers['pollDurations'], [1130])
        self.assertEqual(numbers['chainStarts'], ['launch@840'])
        self.assertEqual(numbers['path'], 'core')
        self.assertEqual(numbers['requestsBeforeTitle'], '20')
        self.assertEqual(numbers['topMethods'], 'stories.getAllStories:2,help.getConfig:1')
        self.assertFalse(numbers['incomplete'])
        self.assertIn('7156', lst.report(launches))

    def test_the_title_coming_back_adds_to_the_updating_time(self):
        lines = ONE_LAUNCH + log('chainStart sessionReset +2330', 'state updating +2330', 'poll 2 queued +2335',
                                 'poll 2 answered +3430', 'state online +3440')
        numbers = lst.launch_numbers(lst.parse_lines(lines)[('7156', P)])
        self.assertEqual(numbers['updatingMs'], 1690 + 1110)
        self.assertEqual(numbers['pollDurations'], [1130, 1095])
        self.assertEqual(numbers['chainStarts'], ['launch@840', 'sessionReset@2330'])
        self.assertEqual(numbers['titleCleared'], 2190)

    def test_two_accounts_are_reported_apart(self):
        lines = ONE_LAUNCH + log('postboxOpened +250', 'networkCreated +520', label='5067')
        launches = lst.parse_lines(lines)
        self.assertEqual(sorted(launches.keys()), [('5067', P), ('7156', P)])
        self.assertTrue(lst.launch_numbers(launches[('5067', P)])['incomplete'])
        text = lst.report(launches)
        self.assertIn('median 7156', text)
        self.assertNotIn('median 5067', text)

    def test_a_launch_without_a_title_is_reported_incomplete(self):
        lines = log('postboxOpened +230', 'poll 1 queued +1040', 'state updating +500')
        launches = lst.parse_lines(lines)
        numbers = lst.launch_numbers(launches[('7156', P)])
        self.assertTrue(numbers['incomplete'])
        self.assertIsNone(numbers['titleCleared'])
        self.assertIn('incomplete', lst.report(launches))

    def test_a_title_after_the_window_is_incomplete(self):
        lines = log('state updating +500', 'poll 1 queued +1040', 'poll 1 answered +2170', 'titleCleared +16000',
                    'state online +16000')
        launches = lst.parse_lines(lines)
        self.assertTrue(lst.launch_numbers(launches[('7156', P)], window_ms=15000)['incomplete'])
        self.assertNotIn('median', lst.report(launches, window_ms=15000))

    def test_an_unparsable_line_is_skipped(self):
        lines = ONE_LAUNCH + log('poll x queued +1', 'summary marks=postboxOpened', 'state online +abc') + \
            ['[LaunchSync] 2026-11-23 10:00:00.000 7156 titleCleared +1 p=notanumber']
        launches = lst.parse_lines(lines)
        self.assertEqual(lst.launch_numbers(launches[('7156', P)])['titleCleared'], 2190)

    def test_each_row_has_its_polls(self):
        lines = ONE_LAUNCH + log('chainStart sessionReset +2300', 'poll 2 queued +2300', 'poll 2 answered +2600')
        row = lst.report(lst.parse_lines(lines)).splitlines()[0]
        self.assertIn(' polls=2', row)

    def test_skip_first_leaves_out_the_first_process(self):
        launches = lst.parse_lines(ONE_LAUNCH + log(*[line.split(' p=')[0].split('7156 ', 1)[1] for line in ONE_LAUNCH],
                                                    p=P + 30000))
        kept = lst.skip_first(launches)
        self.assertEqual(sorted(p for _, p in kept), [P + 30000])
        self.assertEqual(len(lst.skip_first({})), 0)

    def test_a_launch_split_over_two_files(self):
        with tempfile.TemporaryDirectory() as directory:
            first = os.path.join(directory, 'log-a.txt')
            second = os.path.join(directory, 'log-b.txt')
            with open(first, 'w') as f:
                f.write('\n'.join(ONE_LAUNCH[:10]) + '\n')
            with open(second, 'w') as f:
                f.write('[MT] 2026-11-23 10:00:01.000 something else\n' + '\n'.join(ONE_LAUNCH[10:]) + '\n')
            launches = lst.parse_files([first, second])
        self.assertEqual(list(launches.keys()), [('7156', P)])
        numbers = lst.launch_numbers(launches[('7156', P)])
        self.assertEqual(numbers['poll1Queued->connectionResumed'], 400)
        self.assertFalse(numbers['incomplete'])

    def test_milestones_come_from_the_summary_when_their_lines_are_missing(self):
        lines = [line for line in ONE_LAUNCH if ' summary ' in line or ' poll ' in line or ' state ' in line]
        numbers = lst.launch_numbers(lst.parse_lines(lines)[('7156', P)])
        self.assertEqual(numbers['titleCleared'], 2190)
        self.assertEqual(numbers['masterAlways->connectionResumed'], 5)
        self.assertEqual(numbers['poll1Queued->connectionResumed'], 400)

    def test_the_apps_milestones_give_the_waits_for_the_connection(self):
        lines = ONE_LAUNCH + log('primaryReady +1430', 'accountsPublished +1434')
        numbers = lst.launch_numbers(lst.parse_lines(lines)[('7156', P)])
        self.assertEqual(numbers['primaryReady->masterAlways'], 5)
        self.assertEqual(numbers['accountsPublished->masterAlways'], 1)

    def test_chain_starts_outside_the_window_are_left_out(self):
        lines = ONE_LAUNCH + log('chainStart sessionReset +2330', 'chainStart foreground +60000')
        numbers = lst.launch_numbers(lst.parse_lines(lines)[('7156', P)], window_ms=15000)
        self.assertEqual(numbers['chainStarts'], ['launch@840', 'sessionReset@2330'])


if __name__ == '__main__':
    unittest.main()
