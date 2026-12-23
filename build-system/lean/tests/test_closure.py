import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

import closure

FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'fixtures', 'closure')


class ClosureTests(unittest.TestCase):
    def test_closure_follows_every_import_form_and_skips_comments(self):
        # A imports B and C (public), C meta-imports D; E (which imports A) is not reachable; the `import E` lines in
        # A's block comment and B's line comment are ignored.
        self.assertEqual(closure.closure(FIXTURES, ['A']), ['A', 'B', 'C', 'D'])

    def test_a_module_without_prelude_imports_init(self):
        self.assertEqual(closure.closure(FIXTURES, ['F']), ['D', 'F', 'Init'])

    def test_a_missing_module_is_an_error(self):
        with self.assertRaises(closure.MissingModule):
            closure.closure(FIXTURES, ['Nowhere'])


if __name__ == '__main__':
    unittest.main()
