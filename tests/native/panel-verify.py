"""Verify the B settings panel and a second, HUD-disabled native dictation session."""
import sys
from pathlib import Path

import verify as v


def check(folder):
    v.vendor(folder, "shortcuts")
    result = v.load(folder, "shortcuts")
    v.shortcuts(folder, result)
    v.flags(result, "hudToggle routeToggle originalOpenedAlone")
    v.require(result["panel"] == "B", "wrong settings layout")
    for name in ("15-hud-off", "16-route-off", "17-settings-reopened", "18-settings-restored", "19-original"):
        v.png(folder, "hot-" + name)
    print("PASS B panel, shortcuts, HUD and route toggles, original settings")
    name = "Notepad-hidden"
    doc = v.load(folder, name)
    v.require(result["exeSHA256"].lower() == doc["exeSHA256"].lower(), "different applications")
    detail = v.dictation(folder, "hud-hidden", name, doc)
    print("PASS hidden HUD, visible orb, focus, prefix, final text and caret", detail)
    return result["exeSHA256"].lower()


def check_ai(folder, build):
    result = v.load(folder, "panel-ai")
    v.flags(result, "pass preserved")
    v.require(result["stage"] == "complete" and result["rejected"] == 16, "wrong offline integrity result")
    v.require(result["build"].lower() == build and len(result["launches"]) == 4, "wrong build or missing launch")
    v.require(result["model"].lower() == "f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43",
              "unexpected model fingerprint")
    stages = ("01-default", "02-progress", "03-enabled", "04-reopened",
              "05-disabled", "06-reopened", "07-rejected")
    frames = result["frames"]
    v.require([f["name"] for f in frames] == list(stages), "missing AI observation")
    for index, (label, frame) in enumerate(zip(stages, frames)):
        r, g, b = frame["pixel"]
        v.require(all(type(s) is int and 0 <= s <= 255 for s in (r, g, b)), "invalid pixel sample")
        enabled = g-r > 75
        v.require(enabled is frame["enabled"], label + ": inconsistent state")
        # Offline media can finish before the post-click frame. Do not use it
        # as timing or progress evidence unless separately inspected.
        if index != 1:
            v.require(enabled is (index in (2, 3)), label + ": unexpected switch")
        v.png(folder, "panel-ai-" + label)
    print("PASS B panel, optional offline AI toggle, restart, invalid model rejected")


if __name__ == "__main__":
    try:
        if len(sys.argv) == 4 and sys.argv[1] == "--ai-only":
            import hashlib
            check_ai(Path(sys.argv[2]), hashlib.sha256(Path(sys.argv[3]).read_bytes()).hexdigest())
            sys.exit(0)
        binary = check(Path(sys.argv[1]))
        if len(sys.argv) > 2:
            check_ai(Path(sys.argv[2]), binary)
    except (ValueError, OSError, KeyError, IndexError, TypeError) as error:
        sys.exit(f"FAIL B panel: {error}")
