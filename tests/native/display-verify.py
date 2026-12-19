#!/usr/bin/env python3
"""Recheck the optional native Word, Excel, display layout and high-DPI suite.

0 = all requested environments covered, 1 = failure/incomplete evidence,
2 = blocked cases only. Never count plain 100% DPI or a single screen as a pass.
"""
import sys
from pathlib import Path
import verify as v


def check_monitor(root, desc, index):
    name = "Notepad-display" + str(index)
    report = v.load(root, name)
    verdict = v.dictation(root, "display", name, report)
    obs = report["observations"]
    samples = obs["placements"]
    area = desc["work"]
    v.require([s["stage"] for s in samples] == ["02-start", "03-partial"], "missing placement")
    dpi = samples[0]["dpi"]
    for s in samples:
        v.require(all(s[k] == area[k] for k in ("left", "top", "right", "bottom")),
                  "wrong monitor work area")
        v.require(s["dpi"] == dpi and dpi >= 96 and s["height"] == (54 * dpi + 48) // 96,
                  "popup scale mismatch")
        for a, b, p, z in (("left", "right", "x", "width"), ("top", "bottom", "y", "height")):
            v.require(area[a] <= s[p] < s[p] + s[z] <= area[b], "HUD clipped")
    print("PASS", name, dpi, "DPI", verdict)
    return dpi, report["exeSHA256"].lower()


def check(root):
    v.vendor(root, "display")
    failed = []
    blocked = []
    builds = set()
    apps = v.load(root, "mso")
    for name, app in (("WINWORD", "Word"), ("EXCEL", "Excel")):
        desc = apps[app]
        if desc["status"] == "not-installed" and desc["registered"] is False and not desc["files"]:
            blocked.append(app + " not installed")
            continue
        if desc["status"] != "captured":
            failed.append(app + " " + desc.get("diagnostic", desc["status"]))
            continue
        try:
            report = v.load(root, name)
            v.require(desc["registered"] and report["editor"] in desc["files"], "unverified Office binary")
            verdict = v.dictation(root, "display", name, report)
            if app == "Excel":
                v.require(report["committed"] == "A" + v.PHRASE * 2 + "7B", "Excel cell mismatch")
            builds.add(report["exeSHA256"].lower())
            print("PASS", app, verdict)
        except (OSError, ValueError, TypeError, KeyError, IndexError) as e:
            failed.append(f"{app} {e}")
    d = v.load(root, "display")
    if d.get("diagnostic"):
        failed.append(d["diagnostic"])
    v.require(d["restored"] is True and [(i["device"], i["screen"]) for i in d["before"]] ==
              [(i["device"], i["screen"]) for i in d["after"]], "display not restored")
    targets = d["active"]
    v.require(targets and d["cases"] == ["Notepad-display" + str(i) for i in range(len(targets))],
              "incomplete monitor matrix")
    dpi = []
    for index, screen in enumerate(targets):
        try:
            density, build = check_monitor(root, screen, index)
            dpi.append(density)
            builds.add(build)
        except (OSError, ValueError, TypeError, KeyError, IndexError) as e:
            failed.append(f"Monitor {index} {e}")
    if not any(d > 96 for d in dpi):
        blocked.append("No verified HUD above 96 DPI")
    if len({(t["screen"]["left"], t["screen"]["top"]) for t in targets}) < 2:
        blocked.append("Only one desktop display")
    if len(builds) > 1:
        failed.append("Inconsistent portable binaries")
    for problem in blocked:
        print("BLOCKED", problem)
    for problem in failed:
        print("FAIL", problem)
    return 1 if failed else (2 if blocked else 0)


if __name__ == "__main__":
    try:
        sys.exit(check(Path(sys.argv[1])))
    except (OSError, ValueError, TypeError, KeyError, IndexError) as ex:
        print("FAIL", ex)
        sys.exit(1)
