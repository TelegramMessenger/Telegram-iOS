"""Tests for QuickJSImportCheck.

Run: python3 -m unittest discover -s build-system/Make/tests -v
"""

import os
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

import QuickJSImportCheck  # noqa: E402

ROOT = 'submodules/TelegramUI/Components/MessageWidget/'


class TreeTestCase(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.root)

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w', encoding='utf-8', newline='') as f:
            f.write(text)

    def errors(self):
        return QuickJSImportCheck.check(self.root, use_git=False)


class CheckTests(TreeTestCase):
    def test_unlisted_reference_fails(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'void f(void* c) { JS_NewObject(c); }\n')
        errors = self.errors()
        self.assertEqual(len(errors), 1)
        self.assertIn('WidgetRuntime/Sources/DOM/Node.cpp:1', errors[0])

    def test_no_allowlist_any_reference_fails(self):
        # The runtime is off QuickJS: there is no list of exceptions, and the old one's file, if it comes back, allows
        # nothing.
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'void f(void* c) { JS_NewObject(c); }\n')
        self.write(ROOT + 'WidgetRuntime/QuickJSAllowed.txt', ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp\n')
        errors = self.errors()
        self.assertEqual(len(errors), 1)
        self.assertIn('WidgetRuntime/Sources/DOM/Node.cpp:1', errors[0])

    def test_clean_tree_passes(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'int f() { return 1; }\n')
        self.assertEqual(self.errors(), [])

    def test_comment_and_string_do_not_count(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp',
                   '// JS_Eval in a comment\n/* JSValue\n JSContext */\nconst char* s = "JSValue JS_Eval";\nchar c = \'"\';\n')
        self.assertEqual(self.errors(), [])

    def test_include_counts(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.h', '#pragma once\n#include "quickjs.h"\n')
        errors = self.errors()
        self.assertEqual(len(errors), 1)
        self.assertIn('Node.h:2', errors[0])

    def test_commented_include_does_not_count(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.h', '// #include "quickjs.h"\n')
        self.assertEqual(self.errors(), [])

    def test_type_names_count(self):
        for name in ['JSValue', 'JSValueConst', 'JSContext', 'JSRuntime', 'JSAtom', 'JSClassID', 'JSCFunction',
                     'JSStringView', 'js_malloc', 'js_free', 'js_malloc_rt', 'js_free_rt']:
            with self.subTest(name=name):
                self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'void f(' + name + '* x);\n')
                self.assertEqual(len(self.errors()), 1)

    def test_escape_hatch_counts(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'void f(Cx* ctx) { g(wr::qjs::raw(ctx)); }\n')
        self.assertEqual(len(self.errors()), 1)

    def test_backend_include_counts(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.h', '#include "Sources/Engine/QuickJS/QuickJSCx.h"\n')
        self.assertEqual(len(self.errors()), 1)

    def test_backend_dir_exempt(self):
        self.write(ROOT + 'WidgetRuntime/Sources/Engine/QuickJS/QuickJSCx.cpp', '#include "quickjs.h"\nJSValue v = JS_UNDEFINED;\n')
        self.write(ROOT + 'WidgetRuntime/Tests/QuickJS/QuickJSCxTests.cpp', 'JSValue v = JS_UNDEFINED;\n')
        self.assertEqual(self.errors(), [])

    def test_identifier_prefix_not_matched(self):
        # JavaScriptCore's names are not QuickJS's (they are the JavaScriptCore rule's: JavaScriptCoreTests).
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'int MY_JS_X = 0;\nJSValueRef r; JSContextRef c; JSObjectMake(c);\n')
        self.assertEqual([e for e in self.errors() if 'references QuickJS' in e], [])

    def test_out_of_scope_ignored(self):
        self.write('submodules/Other/Sources/X.cpp', 'JSValue v = JS_UNDEFINED;\n')
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/notes.txt', 'JSValue\n')
        self.assertEqual(self.errors(), [])

class JavaScriptCoreTests(TreeTestCase):
    """JavaScriptCore belongs in WidgetRuntime/Sources/Engine/JSC/ (spec §8): no allowlist, nothing else may use it."""

    def test_include_outside_backend_fails(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/A.cpp', '#include <JavaScriptCore/JavaScriptCore.h>\n')
        errors = self.errors()
        self.assertEqual(len(errors), 1, errors)
        self.assertIn('A.cpp:1: references JavaScriptCore', errors[0])

    def test_c_api_outside_backend_fails(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/A.cpp', 'void f(JSContextRef c) {}\n')
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/B.cpp', 'void g() {}\nvoid h() { JSObjectMake(0, 0, 0); }\n')
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/C.cpp', 'void k() { JSContextGroupSetExecutionTimeLimit(0, 0, 0, 0); }\n')
        errors = self.errors()
        self.assertEqual(len(errors), 3, errors)
        self.assertTrue(any('B.cpp:2: references JavaScriptCore' in e for e in errors), errors)

    def test_objc_and_swift_imports_fail(self):
        self.write(ROOT + 'WidgetRuntimeIOS/Sources/A.mm', '@import JavaScriptCore;\n')
        self.write(ROOT + 'MessageWidget/Sources/B.swift', 'import JavaScriptCore\n')
        self.assertEqual(len(self.errors()), 2, self.errors())

    def test_backend_and_its_tests_exempt(self):
        self.write(ROOT + 'WidgetRuntime/Sources/Engine/JSC/JSCCx.cpp', '#include <JavaScriptCore/JavaScriptCore.h>\nJSValueRef v;\n')
        self.write(ROOT + 'WidgetRuntime/Tests/JSC/T.cpp', 'JSGlobalContextRef g;\n')
        self.assertEqual(self.errors(), [])

    def test_quickjs_names_are_not_javascriptcore(self):
        self.write(ROOT + 'WidgetRuntime/Sources/Engine/QuickJS/Q.cpp', 'JSValue a; JSValueConst b; JSContext* c; JSRuntime* d;\n')
        self.assertEqual(self.errors(), [])

    def test_quickjs_backend_may_not_use_javascriptcore(self):
        self.write(ROOT + 'WidgetRuntime/Sources/Engine/QuickJS/Q.cpp', 'JSStringRef s;\n')
        self.assertTrue(any('references JavaScriptCore' in e for e in self.errors()), self.errors())

    def test_comments_and_strings_do_not_count(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/A.cpp', '// JSValueRef in a comment\nconst char* s = "JSObjectMake";\n')
        self.assertEqual(self.errors(), [])


if __name__ == '__main__':
    unittest.main()
