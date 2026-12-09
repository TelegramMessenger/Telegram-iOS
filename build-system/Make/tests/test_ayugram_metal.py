from pathlib import Path
import json
import os
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[3] / 'build-system/prepare-ayugram-metal.sh'
STUB = '''#!/usr/bin/env python3
from pathlib import Path
import json, os, sys
root = Path(os.environ['AYUGRAM_METAL_TEST_ROOT'])
scenario = os.environ['AYUGRAM_METAL_TEST_SCENARIO']
name, args = Path(sys.argv[0]).name, sys.argv[1:]
with (root / 'calls').open('a') as f:
    f.write(json.dumps([name, args]) + '\\n')
if name == 'xcrun':
    if '--kill-cache' in args:
        (root / 'cache-cleared').touch()
        sys.exit(0)
    if scenario == 'installed':
        sys.exit(0)
    if scenario == 'cached' and (root / 'cache-cleared').exists():
        sys.exit(0)
    if not (root / 'imported').exists() or scenario in ['stuck', 'already-installed-unavailable']:
        sys.exit(1)
    count_path = root / 'probes'
    count = int(count_path.read_text()) + 1 if count_path.exists() else 1
    count_path.write_text(str(count))
    sys.exit(1 if scenario == 'delayed' and count < 3 else 0)
elif name == 'xcodebuild':
    if '-downloadComponent' in args:
        if scenario == 'download-fails':
            sys.exit(9)
        export = Path(args[args.index('-exportPath') + 1])
        if scenario != 'no-package':
            if scenario == 'exported-bundle':
                (export / 'MetalToolchain-test.exportedBundle').mkdir()
            else:
                (export / 'Metal Toolchain.dmg').write_bytes(b'test component')
    elif '-importComponent' in args:
        if '-importPath' not in args:
            sys.exit(64)
        package = Path(args[args.index('-importPath') + 1])
        assert package.exists()
        if scenario == 'import-fails':
            sys.exit(7)
        (root / 'imported').touch()
        if scenario.startswith('already-installed'):
            print('xcodebuild: error: Asset is already installed for Metal Toolchain test', file=sys.stderr)
            sys.exit(70)
'''


class AyuGramMetalTests(unittest.TestCase):
    def run_setup(self, scenario):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bin_dir = root / 'bin'
            bin_dir.mkdir()
            for name in ['xcrun', 'xcodebuild', 'xcode-select', 'sleep']:
                executable = bin_dir / name
                executable.write_text(STUB)
                executable.chmod(0o755)
            environment = dict(os.environ, AYUGRAM_METAL_TEST_ROOT=str(root),
                               AYUGRAM_METAL_TEST_SCENARIO=scenario,
                               PATH=str(bin_dir) + os.pathsep + os.environ['PATH'])
            result = subprocess.run(['bash', str(SCRIPT)], env=environment,
                                    capture_output=True, text=True, timeout=15)
            calls = [json.loads(line) for line in (root / 'calls').read_text().splitlines()]
            exports = [Path(args[args.index('-exportPath') + 1]) for name, args in calls
                       if name == 'xcodebuild' and '-downloadComponent' in args]
            self.assertTrue(all(not path.exists() for path in exports), 'temporary exports must be cleaned up')
            return result, calls

    def test_available_compiler_does_not_download(self):
        result, calls = self.run_setup('installed')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 1)

    def test_download_is_followed_by_import_and_cache_reset(self):
        result, calls = self.run_setup('missing')
        self.assertEqual(result.returncode, 0, result.stderr)
        commands = [' '.join([name] + args) for name, args in calls]
        download = next(i for i, cmd in enumerate(commands) if '-downloadComponent' in cmd)
        imported = next(i for i, cmd in enumerate(commands) if '-importComponent' in cmd)
        self.assertLess(download, imported)
        self.assertIn('-importPath', commands[imported])
        self.assertIn('--kill-cache', commands[imported + 1])
        self.assertIn('--no-cache', commands[imported + 2])

    def test_cached_failure_does_not_redownload_component(self):
        result, calls = self.run_setup('cached')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(any('-downloadComponent' in args for _, args in calls))

    def test_already_installed_error_requires_working_compiler(self):
        for scenario, expected in [('already-installed', 0), ('already-installed-unavailable', 1)]:
            with self.subTest(scenario=scenario):
                result, calls = self.run_setup(scenario)
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertTrue(any('-importComponent' in args for _, args in calls))

    def test_exported_bundle_is_imported_with_explicit_path(self):
        result, calls = self.run_setup('exported-bundle')
        self.assertEqual(result.returncode, 0, result.stderr)
        args = next(args for name, args in calls if name == 'xcodebuild' and '-importComponent' in args)
        self.assertIn('-importPath', args)
        self.assertTrue(args[args.index('-importPath') + 1].endswith('.exportedBundle'))

    def test_delayed_activation_retries_without_redownloading(self):
        result, calls = self.run_setup('delayed')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(sum('-downloadComponent' in args for _, args in calls), 1)
        self.assertEqual(sum(name == 'sleep' for name, _ in calls), 2)

    def test_permanently_unavailable_compiler_stops_after_bounded_probes(self):
        result, calls = self.run_setup('stuck')
        self.assertEqual(result.returncode, 1)
        self.assertIn('still unavailable', result.stderr)
        self.assertEqual(sum(name == 'xcrun' and 'metal' in args for name, args in calls), 14)

    def test_installation_errors_are_not_ignored(self):
        for scenario, expected in [('download-fails', 9), ('import-fails', 7), ('no-package', 1)]:
            with self.subTest(scenario=scenario):
                result, _ = self.run_setup(scenario)
                self.assertEqual(result.returncode, expected, result.stderr)
