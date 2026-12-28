import json
import unittest

from evidence import check_focus, record


class FocusEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.rows = json.loads((record / "focused.json").read_text())
        self.controls = json.loads((record / "controls.json").read_text())

    def reject(self):
        with self.assertRaises(ValueError):
            check_focus(self.rows, self.controls)

    def test_missing_schedule(self):
        del self.rows["events-3"]
        self.reject()

    def test_ignored(self):
        self.rows["events-3"]["status"] = "ignored"
        self.reject()

    def test_timer_missing(self):
        key = next(k for k, v in self.rows.items() if v.get("terminal_timeout"))
        self.rows[key]["failed_events"][-1][3] = "action.end"
        self.reject()

    def test_acknowledged_without_cleanup(self):
        self.rows["queued-1"]["folders"][0]["foreignLeft"] = 1
        self.reject()

    def test_lost_pull(self):
        self.rows["cleaned-1"]["folders"][0]["pulls"] = 0
        self.reject()

    def test_reordered_record(self):
        states = self.rows["hold_both-1-0"]["calls"][0]["append_order"]
        states[2], states[3] = states[3], states[2]
        self.reject()

    def test_changed_wire_size(self):
        self.rows["width-1"]["sizes"][3][1] = 256
        self.reject()

    def test_missing_negative_control(self):
        del self.controls["create"]["changed-field"]
        self.reject()

    def test_failed_control_passed(self):
        self.controls["tl"]["tl-padding"] = 0
        self.reject()


if __name__ == "__main__":
    unittest.main()
