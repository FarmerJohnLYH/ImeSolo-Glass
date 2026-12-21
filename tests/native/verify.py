#!/usr/bin/env python3
"""Check a downloaded native Windows observation directory. No network or dependencies."""
import argparse
import json
import re
from pathlib import Path, PureWindowsPath


def rounds(*apps):
    return tuple(f"{app}-{mode}" for app in apps for mode in ("zh", "en"))


SUITES = {
    "two": rounds("Code", "Kiro"),
    "chrome": rounds("Chrome"),
    "extra": rounds("Notepad", "Edge", "Chrome", "Npp"),
    "editors": ("Insiders", "VSCodium"),
    "classic": ("SciTE", "Notepad4", "Notepad3", "Notepad2", "AkelPad", "WordPad"),
    "web": ("Web-Edge-Input", "Web-Chrome-Editable", "Web-Edge-Rich",
            "Web-Chrome-Frame", "Web-Chrome-CodeMirror"),
    "office": ("Writer",),
    "more": ("Sublime", "gVim"),
    "orb": ("orb",),
    "stress": ("Code", "Kiro"),
    "rapid": ("Code", "Kiro"),
    "long": ("Code-5min",),
    "firefox": ("Web-Firefox-Input",),
    "shortcuts": ("shortcuts",),
}
EXE = {"Npp": "notepad++", "Edge": "msedge", "Insiders": "Code - Insiders",
       "Writer": "soffice", "Sublime": "sublime_text"}
STAGES = ("01-position", "02-start", "03-partial", "04-stop", "05-final", "06-caret")
KEY_SHOTS = ("01-default", "02-listen", "03-alt-f2", "04-conflict", "05-reserved",
             "06-test", "07-received", "08-ctrl-shift-w", "09-reopen")
PHRASE = "立法机关采纳了第二种意见。"
BUNDLED = "413aed5891e5e0aa57a1ffcb6e73e9ed1b1d94603d095442c650ebf58542c05d"
WAV = "aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912"
SETUP = "9ad30c26291b6b3fe2f1dbbf92af989378c5571fafd252ce5beff27e47f12038"
RESOURCE = "db5403759566a793e72d661e38dd22bf976928179561d50fe8c4cb73d306af07"
TSF = "00000000 0804 {b722b5d7-0c4c-4933-a7b9-df8c91f2c643} {0c7479af-f27f-488c-a46b-5bda6bf43e50}"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def flags(row, fields):
    missing = [field for field in fields.split() if row.get(field) is not True]
    require(not missing, "false or missing: " + ", ".join(missing))


def integer(row, key):
    n = row[key]
    require(type(n) is int, f"{key} must be an integer")
    return n


def unique(pairs):
    obj = {}
    for k, v in pairs:
        require(k not in obj, f"duplicate key {k}")
        obj[k] = v
    return obj


def load(folder, name):
    path = folder / (name + ".json")
    report = json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique)
    require(isinstance(report, dict), "expected one JSON report")
    for field in ("error", "snapshotError", "restoreError"):
        require(not report.get(field), f"{field}: {report.get(field)}")
    return report


def png(folder, stem):
    # Detect missing/truncated files even if the probe recorded a screenshot.
    with (folder / (stem + ".png")).open("rb") as f:
        require(f.read(8) == b"\x89PNG\r\n\x1a\n", f"{stem}: invalid PNG")
        f.seek(-12, 2)
        require(f.read() == b"\0\0\0\0IEND\xaeB\x60\x82", f"{stem}: incomplete PNG")


def vendor(folder, suite):
    v = load(folder, "vendor")
    flags(v, "registered typed switched tipVerified")
    require(v["stage"] == "pass" and v["signature"] == "Valid" and
            v["sha256"].lower() == SETUP, "installer or native IME setup")
    require(v["layout"] == "08040804" and v["active"].lower() == TSF and
            v["note"] == "你好", "wrong profile or Pinyin commit")
    g = v["glass"]
    flags(g, "pass applied")
    require(g["status"] == "applied" and integer(g, "applyExit") == 0 and
            g["originalSHA256"].lower() == RESOURCE and
            re.fullmatch("[a-f0-9]{64}", g["applySHA256"].lower()) and
            g["applySHA256"].lower() != RESOURCE, "theme not applied")
    if suite == "orb" or g.get("restored"):
        flags(g, "restored")
        require(integer(g, "restoreExit") == 0 and g["restoreSHA256"].lower() == RESOURCE,
                "theme restore did not reproduce original file")
    else:
        flags(g, "restoreSkipped")
    bars = [w for f in v["frames"] if f["label"] == "committed" for w in f["windows"]
            if w["process"] == "iFlyInput" and w["title"] == "StatusView" and w["visible"] is True]
    require(len(bars) == 1 and (bars[0]["width"], bars[0]["height"]) == (144, 25),
            "compact vendor status bar not observed after Pinyin commit")
    png(folder, "vendor-committed")


def verify_stages(folder, name, o, *, hud=True):
    english = name.endswith("-en")
    mode = 1 if english else 2
    require(o["requestedEnglish"] is english and integer(o, "dictationImeOpen") == mode,
            "wrong language round")
    initial = integer(o, "initialImeOpen")
    require(initial in (1, 2) and integer(o, "initialOrbLang") == 3 - initial and
            o["clickedEnglish"] is (english and initial == 2), "initial mode or click mismatch")
    frames = o["orbFrames"]
    require(tuple(x["stage"] for x in frames) == STAGES, "missing or unordered orb stages")
    pointer = (frames[0]["pointerX"], frames[0]["pointerY"])
    for i, f in enumerate(frames):
        stage = f["stage"]
        flags(f, "visible noActivate onTop languageMatches pointerStable foregroundStable focusStable")
        require(integer(f, "barRegion") == 1 and integer(f, "imeOpen") == mode and
                integer(f, "orbLang") == 3 - mode, f"{stage}: language or status bar")
        require((integer(f, "pointerX"), integer(f, "pointerY")) == pointer, f"{stage}: cursor moved")
        size = (integer(f, "dpi") * 24 + 48) // 96
        require(size > 0 and size == integer(f, "width") == integer(f, "height"), f"{stage}: orb size")
        state = integer(f, "state")
        # The short stop animation can end before the 55 ms screenshot.
        if i == 3:
            require(state in (1, 2, 3) and type(f["hudVisible"]) is bool, "invalid stop frame")
            if not hud:
                require(f["hudVisible"] is False, "disabled HUD visible at stop")
        else:
            live = i in (1, 2)
            require(state == (2 if live else 1) and f["hudVisible"] is (live and hud), f"{stage}: HUD or orb")
        png(folder, f"{name}-{stage}")


def verify_trace(o, expected, suite):
    entries = [(int(t), event) for line in o["trace"]
               for t, event in re.findall(r"^(\d+) (.+)$", line)]
    times = [t for t, _ in entries]
    require(times == sorted(times), "nonmonotonic trace")
    stages = [(t, e) for t, e in entries if e in ("position", "start", "play", "stop", "final", "marker", "pass")]
    require([e for _, e in stages] == "position start play stop final marker pass".split(), "missing trace stages")
    clock = {e: t for t, e in stages}
    audio = integer(o, "audioMs")
    first = integer(o, "firstWriteMs")
    require(0 < first < audio <= integer(o, "stopMs") and
            abs(clock["stop"] - clock["play"] - o["stopMs"]) <= 10, "invalid playback timing")
    require(audio >= 300000 if suite == "long" else 8800 <= audio <= 9000, "wrong fixture duration")
    # Some Scintilla builds return undecodable WM_GETTEXT before the first
    # valid Ctrl+S checkpoint. Only a real A<prefix>B counts as live text.
    reads = [(t - clock["play"], text) for t, e in entries
             for text in re.findall(r"^(?:autoSave|observed|Writer Ctrl\+S) (.+)$", e)
             if 0 < t - clock["play"] < audio]
    require(reads and abs(reads[0][0] - first) <= 10, "inconsistent first read time")
    updates = [(t, text[1:-1]) for t, text in reads
               if text.startswith("A") and text.endswith("B") and 2 < len(text) < len(expected)+2
               and expected.startswith(text[1:-1])]
    require(updates, "no matching pre-stop prefix on timeline")
    require(any(e == "saved A" + expected + "B" and clock["final"] <= t <= clock["marker"]
                for t, e in entries), "no exact saved document")
    require(any(e == "marker A" + expected + "7B" and clock["marker"] <= t <= clock["pass"]
                for t, e in entries), "missing caret marker between dictation and suffix")
    if suite == "long":
        require(any(t > 300000 and len(text) > len(expected) // 2 for t, text in updates),
                "no continued streaming after five minutes")
    if suite in ("two", "stress", "rapid"):
        target = "你好" if integer(o, "dictationImeOpen") == 2 else "nihao "
        typed = [e for t, e in entries if e.startswith("typed NIHAO: ") and clock["marker"] <= t <= clock["pass"]]
        require(typed == ["typed NIHAO: A" + expected + "7" + target + "B"], "actual keyboard language after dictation")
    if suite in ("stress", "rapid"):
        flags(o, "stress")
        require(integer(o, "cancelCycles") == integer(o, "passThrough") == 10,
                "expected ten cancels with HUD click-through")
        require([e for _, e in entries if e.startswith("cycle ")] ==
                [f"cycle {i}" for i in range(1, 11)], "missing stress cycles")
        if suite == "rapid":
            flags(o, "rapid")
            require(integer(o, "forcedModeChanges") == 0 and
                    not any(t.startswith("test Shift") for t in o["trace"]), "unexpected Shift manipulation")
        else:
            require(integer(o, "forcedModeChanges") == 1 and
                    f"test Shift during capture IME={3-o['dictationImeOpen']}" in o["trace"],
                    "Shift did not exercise a real IME mode change")
        checks = [tuple(map(int, m)) for _, e in entries
                  for m in re.findall(r"^cancel-check (\d+) mode=(\d+) label=(\d+) corrections=(\d+)$", e)]
        target = o["dictationImeOpen"]
        require([(n, m, label) for n, m, label, _ in checks] ==
                [(n, target, 3-target) for n in range(1, 11)], "missing or wrong cancel language evidence")
        counts = [row[3] for row in checks]
        require(counts == ([0]*10 if suite == "rapid" else [0]*4 + [1]*6),
                "mode kept drifting after cancel")
        # If the sixth cycle or a later keystroke makes the IME flip back,
        # don't count a later automatic recovery as a clean run.
        fifth = next(t for t, e in entries if e.startswith("cancel-check 5 "))
        for t, event in entries:
            m = re.fullmatch(r"mode=(\d+) label=(\d+)", event)
            if t > fifth and m:
                require((int(m[1]), int(m[2])) == (target, 3-target), "late mode drift")
    return updates[0][0], len(updates)


def dictation(folder, suite, name, d):
    flags(d, "pass desktopInteractive")
    if suite == "two" and name.endswith("-en") and d.get("version") == "1.8.0":
        flags(d, "legacyIgnored")
    parts = name.split("-")
    app = parts[1] if parts[0] == "Web" else parts[0]
    require(PureWindowsPath(d["editor"]).stem.lower() == EXE.get(app, app).lower(), "wrong executable")
    require(d["runtime"] == "installed" and d["tsf"].lower() == TSF and d["layout"] == "08040804",
            "installed iFlyIME profile not active")
    require(d.get("bundledEngine") == BUNDLED, "portable engine not verified in actual process")
    require(d["domain"] == "Windows WinMM VB-CABLE" and d["audioSHA256"].lower() == WAV and
            re.fullmatch("[0-9a-fA-F]{64}", d["exeSHA256"]), "audio fixture or executable metadata")
    expected = PHRASE * (68 if suite == "long" else 2)
    require(d["expected"] == expected, "reference text or repetition count")
    o = d["observations"]
    flags(o, "started stopped beforeStop exact caret checkOrb orbRecording orbReset languageVerified")
    hud = suite != "hud-hidden"
    require(o["startOverlay"] is hud and o["stopOverlay"] is hud, "wrong start or stop HUD state")
    if not hud:
        require(integer(o, "overlaySamples") == 0, "disabled HUD appeared")
    else:
        require(integer(o, "overlaySamples") > 0, "missing HUD")
    require(o["phase"] == "pass" and o["failure"] is None and integer(o, "foregroundEvents") == 0 and
            integer(o, "samples") > 0 and integer(o, "samples") >= integer(o, "overlaySamples"), "focus or overlay observation failed")
    require(o["input"].startswith("CABLE Output") and o["output"].startswith("CABLE Input"),
            "wrong virtual audio devices")
    # Anonymous accessibility events may be internal to an editor. Without a
    # target-specific trace we cannot label that run a clean no-event pass.
    require(integer(o, "focusEvents") == 0, "focus event observed; review target before accepting")
    verify_stages(folder, name, o, hud=hud)
    first_prefix, count = verify_trace(o, expected, suite)
    if app in ("Edge", "Chrome", "Firefox"):
        require(integer(o, "blurCount") == 0 and integer(o, "domStart") == integer(o, "domEnd") ==
                len(expected) + 2, "DOM blur or wrong selection")
        if parts[0] == "Web":
            flags(o, "armed structure")
            require(d["surface"] == parts[2] and integer(o, "domReads") > 0, "wrong or unread browser surface")
    if app == "gVim":
        require(d["insertMode"] == "i", "Vim insert mode not proven")
    if app == "Sublime":
        flags(o, "manualCheckpoint checkpoint")
    if app == "Writer":
        require(integer(o, "checkpoints") > 0, "missing Writer save checkpoint")
    return f"{o['audioMs']} ms audio, {first_prefix} ms first verified prefix, {count} partial updates"


def orb(folder, d):
    flags(d, "geometry english chinese focus labels folded corePass dictationPass restored exited")
    require(d["englishText"] == "nihao " and d["chineseText"] == "你好", "language switch typing")
    frames = {f["label"]: f for f in d["frames"]}
    cases = [f"{lang}-{end}" for lang in ("en", "zh") for end in ("f9", "esc")]
    required = {"01-zh", "02-en", "03-zh"} | {f"{c}-{k}" for c in cases for k in ("live", "idle", "typed")}
    require(set(frames) == required and len(d["frames"]) == len(required), "missing orb interaction frames")
    for label, f in frames.items():
        mode = 1 if label == "02-en" or label.startswith("en-") else 2
        require(f["foreground"] == frames["01-zh"]["foreground"] and integer(f, "barRegion") == 1 and
                integer(f, "decorationRegion") in (-1, 1), f"{label}: foreground or exposed status bar")
        require(f["orb"]["width"] == f["orb"]["height"] == 24 and f["mode"].endswith(f" open={mode}") and
                integer(f, "ImeSolo.OrbLang") == 3 - mode and
                integer(f, "ImeSolo.OrbState") == (2 if label.endswith("-live") else 1), f"{label}: orb state")
        png(folder, "orb-" + label)
    require([r["name"] for r in d["dictations"]] == cases, "missing F9 or Esc round")
    for row in d["dictations"]:
        flags(row, "pass focus pointerStable liveVisible modeStable")
        name = row["name"]
        en = name.startswith("en-")
        if name.endswith("-esc"):
            require(row["flipped"].endswith(" open=2" if en else " open=1"),
                    name + ": failed to force opposite language")
        require(row["before"] == row["after"] == row["during"] == frames[name + "-live"]["mode"] and
                row["langBefore"] == row["langAfter"] == (2 if en else 1) and
                row["live"] == 2 and row["idle"] == 1 and row["textBefore"] == row["textAfter"] and
                row["typed"] == ("nihao " if en else "你好") and row["pointerBefore"] == row["pointerAfter"],
                name + ": text, focus or mode changed")
    flags(d, "settings settingsFolded settingsCaptured settingsClosed pass")
    require(d["settingsArgs"] == "--select 1" and d["settingsBar"] == 1 and
            d["settingsFace"] in (-1, 1) and d["settingsSamples"] and
            d["settingsInvalidCount"] == d["settingsExposedCount"] == 0, "settings launch or bar exposure")
    for sample in d["settingsSamples"]:
        require(sample["orb"] is True and sample["invalid"] is False and sample["exposed"] is False and
                sample["bar"] in (-1, 1) and sample["face"] in ((-1, 1) if d.get("face") else (-3,)),
                "invalid settings sample")
    png(folder, "orb-04-input")
    return "both languages, four F9/Esc cycles, settings and restore"


def shortcuts(folder, d):
    flags(d, "pass conflict")
    require(integer(d, "preserved") == 369 and integer(d, "saved") == 1623,
            "expected Alt+F2 after conflict, then Ctrl+Shift+W after reopening")
    require(re.fullmatch("[0-9a-fA-F]{64}", d["exeSHA256"]), "missing executable SHA-256")
    for stage in KEY_SHOTS:
        png(folder, "hot-" + stage)
    return "nine shortcut snapshots, conflict and persisted binding"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=SUITES)
    parser.add_argument("observations", type=Path)
    args = parser.parse_args()
    suite, folder = args.suite, args.observations
    passed = 0
    builds = set()
    cases = SUITES[suite] if suite == "shortcuts" else ("vendor",) + SUITES[suite]
    for name in cases:
        try:
            if name == "vendor":
                vendor(folder, suite)
                detail = "signed iFlyIME, Pinyin and compact status bar"
            else:
                d = load(folder, name)
                if name == "orb":
                    detail = orb(folder, d)
                    builds.add(d["exeSHA256"].lower())
                elif name == "shortcuts":
                    detail = shortcuts(folder, d)
                    builds.add(d["exeSHA256"].lower())
                else:
                    detail = dictation(folder, suite, name, d)
                    builds.add(d["exeSHA256"].lower())
            print(f"PASS {name}: {detail}")
            passed += 1
        except (OSError, ValueError, KeyError, IndexError, AttributeError, TypeError, RecursionError) as exc:
            print(f"FAIL {name}: {exc}")
    total = len(cases)
    if len(builds) > 1:
        print("FAIL mixed ImeSolo executables")
    ok = passed == total and len(builds) <= 1
    print(f"{suite} {'PASS' if ok else 'FAIL'} {passed}/{total}"
          + (" including vendor" if "vendor" in cases else "")
          + (" SHA256=" + next(iter(builds)) if len(builds) == 1 else ""))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
