"""Recheck Kiro native SSH evidence locally. No profile, network, image or login needed."""
import hashlib
import re
import sys
import unicodedata
from pathlib import Path

import verify as v


def words(s):
    # Accept punctuation and space variation only. Newlines and PTY control
    # sequences must never be discarded when comparing the received input.
    return "".join(c for c in s if not unicodedata.category(c).startswith("P")
                   and unicodedata.category(c) != "Zs")


def check(report, digest):
    fixture = report["doc"]
    v.require(re.fullmatch(r"[a-f0-9]{32}\.txt", fixture), "invalid test document")
    v.require(report["stage"] == "complete" and report["before"] == "AB"
              and report["voice"] == "Native=1" and report["shortcut"] == "Alt+F2", "wrong mode")
    v.require(report["exeSHA256"].lower() == digest and report["audioSHA256"].lower() == v.WAV,
              "wrong EXE or WAV")
    v.require(report["layout"] == "08040804" and report["tsf"].lower() == v.TSF,
              "iFly input method missing")
    authority = "kiro-ssh+config-" + b"imeqa".hex()
    v.require(report["authority"] == authority and report["authenticated"] >= 3,
              "insufficient authenticated SSH sessions")
    v.require({"ui-started", "kiro-ssh", "fixture-active", "terminal-requested", "terminal-active"}
              <= set(report["events"]), "missing remote observer")
    active = report["active"]
    for row in active:
        v.require(row["remote"] == "kiro-ssh" and row["scheme"] == "vscode-remote"
                  and row["authority"] == authority, "unrelated editor")
    saved = [r for r in active if r["focused"] and r["dirty"] is False]
    v.require(saved and saved[0]["text"] == "AB", "wrong initial file")
    end = saved[-1]
    v.require(end["text"] == report["after"] and end["empty"] is True
              and end["caret"] == len(end["text"]) - 1, "wrong remote file or caret")
    phrase = words(v.PHRASE * 2)
    for section, expected, remote in (("file", "A" + phrase + "7B", "after"),
                                       ("terminal", "4" + phrase + "7", "terminalSSH")):
        result = report[section]
        row = result["observations"]
        v.flags(row, "started stopped beforeStop caret")
        v.require(row["phase"] == "pass" and not row["failure"] and row["samples"] > 0 and
                  row["foregroundEvents"] == row["focusEvents"] == 0, section + " lost focus")
        v.require(row["input"].startswith("CABLE Output") and row["output"].startswith("CABLE Input")
                  and 0 <= row["firstWriteMs"] < row["audioMs"] <= row["stopMs"],
                  section + " missing virtual microphone or live text")
        v.require(result["actual"] == report[remote] and words(report[remote]) == expected,
                  section + " SSH readback mismatch")
        v.flags(result, "pass")
        v.flags(row, "stockSeen")
        v.require(not row["startupFault"], section + " startup focus changed")
    v.flags(report, "pass remoteConfirmed")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: python -B tests/native/kiro-verify.py observations build/ImeSolo.exe")
    try:
        result = v.load(Path(sys.argv[1]), "Kiro-SSH")
        check(result, hashlib.sha256(Path(sys.argv[2]).read_bytes()).hexdigest())
    except (ValueError, OSError, KeyError, IndexError, TypeError, AttributeError) as exc:
        sys.exit("FAIL Kiro Remote SSH: " + str(exc))
    print("PASS Kiro Remote SSH file and terminal. No chat verification.")
