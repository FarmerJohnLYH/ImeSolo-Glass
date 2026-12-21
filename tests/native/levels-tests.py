"""Exercise the integrity validator with a fixed, previously observed test run."""
import json
import runpy
from copy import deepcopy
from pathlib import Path

here = Path(__file__).resolve().parent
check = runpy.run_path(str(here / 'levels-verify.py'))['verify']
data = json.loads((here / 'results/1.8.0/levels.json').read_text(encoding='utf-8'))
digest = data['cases'][0]['sha256'].lower()
check(data, digest)
bad = [
    (1, 'noDecoder', False), (1, 'foregroundUnchanged', False),
    (1, 'noticeVisible', False), (1, 'editorRid', 8192),
    (2, 'restartEntry', ''), (2, 'focusEvents', 1),
    (2, 'caret', False), (2, 'engine', 'x'), (0, 'sha256', '00'),
    (0, 'beforeStop', False), (0, 'firstWriteMs', 9000)
]
for i, key, value in bad:
    broken = deepcopy(data)
    broken['cases'][i][key] = value
    try:
        check(broken, digest)
    except ValueError:
        continue
    raise ValueError(f'accepted invalid row {i}, field {key}')
print(f'PASS integrity evidence and {len(bad)} negative cases')
