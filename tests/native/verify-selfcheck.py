#!/usr/bin/env python3
"""Recheck the supplemental Windows QA captures against runtime and candidate."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

directory, candidate, theme, archive = map(Path, sys.argv[1:])
def digest(data): return hashlib.sha256(data).hexdigest()
def require(ok, name):
    if not ok: raise SystemExit("FAIL " + name)
def log(label): return (directory / f"selfcheck-{label}.txt").read_text(encoding="utf-8-sig")

r = json.loads((directory / "selfcheck.json").read_text(encoding="utf-8-sig"))
require(r["pass"] is True and r["build"] == digest(candidate.read_bytes()) and r["theme"] == digest(theme.read_bytes()), "candidate or theme SHA-256")
u = r["checks"]["update"]
require(u["exitCode"] == 0 and all(u[key] is True for key in ("pass", "noClientEqualDowngrade", "corruptRejected", "installed", "previous", "config", "noPart")), "updater")
require("OK corrupted update refused" in log("update") and f"bytes={candidate.stat().st_size}" in log("update"), "fixture")
w = r["checks"]["ui"]
assertions = [row for row in log("ui").splitlines() if row.startswith("OK ")]
require(w["pass"] is True and w["exitCode"] == 0 and w["passedAssertions"] == assertions and len(set(assertions)) == 20 and "failures=0" in log("ui"), "UI")
p = r["checks"]["portable"]
if r["version"] == "1.8.0":
    require(p["retiredCommandsRejected"] is True, "retired commands")
require(p["pass"] is True and p["exitCode"] == 0 and p["transcript"] == '立法机关采纳了第二种意见。' and p["transcript"] in log("decode"), "decode")
require(p["audioSHA256"] == "aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912", "audio SHA-256")
require(p["invalidExit"] == p["corruptExit"] == 1 and '组件校验失败' in p['corruptMessage'] and '组件校验失败' in log('integrity') and log('invalid').strip(), "malformed WAV / DLL")
with zipfile.ZipFile(archive) as z:
    prefix = "ImeSolo/runtime/"
    checks = {name[len(prefix):]:digest(z.read(name)) for name in z.namelist() if name.startswith(prefix) and not name.endswith("/")}
    require(len(checks)==15 and checks==p["runtimeHashes"], "runtime SHA-256")
print("PASS updater, UI, portable decode, bad WAV + DLL, 15 runtime hashes", r["build"])
