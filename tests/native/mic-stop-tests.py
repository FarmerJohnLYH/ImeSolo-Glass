"""Replay fixed measurements and reject corrupted evidence without Windows."""
import json
import runpy
from copy import deepcopy
from pathlib import Path

here = Path(__file__).resolve().parent
check = runpy.run_path(str(here / 'mic-stop-verify.py'))['verify']
for mode in ('local', 'native'):
    path = here / 'results/1.8.0-rc.2' / f'mic-stop-{mode}.json'
    good = json.loads(path.read_text(encoding='utf-8-sig'))
    digest = good['exeSha'].lower()
    check(good, digest, mode)
    for reason in ('late capture', 'late write', 'missing replay', 'missing case',
                   'reopen', 'wrong binary', 'missing speech', 'early hide'):
        bad = deepcopy(good)
        samples = bad['cases'][0]['samples']
        replay = next(s for s in samples if s['phase'] == 'replay')
        active = next(s for s in samples if s['capturePid'])
        if reason == 'late capture':
            replay['capturePid'] = active['capturePid']
        elif reason == 'late write':
            replay['doc'] += '迟'
        elif reason == 'missing replay':
            samples[:] = [s for s in samples if s['phase'] != 'replay']
        elif reason == 'missing case':
            bad['cases'].pop()
        elif reason == 'reopen':
            replay['panel'] = True
        elif reason == 'wrong binary':
            bad['exeSha'] = '0' * 64
        elif reason == 'missing speech':
            samples[-1]['doc'] = ''
        elif reason == 'early hide':
            active.update(display='hidden', hud=False)
        try:
            check(bad, digest, mode)
        except (ValueError, IndexError, StopIteration):
            continue
        raise ValueError(f'accepted {reason} for {mode}')
    print(f'PASS {mode} microphone stop evidence and 8 negative cases')
