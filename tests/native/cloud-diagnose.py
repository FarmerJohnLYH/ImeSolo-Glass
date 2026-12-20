#!/usr/bin/env python3
"""Report a network interruption that STOPPED capture. Never returns success for equivalence."""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location('cloud_verify', Path(__file__).with_name('cloud-verify.py'))
v = importlib.util.module_from_spec(spec)
spec.loader.exec_module(v)
# Manually reviewed Windows 2022 screenshots (only the isolated document).
WRITTEN = 'b177b7d77606d1c92ba494b7011e0b848f8b888305164902c58f597629ae638c'
EMPTY = 'b51e5eab5380d6eb3dfade200e082edee76d705227e16f887d4add0798e9ccaf'
RESTORED = 'fd9c56ec1ceab00cf223883da0029cb405bb13f0dfe044bf0c5771292c5b0261'


def check(folder):
    v.vendor(folder, 'cloud')
    r = json.loads((folder / 'cloud-control.json').read_text(encoding='utf-8-sig'), object_pairs_hook=v.unique)
    v.flags(r, 'complete originalInstalled link requestedOff ruleActive ruleRemoved restoreRequested inFlight')
    v.require(r['stage'] == 'captured' and r['phase'] == 'control' and
              not any(r.get(k) for k in ['error', 'restoreError', 'settingError']), 'capture error')
    v.require(r['sha'] == v.PROGRAMS and r['wav'] == v.WAV and
              all(r['signatures'][k] == 'Valid' for k in v.PROGRAMS), 'program or WAV identity')
    for stem, expected in [('before', v.DEFAULT), ('off', v.OFF), ('reopened', v.OFF)]:
        v.check_page(folder, stem, expected)
    # The "voice long-text mode" border may be highlighted after restoring.
    v.require(hashlib.sha256((folder / 'cloud-restored.png').read_bytes()).hexdigest() in (RESTORED, v.DEFAULT),
              'unreviewed restored setting')
    trials = [r['cold'], *r['trials']]
    v.require([t['kind'] for t in trials] == ['cold-start', 'online', 'in-flight', 'restored-network'],
              'wrong phases')
    v.require(len({t['probe']['processId'] for t in trials}) == 4, 'reused process')
    for t in trials:
        p = t['probe']
        v.require(t['complete'] is True and not t.get('error') and
                  v.integer(t, 'docPid') == v.integer(t, 'focusPidBefore') > 0 and
                  v.integer(p, 'startupFocusInterruptions') == 0, 'incomplete or interrupted focus')
        if t['kind'] != 'in-flight':
            v.check_page(folder, t['kind'] + '-note', WRITTEN)
            print(v.probe(p, t['kind']))
            continue
        v.check_page(folder, t['kind'] + '-note', EMPTY)
        v.flags(p, 'blockedAtCapture networkStable played focusStable speechLogic exactProcess')
        n = v.integer(p, 'networkSamples')
        v.require(n == v.integer(p, 'moduleSamples') == v.integer(p, 'focusSamples') and n >= 30 and
                  1 <= v.integer(p, 'popupSamples') <= n and p['localModules'] == [] and
                  not p.get('error') and v.integer(p, 'processId') > 0, 'missing observations')
        v.require(p['input'].startswith('CABLE Output') and p['output'].startswith('CABLE In') and
                  all('VB-Audio' in p[k] for k in ('input', 'output')) and v.integer(p, 'sourceSamples') == 57023
                  and 57023 <= v.integer(p, 'recordedSamples') <= 109023 and
                  type(p['cosine']) in (int, float) and 0.98 <= p['cosine'] <= 1, 'cable not verified')
        v.require(v.integer(p, 'warmMic') > 0 and v.integer(p, 'preBlockConnections') > 0 and
                  v.integer(p, 'preBlockConnections') + v.integer(p, 'postBlockConnections') ==
                  v.integer(p, 'connectedSamples'), 'not active before blocking')
        v.require(all(v.integer(p, k) == 0 for k in ['connectedDuringSpeech', 'activeSamples',
                  'activeAndConnected', 'micReadErrors']) and p['text'] == '' and p['texts'] == [] and
                  v.integer(p, 'firstTextMs') == -1, 'not an interrupted-capture observation')
        print('in-flight: capture observed before block. No active voice-process capture during speech.')
    print('INCONCLUSIVE for fallback: virtual cable received the WAV, but the client stopped capturing.')


if __name__ == '__main__':
    arg = argparse.ArgumentParser()
    arg.add_argument('folder', type=Path)
    try:
        check(arg.parse_args().folder)
    except (OSError, ValueError, KeyError, TypeError, IndexError) as e:
        print('INVALID', e)
        sys.exit(1)
    sys.exit(2)
