from pathlib import Path
import csv
import itertools
import sys

def scenarios(path):
    axes = {}
    for line in path.read_text().splitlines():
        if line.strip():
            label, *options = line.split()
            if label in axes or len(set(options)) != len(options) or len(options) < 2:
                raise ValueError(f'Invalid axis {label} in {path}')
            axes[label] = options
    for choices in itertools.product(*axes.values()):
        name = path.stem + '.case_' + '_'.join(choices)
        yield name, dict(zip(axes, choices))

def matrices():
    return dict(pair for path in sorted(Path('tests/domains').glob('*.axes')) for pair in scenarios(path))

def select(filters):
    conditions = {}
    for token in filters:
        if '=' in token:
            axis, value = token.split('=', 1)
            if not axis or not value or axis in conditions:
                sys.exit(f'Invalid or repeated axis filter {token}')
            conditions[axis] = value
    terms = [token.replace('::','.') for token in filters if '=' not in token]
    matrix = matrices()
    with open('resources/behaviors.csv') as f:
        tasks = {row['id']: row['primary_task'] for row in csv.DictReader(f)}
    for name, task in tasks.items():
        if not all((term == name if term in tasks else term in name or term == task) for term in terms):
            continue
        if conditions.items() <= matrix.get(name, {}).items():
            yield name.replace('.', '::')

if __name__ == '__main__':
    matches = list(select(sys.argv[1:]))
    if not matches:
        sys.exit('No matching Postbox tests')
    print(*matches, sep='\n')
