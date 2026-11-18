"""Tests for JSCImportCheck.

Run: python3 -m unittest discover -s build-system/Make/tests -v
"""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

import JSCImportCheck  # noqa: E402

REPOSITORY = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))

# `xcrun dyld_info -imports` as it prints a debug binary linked with the JSC backend.
WITH_BACKEND = '''Frameworks/WidgetRuntimeFramework.framework/WidgetRuntimeFramework [arm64]:
    -imports:
      0x00CB  _JSGlobalContextCreateInGroup  (from JavaScriptCore)
      0x00EC  _JSSynchronousGarbageCollectForDebugging [weak-import] (from JavaScriptCore)
      0x0103  _JSValueProtect  (from JavaScriptCore)
      0x0104  _malloc  (from libSystem)
'''

# What a public JavaScriptCore header looks like to declared_names.
HEADER = '''/* JSContextGroupSetExecutionTimeLimit is not declared here, only named in a comment. */
JS_EXPORT JSGlobalContextRef JSGlobalContextCreateInGroup(JSContextGroupRef group, JSClassRef globalObjectClass) JSC_API_AVAILABLE(macos(10.6), ios(7.0));
// JSGlobalContextSetUnhandledRejectionCallback either.
JS_EXPORT void JSValueProtect(JSContextRef ctx, JSValueRef value);
JS_EXPORT extern const JSClassDefinition kJSClassDefinitionEmpty;
JSC_CLASS_AVAILABLE(macos(10.9), ios(7.0))
@interface JSContext : NSObject
'''
PUBLIC = JSCImportCheck.declared_names([HEADER])


class ImportsTests(unittest.TestCase):
    def test_javascriptcore_imports_with_their_weakness(self):
        self.assertEqual(JSCImportCheck.jsc_imports(WITH_BACKEND), {
            'JSGlobalContextCreateInGroup': False,
            'JSSynchronousGarbageCollectForDebugging': True,
            'JSValueProtect': False,
        })

    def test_other_libraries_are_not_javascriptcore(self):
        self.assertEqual(JSCImportCheck.jsc_imports('      0x0001  _JSValueProtect  (from NotJavaScriptCore)\n'
                                                    '      0x0002  _malloc  (from libSystem)\n'), {})


class DeclaredNamesTests(unittest.TestCase):
    def test_functions_constants_and_classes(self):
        for name in ('JSGlobalContextCreateInGroup', 'JSValueProtect', 'kJSClassDefinitionEmpty', 'JSContext'):
            self.assertIn(name, PUBLIC)

    def test_comments_declare_nothing(self):
        self.assertNotIn('JSContextGroupSetExecutionTimeLimit', PUBLIC)
        self.assertNotIn('JSGlobalContextSetUnhandledRejectionCallback', PUBLIC)


class ProblemsTests(unittest.TestCase):
    def test_without_the_switch_any_javascriptcore_import_fails(self):
        problems = JSCImportCheck.problems({'App': {'JSValueProtect': False}, 'Extension': {}}, switch_set=False)
        self.assertEqual(len(problems), 1)
        self.assertIn('App', problems[0])
        self.assertIn('JSValueProtect', problems[0])

    def test_without_the_switch_no_import_passes(self):
        self.assertEqual(JSCImportCheck.problems({'App': {}}, switch_set=False), [])

    def test_a_debug_build_may_import_public_functions_and_the_weak_debug_only_one(self):
        imports = JSCImportCheck.jsc_imports(WITH_BACKEND)
        self.assertEqual(JSCImportCheck.problems({'Framework': imports}, switch_set=True, public_names=PUBLIC), [])

    def test_a_release_build_may_import_only_public_functions(self):
        imports = JSCImportCheck.jsc_imports(WITH_BACKEND)
        problems = JSCImportCheck.problems({'Framework': imports}, switch_set=True, release=True, public_names=PUBLIC)
        self.assertEqual(len(problems), 1)
        self.assertIn('JSSynchronousGarbageCollectForDebugging', problems[0])
        self.assertNotIn('JSValueProtect', problems[0])
        del imports['JSSynchronousGarbageCollectForDebugging']
        self.assertEqual(JSCImportCheck.problems({'Framework': imports}, switch_set=True, release=True, public_names=PUBLIC), [])

    def test_a_private_function_fails_in_every_configuration(self):
        # The execution time limit and the rejection callback the backend once called: weak or not, in either build.
        for private in ('JSContextGroupSetExecutionTimeLimit', 'JSGlobalContextSetUnhandledRejectionCallback'):
            for release in (False, True):
                problems = JSCImportCheck.problems({'Framework': {private: True, 'JSValueProtect': False}}, switch_set=True,
                                                   release=release, public_names=PUBLIC)
                self.assertEqual(len(problems), 1, (private, release))
                self.assertIn(private, problems[0])

    def test_an_objective_c_class_is_public_by_its_name(self):
        imports = {'OBJC_CLASS_$_JSContext': False, 'OBJC_METACLASS_$_JSContext': False}
        self.assertEqual(JSCImportCheck.problems({'App': imports}, switch_set=True, release=True, public_names=PUBLIC), [])

    def test_a_strong_import_of_a_debug_only_function_fails(self):
        problems = JSCImportCheck.problems({'Framework': {'JSSynchronousGarbageCollectForDebugging': False, 'JSValueProtect': False}},
                                           switch_set=True, public_names=PUBLIC)
        self.assertEqual(len(problems), 1)
        self.assertIn('strongly', problems[0])
        self.assertIn('JSSynchronousGarbageCollectForDebugging', problems[0])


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
