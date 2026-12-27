import argparse
import csv
import re
import sys
from collections import Counter
from pathlib import Path

parser = argparse.ArgumentParser(description='Check Swift declarations against the Rust behavior catalog.')
parser.add_argument('--strict', action='store_true', help='Fail on any unmapped or partial declaration.')
parser.add_argument('--by-file', action='store_true', help='Show the files with the most gaps first.')
args = parser.parse_args()

suite = Path(__file__).resolve().parents[1]
postbox = suite.parent / 'Postbox'
declarations = {
    (str(path.relative_to(postbox)), number, match[1])
    for path in (postbox / 'Tests').rglob('*.swift')
    for number, line in enumerate(path.read_text().splitlines(), 1)
    if (match := re.search(r'\bfunc\s+(test\w+)\s*\(', line))
}
with (suite / 'resources/behaviors.csv').open() as handle:
    cases = {row['id'] for row in csv.DictReader(handle)}
with (suite / 'resources/references.csv').open() as handle:
    rows = list(csv.DictReader(handle))
for row in rows:
    key = (row['source'], int(row['line']), row['method'])
    if key not in declarations:
        sys.exit(f'Stale or duplicate Swift reference {key}')
    declarations.remove(key)
    state, case = row['status'], row['rust_case']
    if state not in ('gap', 'matched', 'partial') or not row['disposition'].strip():
        sys.exit(f'Missing review for {key}')
    if (state == 'gap' and case) or (state != 'gap' and case not in cases):
        sys.exit(f'Invalid Rust mapping {case} for {key}')
if declarations:
    sys.exit(f'Unreviewed Swift declarations {sorted(declarations)}')
counts = Counter(row['status'] for row in rows)
print(f'{len(rows)} reviewed declarations, {counts["matched"]} matched, {counts["partial"]} partial, {counts["gap"]} gaps')
if args.by_file:
    files = {}
    for row in rows:
        files.setdefault(row['source'], Counter())[row['status']] += 1
    print('Gaps  Partial  Matched  Swift source')
    for name, tally in sorted(files.items(), key=lambda pair: (-pair[1]['gap'], -pair[1]['partial'], pair[0])):
        print(f'{tally["gap"]:4}  {tally["partial"]:7}  {tally["matched"]:7}  {name}')
if args.strict and counts['matched'] != len(rows):
    sys.exit('Swift reference parity is incomplete')
