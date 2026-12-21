import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

import lean_build


class ImportCheckTests(unittest.TestCase):
    ALLOWED = ['Init', 'Std.Data.HashMap', 'Std.Data.HashSet', 'SyncCore']

    def test_import_outside_the_allowed_prefixes_fails(self):
        text = 'import Init\nimport Lean.Elab\n\ndef x := 1\n'
        self.assertEqual(lean_build.disallowed_imports(text, self.ALLOWED), ['Lean.Elab'])

    def test_allowed_imports_pass(self):
        text = '/- import Lean -/\nimport Std.Data.HashMap\nimport SyncCore.Sequence\n\nnamespace X\n'
        self.assertEqual(lean_build.disallowed_imports(text, self.ALLOWED), [])

    def test_a_prefix_matches_whole_components_only(self):
        text = 'import Std.Data.HashMapExtra\nimport Std.Data.HashMap.Basic\n'
        self.assertEqual(lean_build.disallowed_imports(text, self.ALLOWED), ['Std.Data.HashMapExtra'])

    def test_module_system_import_forms_are_read(self):
        text = 'module\n\npublic import SyncCore.Sequence\nmeta import Lean.Meta\nimport all Init.Core\n'
        self.assertEqual(lean_build.disallowed_imports(text, self.ALLOWED), ['Lean.Meta'])


class SorryCheckTests(unittest.TestCase):
    def test_lean_4_34_sorry_warning_is_found(self):
        output = 'Proofs/Sequence.lean:22:8: warning: declaration uses `sorry`\n'
        self.assertTrue(lean_build.uses_sorry(output))

    def test_clean_output_has_no_sorry(self):
        self.assertFalse(lean_build.uses_sorry('Proofs/Sequence.lean: ok\n'))


SAMPLE_C = """static lean_object* _init_l_A_x___closed__0(void){
_start:
{ return lean_box(0); }
}
static lean_object* _init_l_A_x(void){
_start:
{ return lean_obj_once(&l_A_x___closed__0, &l_A_x___closed__0_once, _init_l_A_x___closed__0); }
}
LEAN_EXPORT lean_object* runtime_initialize_A(uint8_t builtin) {
l_A_x = _init_l_A_x();
lean_mark_persistent(l_A_x);
return lean_io_result_mk_ok(lean_box(0));
}
"""


class StdlibRewriteTests(unittest.TestCase):
    def test_init_functions_become_callable(self):
        text, problems = lean_build.make_init_functions_callable(SAMPLE_C)
        self.assertEqual(problems, [])
        self.assertNotIn('static lean_object* _init_l_', text)
        self.assertIn('lean_object* _init_l_A_x(void){', text)
        self.assertIn('lean_object* _init_l_A_x___closed__0(void){', text)

    def test_scalar_constants_init_functions_become_callable(self):
        scalar = ('static uint8_t _init_l_instDecidableTrue(void){\n_start:\n{ return 1; }\n}\n'
                  'LEAN_EXPORT lean_object* runtime_initialize_B(uint8_t builtin) {\n'
                  'l_instDecidableTrue = _init_l_instDecidableTrue();\nreturn lean_io_result_mk_ok(lean_box(0));\n}\n')
        text, problems = lean_build.make_init_functions_callable(scalar)
        self.assertEqual(problems, [])
        self.assertIn('uint8_t _init_l_instDecidableTrue(void){', text)
        self.assertNotIn('static uint8_t _init_l_', text)

    def test_an_assignment_without_a_callable_init_is_reported(self):
        broken = SAMPLE_C.replace('static lean_object* _init_l_A_x(void){', 'static inline lean_object* _init_l_A_x(void){')
        _, problems = lean_build.make_init_functions_callable(broken)
        self.assertEqual(problems, ['l_A_x = _init_l_A_x(): no callable _init_l_A_x'])


PACKAGE_C = """lean_object* initialize_Init(uint8_t builtin);
lean_object* initialize_Std_Data_HashMap(uint8_t builtin);
lean_object* initialize_SyncCore_Sequence(uint8_t builtin);
static bool _G_initialized = false;
LEAN_EXPORT lean_object* initialize_SyncCore_Core(uint8_t builtin) {
lean_object * res;
if (_G_initialized) return lean_io_result_mk_ok(lean_box(0));
_G_initialized = true;
lean_initialize_runtime_module();
res = initialize_Init(builtin);
if (lean_io_result_is_error(res)) return res;
lean_dec_ref(res);
res = initialize_Std_Data_HashMap(builtin);
if (lean_io_result_is_error(res)) return res;
lean_dec_ref(res);
res = initialize_SyncCore_Sequence(builtin);
if (lean_io_result_is_error(res)) return res;
lean_dec_ref(res);
return lean_io_result_mk_ok(lean_box(0));
}
"""


class StdlibInitRewriteTests(unittest.TestCase):
    STDLIB = ['Init', 'Init.Prelude', 'Std.Data.HashMap']

    def test_standard_library_initializer_calls_go_through_the_shaken_initializer(self):
        text, count = lean_build.rewrite_stdlib_init_calls(PACKAGE_C, self.STDLIB)
        self.assertEqual(count, 2)
        self.assertEqual(text.count('res = lean_sync_core_stdlib_init(builtin);'), 2)
        self.assertNotIn('initialize_Init(', text)
        self.assertNotIn('initialize_Std_Data_HashMap(', text)
        self.assertIn('res = initialize_SyncCore_Sequence(builtin);', text)
        self.assertIn('lean_object* lean_sync_core_stdlib_init(uint8_t builtin);', text)


class SrcsOrderTests(unittest.TestCase):
    """A library compiles its `srcs` in order, each module with only the earlier ones' .oleans: an import of a module
    listed later must fail its compile, not read an older build's .olean from the output tree (the one machine's
    phase B listed SyncCore/One before SyncCore/Sync, which it imports)."""

    def test_an_import_of_a_module_listed_later_is_reported(self):
        text = 'import SyncCore.Sync\nimport SyncCore.History.Host\n'
        self.assertEqual(lean_build.later_imports(text, ['SyncCore.Sync', 'SyncCore.Sched.Step']), ['SyncCore.Sync'])

    def test_imports_of_earlier_modules_pass(self):
        text = 'import SyncCore.Account.Step\nimport Init\n'
        self.assertEqual(lean_build.later_imports(text, ['SyncCore.Sync']), [])

    def test_compile_module_fails_before_running_lean(self):
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            src = os.path.join(directory, 'Boundary.lean')
            with open(src, 'w') as f:
                f.write('import SyncCore.Sync\n')
            status = lean_build.main(['compile-module', '--lean', os.path.join(directory, 'no-lean'), '--root', directory,
                                      '--src', src, '--olean', os.path.join(directory, 'B.olean'),
                                      '--ilean', os.path.join(directory, 'B.ilean'),
                                      '--later-modules', 'SyncCore.Sync,SyncCore.Sched.Step'])
            self.assertEqual(status, 1)
            self.assertFalse(os.path.exists(os.path.join(directory, 'B.olean')))


if __name__ == '__main__':
    unittest.main()
