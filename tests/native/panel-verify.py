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


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]))
    except (ValueError, OSError, KeyError, IndexError, TypeError) as error:
        sys.exit(f"FAIL B panel: {error}")
