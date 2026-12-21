"""Make.py test's --testConfiguration: debug by default, release on request (benchmarks measured at release
optimisation, root CLAUDE.md).

Run: python3 -m unittest discover -s build-system/Make/tests -v
"""

import os
import subprocess
import sys
import unittest

MAKE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Make.py')


class TestConfigurationOptionTests(unittest.TestCase):
    def test_help_offers_debug_and_release(self):
        out = subprocess.run([sys.executable, MAKE, 'test', '--help'], capture_output=True, text=True).stdout
        self.assertIn('--testConfiguration', out)
        self.assertIn('release_sim_arm64', out)
        self.assertIn('debug_sim_arm64', out)
        self.assertIn('testability', out)


if __name__ == '__main__':
    unittest.main()
