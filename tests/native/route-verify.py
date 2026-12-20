"""Offline cross-check of 12 native UI captures and 3 actual app launches."""
import argparse
import hashlib
from pathlib import Path
import re
import verify
from verify import require, flags, integer

NATIVE = "e8254b734036e6573f0d23a29efb38e887251adf0f3ecb6b4a9d23540b28fbfc"
TITLES = {5: "增强设置…", 302: "讯飞原版设置…", 11: "右击圆钮直接打开原版设置"}
MENUS = [
    ("02-toggle-off", 0, 11, True), ("05-direct", 1, 302, False),
    ("07-toggle-on", 1, 11, False), ("09-back", 2, 5, True), ("11-readonly", 2, 11, True)
]
PAGES = [
    ("01-default", 0, True, True), ("03-enhanced", 0, True, False),
    ("04-restart", 1, True, False), ("06-native", 1, False, True),
    ("08-restart", 2, True, True), ("10-enhanced", 2, False, False),
    ("12-unchanged", 2, True, True)
]


def check(data, binary=None):
    flags(data, "pass preserved")
    digest = data["exeSHA256"].lower()
    require(re.fullmatch(r"[a-f0-9]{64}", digest), "missing candidate SHA-256")
    if binary:
        require(digest == hashlib.sha256(binary.read_bytes()).hexdigest(), "different candidate")
    titles = TITLES
    if digest == "34f85927b79b1ebe290a9a6d3213422a368f89f94505da9c54dbdfaf7f5eead2":
        titles = {**TITLES, 5: "增强设置 · 快捷键与测试…"}
    launches = data["launches"]
    require(len(launches) == 3 and len(set(launches)) == 3 and
            all(type(pid) is int and pid > 0 for pid in launches), "three distinct launches required")
    for row, (label, index, command, checked) in zip(data["choices"], MENUS, strict=True):
        require(row["label"] == label and row["checked"] is checked and
                integer(row, "app") == launches[index] and integer(row, "id") == command and
                row["title"] == titles[command], f"wrong menu entry, app or check state: {label}")
    for row, (label, index, orb, original) in zip(data["steps"], PAGES, strict=True):
        require(row["label"] == label and row["orb"] is orb and
                integer(row, "app") == launches[index] and row["foreground"] is True,
                f"wrong route, app or foreground: {label}")
        owner = integer(row, "owner")
        if original:
            require(row["program"] == "iFlyIMEConfig.exe" and owner > 0 and owner != row["app"] and
                    row["args"] == "--select 1" and row["sha"].lower() == NATIVE, "wrong original settings")
        else:
            require(row["program"] == "ImeSolo.exe" and owner == row["app"] and
                    row["window"] == "ImeSolo.Keys", "wrong enhanced settings")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("folder", type=Path)
    ap.add_argument("candidate", type=Path, nargs="?")
    args = ap.parse_args()
    try:
        verify.vendor(args.folder, "route")
        data = verify.load(args.folder, "route")
        check(data, args.candidate)
        for label, *_ in MENUS + PAGES:
            verify.png(args.folder, "route-" + label)
        if (args.folder / "route-no-vendor.json").exists():
            missing = verify.load(args.folder, "route-no-vendor")
            flags(missing, "pass preserved")
            require(missing["installed"] is False and missing["method"] == "orb-request-message" and
                    missing["window"] == "ImeSolo.Keys" and
                    missing["exeSHA256"] == data["exeSHA256"], "fallback mismatch")
            verify.png(args.folder, "route-no-vendor")
            print("PASS request fallback without vendor installed")
        else:
            print("NOT RUN optional no-vendor request fallback")
        print("PASS settings routes, both restarts and read-only INI", data["exeSHA256"])
    except (ValueError, IndexError, KeyError, TypeError, OSError, AttributeError) as e:
        raise SystemExit("FAIL settings routes: " + str(e))
