import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("AyuGramUnsigned", Path(__file__).parents[1] / "AyuGramUnsigned.py")
unsigned = importlib.util.module_from_spec(spec)
spec.loader.exec_module(unsigned)


class AyuGramUnsignedTests(unittest.TestCase):
    def test_patch_is_opt_in_and_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "build-system/bazel-rules/rules_apple/apple/internal/codesigning_support.bzl"
            target.parent.mkdir(parents=True)
            target.write_text('''    if (platform_prerequisites.platform.is_device and
        rule_descriptor.requires_signing_for_device and
        not provisioning_profile):
        fail("profile required")
''')
            unsigned.prepare_rules(directory)
            patched = target.read_text()
            self.assertIn('"ayugram.unsigned" not in platform_prerequisites.features', patched)
            self.assertIn('fail("profile required")', patched)
            unsigned.prepare_rules(directory)
            self.assertEqual(target.read_text(), patched)

    def test_unknown_rules_version_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "build-system/bazel-rules/rules_apple/apple/internal/codesigning_support.bzl"
            target.parent.mkdir(parents=True)
            target.write_text("a different upstream implementation")
            with self.assertRaises(RuntimeError):
                unsigned.prepare_rules(directory)
