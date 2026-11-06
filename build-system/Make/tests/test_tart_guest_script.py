"""Tests for the guest scripts TartBuild writes for vm-build and vm-test.

Run: python3 -m unittest discover -s build-system/Make/tests -v
"""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))

import TartBuild  # noqa: E402


class GuestScriptTests(unittest.TestCase):
    def test_the_preamble_mounts_metal_and_imports_certificates(self):
        preamble = TartBuild._guest_preamble()
        self.assertIn('set -e', preamble)
        self.assertIn('/Volumes/MetalToolchainCryptex', preamble)
        self.assertIn('cd /Users/Shared/telegram-ios', preamble)
        self.assertTrue(preamble.rstrip().endswith('ImportCertificates.py --path $HOME/telegram-build-input/certs'))

    def test_the_cache_host_lines(self):
        self.assertEqual(TartBuild._guest_cache_host_lines(None), '')
        self.assertEqual(TartBuild._guest_cache_host_lines('file:///Users/x/cache'), '')
        self.assertEqual(TartBuild._guest_cache_host_lines('grpc://cache:9092'), 'export CACHE_HOST="grpc://cache:9092"\n')
        auto = TartBuild._guest_cache_host_lines('grpc://@auto:9092')
        self.assertIn('export CACHE_HOST_IP="$(netstat -nr | grep default', auto)
        self.assertIn('export CACHE_HOST="grpc://$CACHE_HOST_IP:9092"', auto)


if __name__ == '__main__':
    unittest.main()
