"""Verify the B settings panel and a second, HUD-disabled native dictation session."""
import hashlib
import sys
from pathlib import Path

import verify as v


def check(folder, candidate):
    v.vendor(folder, "shortcuts")
    result = v.load(folder, "shortcuts")
    v.shortcuts(folder, result)
    v.flags(result, "voiceToggle hudToggle routeToggle originalOpenedAlone")
    v.require(result["panel"] == "B", "wrong settings layout")
    width, height = result["panelPixels"]
    v.require(width > 0 and height > 0 and abs(height - width * 449 / 404) <= 2,
              "expected compact 404 x 449 DIP panel")
    labels = result["menu"]
    v.require(all(label in labels for label in ("增强设置…", "测试快捷键", "复制上次离线结果", "讯飞原版设置…")),
              "incomplete tray menu")
    v.require(not any("润色" in label for label in labels), "retired tray command still visible")
    data = candidate.read_bytes()
    v.require(hashlib.sha256(data).hexdigest() == result["exeSHA256"].lower(), "wrong build")
    for value in ("润色", "--install-polish", "--test-polish", "llama-completion", "model.gguf"):
        for encoding in ("utf-8", "utf-16-le"):
            v.require(value.encode(encoding) not in data, f"retired executable marker {value}")
    for name in ("10-menu", "11-ifly", "15-hud-off", "16-route-off", "17-settings-reopened", "18-settings-restored", "19-original", "20-native"):
        v.png(folder, "hot-" + name)
    print("PASS compact B panel, tray menu, shortcuts, HUD and route toggles, original settings")
    name = "Notepad-hidden"
    doc = v.load(folder, name)
    v.require(result["exeSHA256"].lower() == doc["exeSHA256"].lower(), "different applications")
    detail = v.dictation(folder, "hud-hidden", name, doc)
    print("PASS hidden HUD, visible orb, focus, prefix, final text and caret", detail)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: python -B panel-verify.py observations build/ImeSolo.exe")
    try:
        check(Path(sys.argv[1]), Path(sys.argv[2]))
    except (ValueError, OSError, KeyError, IndexError, TypeError) as error:
        sys.exit(f"FAIL B panel: {error}")
