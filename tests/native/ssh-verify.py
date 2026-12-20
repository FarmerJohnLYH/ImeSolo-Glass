"""Offline checks for native Windows VS Code Remote-SSH loopback evidence."""
import re
import sys
from pathlib import Path
import verify
from verify import require


def check_remote(d):
    file = d["fixture"]
    require(d["scope"] == "Windows loopback Remote-SSH" and d["stage"] == "pass"
            and re.fullmatch("[a-f0-9]{32}\\.txt", file), "not a completed loopback run")
    require(d["client"] and re.fullmatch(r"\d+\.\d+\.\d+.*", d["extensionVersion"])
            and re.fullmatch("[a-fA-F0-9]{64}", d["editorSHA256"]), "missing editor fingerprints")
    events = d["events"]
    require(events.count("authenticated") >= 3 and events.count("read") == 2
            and events.index("read") < events.index("powershell") < events.index("local-forward")
            and "read" in events[events.index("local-forward")+1:], "no authenticated tunnel to VS Code Server")
    expected = "A" + verify.PHRASE * 2 + "7B"
    require(d["before"] == "AB" and d["after"] == expected, "independent SSH reads disagree")
    entries = d["active"]
    for row in entries:
        require(row["scheme"] == "vscode-remote" and row["authority"] == "ssh-remote+imeqa"
                and row["file"] == file and row["remote"] == "ssh-remote"
                and row["extension"] == "ms-vscode-remote.remote-ssh"
                and row["version"] == d["extensionVersion"], "active editor isn't the remote fixture")
    texts = [r["text"] for r in entries if r["focused"] is True and r["dirty"] is False]
    require(texts and texts[0] == "AB" and texts[-1] == expected and "A"+verify.PHRASE*2+"B" in texts,
            "missing clean remote document transitions")
    require(any(text.startswith("A") and text.endswith("B") and 2 < len(text) < len(expected)-1
                and (verify.PHRASE * 2).startswith(text[1:-1]) for text in texts), "no saved remote prefix")
    last = entries[-1]
    require(last["text"] == expected and last["empty"] is True and last["focused"] is True
            and last["dirty"] is False and last["caret"] == len(expected)-1, "remote caret or selection")


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    try:
        verify.vendor(folder, "ssh")
        data = verify.load(folder, "Code-SSH")
        detail = verify.dictation(folder, "ssh", "Code-SSH", data)
        check_remote(data)
        print("PASS Windows Remote-SSH loopback", detail, data["exeSHA256"])
    except (OSError, KeyError, TypeError, ValueError, IndexError) as exc:
        raise SystemExit("FAIL Remote-SSH: " + str(exc))
