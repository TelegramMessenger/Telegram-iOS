"""Tests for JSCImportCheck.

Run: python3 -m unittest discover -s build-system/Make/tests -v
"""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

import JSCImportCheck  # noqa: E402

REPOSITORY = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))

# `xcrun dyld_info -imports` as it prints a binary linked with the JSC backend.
WITH_BACKEND = '''Frameworks/WidgetRuntimeFramework.framework/WidgetRuntimeFramework [arm64]:
    -imports:
      0x00C9  _JSContextGroupSetExecutionTimeLimit [weak-import] (from JavaScriptCore)
      0x00CB  _JSGlobalContextCreateInGroup  (from JavaScriptCore)
      0x00EC  _JSGlobalContextSetUnhandledRejectionCallback [weak-import] (from JavaScriptCore)
      0x0103  _JSValueProtect  (from JavaScriptCore)
      0x0104  _malloc  (from libSystem)
'''


class ImportsTests(unittest.TestCase):
    def test_javascriptcore_imports_with_their_weakness(self):
        self.assertEqual(JSCImportCheck.jsc_imports(WITH_BACKEND), {
            'JSContextGroupSetExecutionTimeLimit': True,
            'JSGlobalContextCreateInGroup': False,
            'JSGlobalContextSetUnhandledRejectionCallback': True,
            'JSValueProtect': False,
        })

    def test_other_libraries_are_not_javascriptcore(self):
        self.assertEqual(JSCImportCheck.jsc_imports('      0x0001  _JSValueProtect  (from NotJavaScriptCore)\n'
                                                    '      0x0002  _malloc  (from libSystem)\n'), {})


class ProblemsTests(unittest.TestCase):
    def test_without_the_switch_any_javascriptcore_import_fails(self):
        problems = JSCImportCheck.problems({'App': {'JSValueProtect': False}, 'Extension': {}}, switch_set=False)
        self.assertEqual(len(problems), 1)
        self.assertIn('App', problems[0])
        self.assertIn('JSValueProtect', problems[0])

    def test_without_the_switch_no_import_passes(self):
        self.assertEqual(JSCImportCheck.problems({'App': {}}, switch_set=False), [])

    def test_with_the_switch_public_imports_and_weak_private_ones_pass(self):
        imports = JSCImportCheck.jsc_imports(WITH_BACKEND)
        self.assertEqual(JSCImportCheck.problems({'Framework': imports}, switch_set=True), [])

    def test_a_release_build_may_not_import_the_debug_only_ones(self):
        imports = {'Framework': {'JSSynchronousGarbageCollectForDebugging': True, 'JSContextGroupSetExecutionTimeLimit': True}}
        self.assertEqual(JSCImportCheck.problems(imports, switch_set=True), [])
        problems = JSCImportCheck.problems(imports, switch_set=True, release=True)
        self.assertEqual(len(problems), 1)
        self.assertIn('JSSynchronousGarbageCollectForDebugging', problems[0])
        self.assertEqual(JSCImportCheck.problems({'Framework': {'JSContextGroupSetExecutionTimeLimit': True}}, switch_set=True, release=True), [])

    def test_with_the_switch_a_strong_private_import_fails(self):
        problems = JSCImportCheck.problems({'Framework': {'JSContextGroupSetExecutionTimeLimit': False, 'JSValueProtect': False}},
                                           switch_set=True)
        self.assertEqual(len(problems), 1)
        self.assertIn('JSContextGroupSetExecutionTimeLimit', problems[0])


class SwitchTests(unittest.TestCase):
    def test_every_configuration_sets_it(self):
        # JSC ships (the user, 2026-11-17): the uploaded release_arm64 too.
        for configuration in ('debug_sim_arm64', 'debug_arm64', 'release_arm64', 'release_sim_arm64'):
            self.assertTrue(JSCImportCheck.switch_set(configuration), configuration)
        self.assertTrue(JSCImportCheck.is_release('release_arm64'))
        self.assertFalse(JSCImportCheck.is_release('debug_arm64'))

    def test_the_private_list_is_the_backends(self):
        # Every function JSCPrivate.h weak-imports, and nothing else.
        with open(os.path.join(REPOSITORY, JSCImportCheck.PRIVATE_HEADER), encoding='utf-8') as header:
            self.assertEqual(JSCImportCheck.declared_private_functions(header.read()), set(JSCImportCheck.PRIVATE_FUNCTIONS))


if __name__ == '__main__':
    unittest.main()
