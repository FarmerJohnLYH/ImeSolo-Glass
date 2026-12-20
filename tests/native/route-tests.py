"""Synthetic verifier self-tests only. They do not assert desktop success."""
import runpy
from pathlib import Path
from copy import deepcopy

ver = runpy.run_path(str(Path(__file__).with_name("route-verify.py")))
pids = [101, 103, 105]
fixture = dict(launches=pids, choices=[], steps=[], preserved=True, exeSHA256="a"*64)
fixture["pass"] = True
for label, index, command, checked in ver["MENUS"]:
    fixture["choices"].append(dict(label=label, app=pids[index], id=command, title=ver["TITLES"][command],
                                   checked=checked))
for label, index, orb, stock in ver["PAGES"]:
    row = dict(label=label, app=pids[index], orb=orb, foreground=True)
    if stock:
        row.update(program="iFlyIMEConfig.exe", owner=202, args="--select 1", sha=ver["NATIVE"])
    else:
        row.update(program="ImeSolo.exe", owner=pids[index], window="ImeSolo.Keys")
    fixture["steps"].append(row)
check = ver["check"]
check(fixture)

bad = [
    lambda d: d.update(preserved=False),
    lambda d: d.update(launches=[101, 101, 105]),
    lambda d: d["steps"].pop(),
    lambda d: d["steps"][0].update(sha="b"*64),
    lambda d: d["steps"][2].update(owner=101),
    lambda d: d["steps"][2].update(orb=False),
    lambda d: d["steps"][3].update(args="--select 0"),
    lambda d: d["steps"][4].update(foreground=False),
    lambda d: d["choices"][1].update(checked=True),
    lambda d: d["choices"][2].update(id=5),
    lambda d: d["choices"][4].update(title="changed")
]
for corrupt in bad:
    sample = deepcopy(fixture)
    corrupt(sample)
    try:
        check(sample)
    except ValueError:
        continue
    raise SystemExit(f"FAIL verifier accepted invalid sample at line {corrupt.__code__.co_firstlineno}")
print(f"PASS settings verifier self-tests, including {len(bad)} negative cases")
