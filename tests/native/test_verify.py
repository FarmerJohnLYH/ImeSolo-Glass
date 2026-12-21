#!/usr/bin/env python3
"""Offline validator self-test ONLY. These synthetic records are not Windows test results.

Run python test_verify.py. The temporary folder and placeholder PNGs are removed
after each test. No network, credentials, Windows desktop, or vendor files needed.
"""
import base64
import contextlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import verify

PIXEL = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
BUILD = "ab" * 32


def enabled(names):
    return dict.fromkeys(names.split(), True)


def synthetic_editor(app, english):
    """Minimal fictional report matching the structure produced by Desktop.cs."""
    language = 1 if english else 2
    expected = verify.PHRASE * 2
    frames = []
    for i, stage in enumerate(verify.STAGES):
        live = i in (1, 2)
        frames.append(dict(stage=stage, imeOpen=language, orbLang=3-language, state=2 if live else 1,
                           hudVisible=live, barRegion=1, pointerX=20, pointerY=50, dpi=96, width=24, height=24,
                           **enabled("visible noActivate onTop languageMatches pointerStable foregroundStable focusStable")))
    events = ["0 position", "100 start", "1200 play", f"5200 autoSave A{verify.PHRASE}B",
              "10300 stop", "10900 final", f"11200 saved A{expected}B", "11300 marker",
              f"11700 marker A{expected}7B", "11800 pass"]
    events.insert(-1, f"11750 typed NIHAO: A{expected}7" + ("nihao " if english else "你好") + "B")
    obs = dict(input="CABLE Output", output="CABLE Input", trace=events, orbFrames=frames,
               initialImeOpen=2, initialOrbLang=1, requestedEnglish=english, clickedEnglish=english,
               dictationImeOpen=language, phase="pass", failure=None, foregroundEvents=0, focusEvents=0,
               samples=1000, overlaySamples=800, firstWriteMs=4000, stopMs=9100, audioMs=8877,
               **enabled("started stopped beforeStop exact caret startOverlay stopOverlay "
                         "checkOrb orbRecording orbReset languageVerified"))
    return {"pass": True, "desktopInteractive": True, "editor": app + ".exe",
            "runtime": "installed", "bundledEngine": verify.BUNDLED, "tsf": verify.TSF, "layout": "08040804",
            "domain": "Windows WinMM VB-CABLE", "audioSHA256": verify.WAV,
            "exeSHA256": BUILD, "expected": expected, "observations": obs}


class ValidatorSelfTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="synthetic-validator-only-")
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)

    def write(self, name, data):
        (self.folder / (name + ".json")).write_text(json.dumps(data), encoding="utf-8")

    def png(self, name):
        (self.folder / (name + ".png")).write_bytes(PIXEL)

    def seed(self):
        bar = dict(process="iFlyInput", title="StatusView", visible=True, width=144, height=25)
        glass = dict(status="applied", applyExit=0, originalSHA256=verify.RESOURCE,
                     applySHA256=BUILD, **enabled("pass applied restoreSkipped"))
        self.write("vendor", dict(stage="pass", signature="Valid", sha256=verify.SETUP, layout="08040804",
                                  active=verify.TSF, note="你好", glass=glass,
                                  frames=[dict(label="committed", windows=[bar])],
                                  **enabled("registered typed switched tipVerified")))
        self.png("vendor-committed")
        for app in ("Code", "Kiro"):
            for mode in ("zh", "en"):
                name = app + "-" + mode
                self.write(name, synthetic_editor(app, mode == "en"))
                for stage in verify.STAGES:
                    self.png(name + "-" + stage)

    def check(self, accepted, suite="two"):
        stream = io.StringIO()
        with patch.object(sys, "argv", ["verify.py", suite, str(self.folder)]), contextlib.redirect_stdout(stream):
            rc = verify.main()
        self.assertEqual(rc, 0 if accepted else 1, stream.getvalue())

    def test_hidden_hud_only_accepts_explicit_hidden_suite(self):
        name = "Notepad-hidden"
        for stage in verify.STAGES:
            self.png(name + "-" + stage)
        data = synthetic_editor("Notepad", False)
        obs = data["observations"]
        with self.assertRaises(ValueError):
            verify.dictation(self.folder, "hud-hidden", name, data)
        obs.update(startOverlay=False, stopOverlay=False, overlaySamples=0)
        for event in obs["orbFrames"]:
            event["hudVisible"] = False
        verify.dictation(self.folder, "hud-hidden", name, data)
        with self.assertRaises(ValueError):
            verify.dictation(self.folder, "extra", name, data)
        for event in obs["orbFrames"]:
            event["hudVisible"] = True
            with self.subTest(stage=event["stage"]), self.assertRaises(ValueError):
                verify.dictation(self.folder, "hud-hidden", name, data)
            event["hudVisible"] = False
        for key in ("overlaySamples", "focusEvents", "foregroundEvents"):
            obs[key] = 1
            with self.subTest(field=key), self.assertRaises(ValueError):
                verify.dictation(self.folder, "hud-hidden", name, data)
            obs[key] = 0

    def test_upgrade_ignores_legacy_switch(self):
        self.seed()
        for app in ("Code", "Kiro"):
            name = app + "-en"
            data = dict(synthetic_editor(app, True), version="1.8.0")
            self.write(name, data)
            self.check(False)
            self.write(name, dict(data, legacyIgnored=False))
            self.check(False)
            self.write(name, dict(data, legacyIgnored=True))
            self.check(True)

    def test_absent_reports(self):
        for suite in verify.SUITES:
            with self.subTest(suite=suite):
                self.check(False, suite)

    def test_missing_round_bad_json_and_missing_stage(self):
        self.seed()
        self.check(True)
        path = self.folder / "Kiro-en.json"
        original = path.read_bytes()
        path.unlink()
        self.check(False)
        path.write_bytes(b'{"pass":true,"pass":false}')
        self.check(False)
        path.write_bytes(original)
        (self.folder / "Kiro-zh-06-caret.png").unlink()
        self.check(False)

    def test_reject_inconsistent_evidence(self):
        self.seed()
        self.check(True)
        for path, bad in (
            ("pass", "false"), ("editor", "Kiro.exe"), ("exeSHA256", "00"*32),
            ("audioSHA256", "00"*32), ("observations.beforeStop", False),
            ("observations.firstWriteMs", 9999), ("observations.caret", False),
            ("observations.foregroundEvents", 1), ("observations.requestedEnglish", False),
            ("observations.orbFrames.1.orbLang", 1), ("observations.orbFrames.2.imeOpen", 0),
            ("observations.orbFrames.3.focusStable", False), ("observations.orbFrames.4.pointerX", 21),
            ("observations.orbFrames.5.noActivate", False), ("observations.orbFrames.2.hudVisible", False),
            ("observations.orbFrames.4.state", 2), ("observations.trace.3", "5200 autoSave AB"),
            ("observations.trace.6", "11200 saved AB"), ("observations.trace.8", "11700 marker A7B"),
        ):
            with self.subTest(field=path):
                data = synthetic_editor("Code", True)
                target = data
                *parents, key = path.split(".")
                for parent in parents:
                    target = target[int(parent) if parent.isdigit() else parent]
                target[int(key) if key.isdigit() else key] = bad
                self.write("Code-en", data)
                self.check(False)

    def test_reject_wrong_typed_mode_or_external_engine(self):
        self.seed()
        for issue in ("wrongMode", "missingProof", "externalEngine"):
            with self.subTest(issue=issue):
                record = synthetic_editor("Code", False)
                trace = record["observations"]["trace"]
                if issue == "wrongMode":
                    trace[-2] = trace[-2].replace("你好", "nihao ")
                elif issue == "missingProof":
                    del trace[-2]
                else:
                    record["bundledEngine"] = "ab" * 32
                self.write("Code-zh", record)
                self.check(False)

    def test_transient_focus_change_between_good_snapshots(self):
        self.seed()
        for key in ("foregroundEvents", "focusEvents"):
            with self.subTest(key=key):
                record = synthetic_editor("Code", True)
                record["observations"][key] = 1
                self.write("Code-en", record)
                self.check(False)

    def test_shortcuts_no_extra_menu_or_vendor_needed(self):
        keys = {"pass": True, "conflict": True, "preserved": 369, "saved": 1623, "exeSHA256": BUILD}
        self.write("shortcuts", keys)
        for label in verify.KEY_SHOTS:
            self.png("hot-" + label)
        self.check(True, "shortcuts")
        for key in ("pass", "conflict", "preserved", "saved"):
            self.write("shortcuts", {**keys, key: False})
            self.check(False, "shortcuts")
        self.write("shortcuts", keys)
        for label in verify.KEY_SHOTS:
            path = self.folder / ("hot-" + label + ".png")
            path.unlink()
            self.check(False, "shortcuts")
            self.png("hot-" + label)

    def test_rapid_requires_no_forced_change(self):
        self.seed()
        for app in ("Code", "Kiro"):
            editor = synthetic_editor(app, False)
            obs = editor["observations"]
            obs.update(stress=True, rapid=True, cancelCycles=10, passThrough=10, forcedModeChanges=0)
            obs["trace"][1:1] = [line for i in range(1, 11)
                                for line in (f"{i} cycle {i}", f"{i} cancel-check {i} mode=2 label=1 corrections=0")]
            self.write(app, editor)
            for stage in verify.STAGES:
                self.png(app + "-" + stage)
        self.check(True, "rapid")
        self.check(False, "stress")
        obs["forcedModeChanges"] = 1
        self.write("Kiro", editor)
        self.check(False, "rapid")

    def test_stress_requires_ten_cycles_and_a_real_change(self):
        self.seed()
        for app in ("Code", "Kiro"):
            editor = synthetic_editor(app, False)
            obs = editor["observations"]
            obs.update(stress=True, cancelCycles=10, passThrough=10, forcedModeChanges=1)
            recorded = []
            for i in range(1, 11):
                recorded.append(f"{i} cycle {i}")
                if i == 5:
                    recorded.append("test Shift during capture IME=1")
                recorded.append(f"{i} cancel-check {i} mode=2 label=1 corrections={int(i >= 5)}")
            obs["trace"][1:1] = recorded
            self.write(app, editor)
            for stage in verify.STAGES:
                self.png(app + "-" + stage)
        self.check(True, "stress")
        for field in ("cancelCycles", "passThrough", "forcedModeChanges"):
            old = obs[field]
            obs[field] = old - 1
            self.write("Kiro", editor)
            self.check(False, "stress")
            obs[field] = old

        trace = obs["trace"]
        for raw in ("6 mode=1 label=2", "6 mode=2 label=2"):
            idx = trace.index("6 cycle 6")
            obs["trace"] = trace[:idx] + [raw] + trace[idx:]
            self.write("Kiro", editor)
            self.check(False, "stress")
        obs["trace"] = [x.replace("corrections=1", "corrections=2") if "cancel-check 10 " in x else x for x in trace]
        self.write("Kiro", editor)
        self.check(False, "stress")
        # Replay both regressions: stale glyph after cycle six, wrong typing
        # mode after cycle nine. A successful later sample never erases either.
        for n, mode, label in ((6, 2, 2), (9, 1, 2), (8, 1, 1)):
            with self.subTest(cycle=n):
                obs["trace"] = [x.replace(f"cancel-check {n} mode=2 label=1",
                                          f"cancel-check {n} mode={mode} label={label}") for x in trace]
                self.write("Kiro", editor)
                self.check(False, "stress")

    def test_long_requires_streaming_beyond_five_minutes(self):
        self.seed()
        editor = synthetic_editor("Code", False)
        expected = editor["expected"] = verify.PHRASE * 68
        obs = editor["observations"]
        obs.update(audioMs=310097, stopMs=310400)
        obs["trace"][4:] = [
            f"303000 autoSave A{verify.PHRASE*66}B",
            "311600 stop", "312200 final", f"312600 saved A{expected}B",
            "312800 marker", f"313500 marker A{expected}7B", "313700 pass"]
        self.write("Code-5min", editor)
        for stage in verify.STAGES:
            self.png("Code-5min-" + stage)
        self.check(True, "long")
        del obs["trace"][4]
        self.write("Code-5min", editor)
        self.check(False, "long")


if __name__ == "__main__":
    unittest.main()
