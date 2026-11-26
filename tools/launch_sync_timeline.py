#!/usr/bin/env python3
"""Per-launch numbers from the app's [LaunchSync] log lines (TelegramCore's `LaunchSyncTimeline`): how long the chat
list's title took to clear, how long it showed "Updating…", what the first poll waited for, every poll and what started
every catch-up.

    python3 tools/launch_sync_timeline.py report LOG_FILE... [--since P] [--window MS]
    python3 tools/launch_sync_timeline.py measure --udid UDID --launches N --wait S --out DIR [--window MS]

`measure` cold-launches the app N times on a booted simulator (terminate, launch with TG_LAUNCH_SYNC_REQUESTS=1, wait
S seconds), copies the app-log files written meanwhile from the app group container into DIR and reports them. The app
must log to a file (Settings ▸ Debug ▸ logs).

The lines (`<label>` the account record id, `+<ms>` milliseconds since the process started, `p=` the process start in
milliseconds since 1970, which identifies a launch across log files):
    <label> <milestone> +<ms> p=<p>              postboxOpened networkCreated primaryReady accountsPublished
                                                 masterAlways masterClient connectionResumed connected titleCleared
                                                 idle (first occurrence)
    <label> poll <n> queued|answered +<ms> p=<p>
    <label> state <waitingForNetwork|connecting|updating|online> +<ms> p=<p>
    <label> chatListUpdating <on|off> +<ms> p=<p>
    <label> chainStart <cause> +<ms> p=<p>
    <label> summary path=… polls=… requestsBeforeTitle=… methods=… marks=<milestone>:+<ms>,… p=<p>
"""

import argparse
import os
import re
import shutil
import statistics
import subprocess
import sys
import time

LINE = re.compile(r'^\[LaunchSync\] \S+ \S+ (.*)$')
MILESTONES = ['postboxOpened', 'networkCreated', 'primaryReady', 'accountsPublished', 'masterAlways', 'masterClient',
              'connectionResumed', 'connected', 'titleCleared', 'idle']
BUNDLE = 'ph.telegra.Telegraph'
GROUP = 'group.ph.telegra.Telegraph'


class Launch:
    def __init__(self, label, p):
        self.label = label
        self.p = p
        self.milestones = {}
        self.polls = {}
        self.states = []
        self.chat_list_updating = []
        self.chain_starts = []
        self.summary = None


def _ms(token):
    return int(token[1:]) if token.startswith('+') else None


def parse_lines(lines):
    """Every launch the lines mention, by (label, p). A line that does not parse (a torn write, an older format) is
    skipped, the rest of its launch kept."""
    launches = {}
    for raw in lines:
        match = LINE.match(raw.rstrip('\n'))
        if not match:
            continue
        try:
            _parse_line(match.group(1).split(' '), launches)
        except (ValueError, IndexError):
            continue
    return launches


def _parse_line(tokens, launches):
    if len(tokens) < 3 or not tokens[-1].startswith('p='):
        return
    label, p = tokens[0], int(tokens[-1][2:])
    kind, rest = tokens[1], tokens[2:-1]
    # On a scratch launch first: a line that raises halfway (a summary's bad mark) leaves the real one untouched.
    _apply_line(Launch(label, p), kind, rest)
    _apply_line(launches.setdefault((label, p), Launch(label, p)), kind, rest)


def _apply_line(launch, kind, rest):
    if kind == 'summary':
        fields = dict(token.split('=', 1) for token in rest if '=' in token)
        launch.summary = fields
        for mark in filter(None, fields.get('marks', '').split(',')):
            name, value = mark.split(':', 1)
            launch.milestones.setdefault(name, int(value.lstrip('+')))
    elif kind == 'poll' and len(rest) == 3:
        index, what, at = int(rest[0]), rest[1], _ms(rest[2])
        launch.polls.setdefault(index, {})[what] = at
    elif kind == 'state' and len(rest) == 2:
        launch.states.append((rest[0], _ms(rest[1])))
    elif kind == 'chatListUpdating' and len(rest) == 2:
        launch.chat_list_updating.append((rest[0] == 'on', _ms(rest[1])))
    elif kind == 'chainStart' and len(rest) == 2:
        launch.chain_starts.append((rest[0], _ms(rest[1])))
    elif kind in MILESTONES and len(rest) == 1:
        launch.milestones[kind] = _ms(rest[0])


def parse_files(paths):
    """`parse_lines` over the files in name order (a launch's lines may span a rotation)."""
    lines = []
    for path in sorted(paths):
        with open(path, errors='replace') as f:
            lines.extend(f.readlines())
    return parse_lines(lines)


def _time_in(states, window_ms, accept):
    """Milliseconds from the first state on, up to `window_ms`, spent in states `accept` takes."""
    ordered = sorted(states, key=lambda state: state[1])
    total = 0
    for index, (state, start) in enumerate(ordered):
        end = ordered[index + 1][1] if index + 1 < len(ordered) else window_ms
        end = min(end, window_ms)
        if accept(state) and end > start:
            total += end - start
    return total


def _diff(a, b):
    return b - a if a is not None and b is not None else None


def launch_numbers(launch, window_ms=15000):
    """One launch's numbers (milliseconds since its process started, or between two of its steps)."""
    m = launch.milestones
    polls = [launch.polls[index] for index in sorted(launch.polls)]
    first = polls[0] if polls else {}
    queued, answered = first.get('queued'), first.get('answered')
    sent = max(queued, m['connected']) if queued is not None and m.get('connected') is not None else None
    summary = launch.summary or {}
    return {
        'label': launch.label,
        'p': launch.p,
        'incomplete': m.get('titleCleared') is None or m['titleCleared'] > window_ms,
        'titleCleared': m.get('titleCleared'),
        'updatingMs': _time_in(launch.states, window_ms, lambda state: state == 'updating'),
        'notOnlineMs': _time_in(launch.states, window_ms, lambda state: state != 'online'),
        'postboxOpened->masterAlways': _diff(m.get('postboxOpened'), m.get('masterAlways')),
        'primaryReady->masterAlways': _diff(m.get('primaryReady'), m.get('masterAlways')),
        'accountsPublished->masterAlways': _diff(m.get('accountsPublished'), m.get('masterAlways')),
        'masterAlways->connectionResumed': _diff(m.get('masterAlways'), m.get('connectionResumed')),
        'poll1Queued->connectionResumed': _diff(queued, m.get('connectionResumed')),
        'poll1Sent->poll1Answered': _diff(sent, answered),
        'polls': len([poll for poll in polls if poll.get('queued') is not None and poll.get('answered') is not None
                      and poll['queued'] <= window_ms]),
        'pollDurations': [poll['answered'] - poll['queued'] for poll in polls
                          if poll.get('queued') is not None and poll.get('answered') is not None
                          and poll['queued'] <= window_ms],
        'chainStarts': ['%s@%d' % (cause, at) for cause, at in launch.chain_starts if at <= window_ms],
        'path': summary.get('path'),
        'requestsBeforeTitle': summary.get('requestsBeforeTitle'),
        'topMethods': ','.join(filter(None, summary.get('methods', '').split(',')[:5])),
    }


MEDIAN_KEYS = ['titleCleared', 'updatingMs', 'notOnlineMs', 'postboxOpened->masterAlways', 'primaryReady->masterAlways',
               'accountsPublished->masterAlways', 'masterAlways->connectionResumed', 'poll1Queued->connectionResumed', 'poll1Sent->poll1Answered']


def _cell(value):
    if value is None:
        return '-'
    if isinstance(value, list):
        return ' '.join(str(item) for item in value) or '-'
    return str(value)


def report(launches, window_ms=15000):
    """A row per launch (by process start, then label), then each label's medians over its complete launches."""
    rows = []
    by_label = {}
    for key in sorted(launches, key=lambda key: (key[1], key[0])):
        numbers = launch_numbers(launches[key], window_ms)
        fields = ['%s=%s' % (name, _cell(numbers[name])) for name in
                  MEDIAN_KEYS + ['polls', 'pollDurations', 'chainStarts', 'path', 'requestsBeforeTitle', 'topMethods']]
        rows.append('%s p=%d%s %s' % (numbers['label'], numbers['p'], ' incomplete' if numbers['incomplete'] else '',
                                      ' '.join(fields)))
        if not numbers['incomplete']:
            by_label.setdefault(numbers['label'], []).append(numbers)
    for label in sorted(by_label):
        complete = by_label[label]
        medians = []
        for name in MEDIAN_KEYS + ['polls']:
            if name == 'polls':
                values = [numbers['polls'] for numbers in complete]
            else:
                values = [numbers[name] for numbers in complete if numbers[name] is not None]
            medians.append('%s=%s' % (name, statistics.median(values) if values else '-'))
        rows.append('median %s (%d launches) %s' % (label, len(complete), ' '.join(medians)))
    return '\n'.join(rows)


def skip_first(launches):
    """Without the first process's launches (the earliest p=): the first launch after an install is an outlier."""
    if not launches:
        return launches
    first = min(p for _, p in launches)
    return {key: launch for key, launch in launches.items() if key[1] != first}


def _app_log_directory(udid):
    output = subprocess.run(['xcrun', 'simctl', 'get_app_container', udid, BUNDLE, 'groups'], check=True,
                            capture_output=True, text=True).stdout
    for line in output.splitlines():
        name, _, path = line.partition('\t')
        if name.strip() == GROUP:
            return os.path.join(path.strip(), 'telegram-data', 'logs', 'app-logs')
    raise SystemExit('no %s container on %s' % (GROUP, udid))


def measure(udid, launches, wait, out, window_ms, skips_first=False):
    logs = _app_log_directory(udid)
    started = time.time()
    environment = dict(os.environ, SIMCTL_CHILD_TG_LAUNCH_SYNC_REQUESTS='1')
    for index in range(launches):
        subprocess.run(['xcrun', 'simctl', 'terminate', udid, BUNDLE], capture_output=True)
        time.sleep(2)
        subprocess.run(['xcrun', 'simctl', 'launch', udid, BUNDLE], check=True, env=environment,
                       capture_output=True)
        print('launch %d of %d' % (index + 1, launches), file=sys.stderr)
        time.sleep(wait)
    os.makedirs(out, exist_ok=True)
    copied = []
    for name in sorted(os.listdir(logs)):
        path = os.path.join(logs, name)
        if os.path.isfile(path) and os.path.getmtime(path) >= started - 1:
            shutil.copy2(path, os.path.join(out, name))
            copied.append(os.path.join(out, name))
    parsed = {key: launch for key, launch in parse_files(copied).items() if key[1] >= int(started * 1000) - 5000}
    return report(skip_first(parsed) if skips_first else parsed, window_ms)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    report_parser = commands.add_parser('report')
    report_parser.add_argument('logs', nargs='+')
    report_parser.add_argument('--since', type=int, default=0, help='only launches whose p= is at least this')
    report_parser.add_argument('--window', type=int, default=15000, help='milliseconds after the process start')
    measure_parser = commands.add_parser('measure')
    measure_parser.add_argument('--udid', required=True)
    measure_parser.add_argument('--launches', type=int, default=10)
    measure_parser.add_argument('--wait', type=float, default=20.0)
    measure_parser.add_argument('--out', required=True)
    measure_parser.add_argument('--window', type=int, default=15000)
    measure_parser.add_argument('--skip-first', action='store_true', help='leave out the first launch (after an install)')
    arguments = parser.parse_args(argv)
    if arguments.command == 'report':
        launches = {key: launch for key, launch in parse_files(arguments.logs).items() if key[1] >= arguments.since}
        print(report(launches, arguments.window))
    else:
        print(measure(arguments.udid, arguments.launches, arguments.wait, arguments.out, arguments.window,
                      arguments.skip_first))


if __name__ == '__main__':
    main(sys.argv[1:])
