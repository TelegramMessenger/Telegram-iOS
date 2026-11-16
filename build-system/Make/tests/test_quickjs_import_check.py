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

ALLOWLIST = QuickJSImportCheck.ALLOWLIST_PATH
ROOT = 'submodules/TelegramUI/Components/MessageWidget/'


class TreeTestCase(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.allow()

    def tearDown(self):
        shutil.rmtree(self.root)

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w', encoding='utf-8', newline='') as f:
            f.write(text)

    def allow(self, *paths):
        self.write(ALLOWLIST, '# Files that may still reference QuickJS.\n\n' + ''.join(path + '\n' for path in paths))

    def errors(self):
        return QuickJSImportCheck.check(self.root, use_git=False)


class CheckTests(TreeTestCase):
    def test_unlisted_reference_fails(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'void f(void* c) { JS_NewObject(c); }\n')
        errors = self.errors()
        self.assertEqual(len(errors), 1)
        self.assertIn('WidgetRuntime/Sources/DOM/Node.cpp:1', errors[0])

    def test_listed_reference_passes(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'void f(void* c) { JS_NewObject(c); }\n')
        self.allow(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp')
        self.assertEqual(self.errors(), [])

    def test_listed_clean_file_fails(self):
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'int f() { return 1; }\n')
        self.allow(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp')
        errors = self.errors()
        self.assertEqual(len(errors), 1)
        self.assertIn('no longer references QuickJS', errors[0])

    def test_listed_missing_file_fails(self):
        self.allow(ROOT + 'WidgetRuntime/Sources/DOM/Gone.cpp')
        errors = self.errors()
        self.assertEqual(len(errors), 1)
        self.assertIn('no longer exists', errors[0])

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
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/Node.cpp', 'int MY_JS_X = 0;\nJSValueRef r; JSContextRef c; JSObjectMake(c);\n')
        self.assertEqual(self.errors(), [])

    def test_out_of_scope_ignored(self):
        self.write('submodules/Other/Sources/X.cpp', 'JSValue v = JS_UNDEFINED;\n')
        self.write(ROOT + 'WidgetRuntime/Sources/DOM/notes.txt', 'JSValue\n')
        self.assertEqual(self.errors(), [])

    def test_unsorted_list_fails(self):
        self.write(ROOT + 'A.cpp', 'JSValue v;\n')
        self.write(ROOT + 'B.cpp', 'JSValue v;\n')
        self.allow(ROOT + 'B.cpp', ROOT + 'A.cpp')
        self.assertTrue(any('out of order' in e for e in self.errors()))

    def test_missing_allowlist_fails(self):
        os.remove(os.path.join(self.root, ALLOWLIST))
        self.assertTrue(any('missing' in e for e in self.errors()))


if __name__ == '__main__':
    unittest.main()
