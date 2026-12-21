"""Recheck all three measured Kiro integrity pairs against one exact binary."""
import hashlib
import json
import sys
from pathlib import Path

from verify import WAV, BUNDLED, flags, require


def verify(data, digest):
    flags(data, "candidatePass pass")
    require(data["stage"] == "complete" and data["harnessRid"] == 12288 and
            data["wav"].lower() == WAV and data["kiro"], "wrong setup")
    cases = data["cases"]
    require(len(cases) == 3, "incomplete integrity matrix")
    for row, pair in zip(cases, [(8192, 8192), (8192, 12288), (12288, 12288)]):
        require(row["baseline"] is False and row["version"] == "1.8.0" and
                row["sha256"].lower() == digest, "wrong portable binary")
        require((row["clientRid"], row["editorRid"]) == pair and row["stage"] == "complete",
                "incorrect measured integrity pair")
        flags(row, "pass")
        if pair[0] < pair[1]:
            flags(row, "explicitRefusal noticeVisible foregroundUnchanged documentUnchanged noDecoder")
            require(not row["beforeStop"] and row["firstWriteMs"] == -1 and row["audioMs"] == 0,
                    "unexpected recording at a privilege boundary")
        else:
            if pair[0] == 12288:
                require(row["restartEntry"] == "--restart-elevated", "restart entry untested")
            flags(row, "beforeStop exact caret")
            require(row["engine"] == BUNDLED and row["phase"] == "pass" and
                    row["documentUnchanged"] is False and 0 < row["overlaySamples"] <= row["samples"] and
                    row["focusEvents"] == row["foregroundEvents"] == 0 and
                    0 <= row["firstWriteMs"] < row["audioMs"] and 8800 <= row["audioMs"] <= 9000,
                    "incorrect audio, focus, overlay or text delivery")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: python -B levels-verify.py levels.json ImeSolo.exe")
    try:
        verify(json.loads(Path(sys.argv[1]).read_text(encoding="utf-8-sig")),
               hashlib.sha256(Path(sys.argv[2]).read_bytes()).hexdigest())
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
        sys.exit("FAIL integrity: " + str(e))
    print("PASS Kiro: medium, blocked before microphone/decoder, high restart entry")
