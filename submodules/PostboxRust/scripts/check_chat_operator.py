from pathlib import Path
import sys

from boolean_controls import main
from verify_groups import inventory


groups, _ = inventory()
chat, = [row for row in groups if row['id'] == 'NI-030']
main(Path(sys.argv[1]), groups=[dict(chat, step=str(step), path='3') for step in (1, 2)])
