#!/usr/bin/env python3
"""Offline tests for display-verify.py. These do not claim Windows coverage."""
import contextlib
import copy
import io
from pathlib import Path
import runpy
import unittest
from unittest import mock

import verify

check = runpy.run_path(str(Path(__file__).with_name("display-verify.py")))["check"]


class DisplayChecks(unittest.TestCase):
    def setUp(self):
        room = {"left": 0, "top": 0, "right": 1600, "bottom": 1000}
        live = [dict(room, stage=st, x=370, y=850, width=350, height=81, dpi=144)
                for st in ("02-start", "03-partial")]
        panel = dict(device="panel0", work=room, screen=room)
        self.rows = {
            "display": dict(restored=True, before=[panel], after=[panel],
                            active=[panel], cases=["Notepad-display0"]),
            "Notepad-display0": dict(exeSHA256="hash", observations=dict(placements=live)),
            "mso": {app: dict(registered=False, files=[], status="not-installed")
                    for app in ("Excel", "Word")},
        }

    def run_check(self):
        with mock.patch.object(verify, "load", side_effect=lambda p, n: self.rows[n]), \
             mock.patch.object(verify, "vendor"), mock.patch.object(verify, "dictation"), \
             contextlib.redirect_stdout(io.StringIO()):
            return check(Path("."))

    def test_absence_is_not_success(self):
        self.assertEqual(self.run_check(), 2)

    def test_popups_must_not_clip(self):
        self.rows["Notepad-display0"]["observations"]["placements"][1]["x"] = 1450
        self.assertEqual(self.run_check(), 1)

    def test_wrong_window_scale(self):
        self.rows["Notepad-display0"]["observations"]["placements"][0]["height"] = 54
        self.assertEqual(self.run_check(), 1)

    def test_missing_restoration(self):
        self.rows["display"]["restored"] = False
        with self.assertRaisesRegex(ValueError, "not restored"):
            self.run_check()

    def test_all_targets_required(self):
        self.rows["display"]["active"].append(copy.deepcopy(self.rows["display"]["active"][0]))
        with self.assertRaisesRegex(ValueError, "incomplete"):
            self.run_check()


if __name__ == "__main__":
    unittest.main()
