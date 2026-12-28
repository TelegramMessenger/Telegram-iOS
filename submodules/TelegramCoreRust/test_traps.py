import os
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

import linked


class TrapTests(unittest.TestCase):
    def exchange(self, output, code=1, response=None):
        seen = []

        def spawn(command, cwd, env, **_):
            seen.append(env)
            if response is not None:
                (Path(cwd) / "outputs.json").write_text(response)
            return subprocess.CompletedProcess(command, code, stdout=output.encode())

        with patch.dict(os.environ, {"TELEGRAM_CORE_LINKED_BUNDLE": "."}), \
                patch.object(linked.subprocess, "run", spawn):
            os.environ.pop("TELEGRAM_CORE_SIMULATOR", None)
            return linked.exchange("linked-sample_traps", [{"item": 1}, {"item": 2}]), seen

    def test_each_input_has_its_own_process(self):
        out, seen = self.exchange("TelegramCore/A.swift:12: Fatal error: gone\n")
        self.assertEqual(out, [{"trap": ["TelegramCore/A.swift", 12, "gone"]}] * 2)
        self.assertEqual(len(seen), 2)

    def test_trap_without_a_message(self):
        out, _ = self.exchange("TelegramCore/A.swift:7: Assertion failed\n")
        self.assertEqual(out[0], {"trap": ["TelegramCore/A.swift", 7, ""]})

    def test_glued_log_text_is_not_part_of_the_path(self):
        out, _ = self.exchange("08:54:38caTelegramCore/A+B.swift:9: Fatal error: x\n")
        self.assertEqual(out[0], {"trap": ["TelegramCore/A+B.swift", 9, "x"]})

    def test_serialization_trap(self):
        text = "TelegramApi: a.b has its flag bit set but no value"
        out, _ = self.exchange("log\n" + text + "\n")
        self.assertEqual(out[0], {"trap": [None, None, text]})

    def test_normal_exit_is_not_a_trap(self):
        with self.assertRaisesRegex(RuntimeError, "no trap"):
            self.exchange("TelegramCore/A.swift:7: Fatal error: x\n", code=0)

    def test_a_written_response_is_not_a_trap(self):
        with self.assertRaisesRegex(RuntimeError, "no trap"):
            self.exchange("TelegramCore/A.swift:7: Fatal error: x\n", response="[]")

    def test_a_silent_crash_is_not_a_trap(self):
        with self.assertRaisesRegex(RuntimeError, "no trap"):
            self.exchange("killed\n")


if __name__ == "__main__":
    unittest.main()
