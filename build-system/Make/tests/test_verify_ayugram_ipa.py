import importlib.util
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
import zipfile

spec = importlib.util.spec_from_file_location('verify_ayugram_ipa', Path(__file__).parents[2] / 'verify-ayugram-ipa.py')
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


class VerifyAyuGramIpaTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name) / 'test.ipa'

    def make_ipa(self, platform=2, cpu=0x0100000C, fat=False, display_name='AyuGram'):
        binary = struct.pack('<8I', 0xFEEDFACF, cpu, 0, 2, 1, 24, 0, 0)
        binary += struct.pack('<6I', 0x32, 24, platform, 0, 0, 0)
        if fat:
            binary = struct.pack('>7I', 0xCAFEBABE, 1, cpu, 0, 32, len(binary), 2) + b'\0' * 4 + binary
        info = dict(CFBundleDisplayName=display_name, CFBundleIdentifier='app.ayugram.ios', CFBundleExecutable='Telegram', CFBundleVersion='1', CFBundleShortVersionString='13.5')
        with zipfile.ZipFile(self.path, 'w') as archive:
            archive.writestr('Payload/Telegram.app/Info.plist', plistlib.dumps(info))
            archive.writestr('Payload/Telegram.app/Telegram', binary)

    def test_accepts_device_arm64_and_reports_checksum(self):
        self.make_ipa()
        result = verifier.verify(self.path)
        self.assertEqual(result['platform'], 'iOS device')
        self.assertEqual(len(result['sha256']), 64)
        self.assertEqual(result['version'], '13.5')

    def test_accepts_arm64_slice_in_fat_macho(self):
        self.make_ipa(fat=True)
        self.assertEqual(verifier.verify(self.path)['architecture'], 'arm64')

    def test_rejects_arm64_simulator_which_lipo_cannot_distinguish(self):
        self.make_ipa(platform=7)
        with self.assertRaisesRegex(ValueError, 'device build'):
            verifier.verify(self.path)

    def test_rejects_other_architectures(self):
        self.make_ipa(cpu=0x01000007)
        with self.assertRaisesRegex(ValueError, 'not arm64'):
            verifier.verify(self.path)

    def test_rejects_wrong_app(self):
        self.make_ipa(display_name='Telegram')
        with self.assertRaisesRegex(ValueError, 'display name'):
            verifier.verify(self.path)

    def test_rejects_zip_without_main_app(self):
        with zipfile.ZipFile(self.path, 'w') as archive:
            archive.writestr('source.txt', 'not an IPA')
        with self.assertRaisesRegex(ValueError, 'exactly one'):
            verifier.verify(self.path)
