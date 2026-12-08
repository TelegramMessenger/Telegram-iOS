import importlib.util
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest

spec = importlib.util.spec_from_file_location("AyuGramUnsigned", Path(__file__).parents[1] / "AyuGramUnsigned.py")
unsigned = importlib.util.module_from_spec(spec)
spec.loader.exec_module(unsigned)


class AyuGramUnsignedTests(unittest.TestCase):
    def test_patch_is_opt_in_and_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "build-system/bazel-rules/rules_apple/apple/internal/codesigning_support.bzl"
            target.parent.mkdir(parents=True)
            ios = target.parent / 'ios_rules.bzl'
            ios.write_text(('''    if platform_prerequisites.platform.is_device:
        processor_partials.append(
            partials.provisioning_profile_partial(
''') * 6)
            target.write_text('''    if (platform_prerequisites.platform.is_device and
        rule_descriptor.requires_signing_for_device and
        not provisioning_profile):
        fail("profile required")
''')
            unsigned.prepare_rules(directory)
            patched = target.read_text()
            patched_ios = ios.read_text()
            self.assertIn('"ayugram.unsigned" not in platform_prerequisites.features', patched)
            self.assertIn('fail("profile required")', patched)
            unsigned.prepare_rules(directory)
            self.assertEqual(target.read_text(), patched)
            self.assertEqual(ios.read_text(), patched_ios)

    def test_real_rules_keep_signed_profile_requirement_and_handle_unsigned_extensions(self):
        root = Path(__file__).resolve().parents[3]
        internal = Path('build-system/bazel-rules/rules_apple/apple/internal')
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / internal
            target.mkdir(parents=True)
            for name in ['codesigning_support.bzl', 'ios_rules.bzl']:
                (target / name).write_text((root / internal / name).read_text())
            unsigned.prepare_rules(directory)
            source = (target / 'ios_rules.bzl').read_text()
            condition = '''platform_prerequisites.platform.is_device and
        (provisioning_profile or "ayugram.unsigned" not in platform_prerequisites.features)'''
            self.assertEqual(source.count('if (' + condition + '):'), 6)
            for device in [False, True]:
                for has_profile in [False, True]:
                    for enabled in [False, True]:
                        prerequisites = SimpleNamespace(
                            platform=SimpleNamespace(is_device=device),
                            features=['ayugram.unsigned'] if enabled else [],
                        )
                        embed = eval('(' + condition + ')', {
                            'platform_prerequisites': prerequisites,
                            'provisioning_profile': has_profile,
                        })
                        self.assertEqual(embed, device and (has_profile or not enabled))

    def test_unknown_embedding_rules_are_rejected_without_partial_patch(self):
        root = Path(__file__).resolve().parents[3]
        internal = Path('build-system/bazel-rules/rules_apple/apple/internal')
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / internal
            target.mkdir(parents=True)
            signing = (root / internal / 'codesigning_support.bzl').read_text()
            (target / 'codesigning_support.bzl').write_text(signing)
            (target / 'ios_rules.bzl').write_text('changed upstream')
            with self.assertRaises(RuntimeError):
                unsigned.prepare_rules(directory)
            self.assertEqual((target / 'codesigning_support.bzl').read_text(), signing)

    def test_unknown_rules_version_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "build-system/bazel-rules/rules_apple/apple/internal/codesigning_support.bzl"
            target.parent.mkdir(parents=True)
            target.write_text("a different upstream implementation")
            with self.assertRaises(RuntimeError):
                unsigned.prepare_rules(directory)
