#!/usr/bin/env python3
"""Offline verifier for one disposable official-client run, with or without outbound control."""
from argparse import ArgumentParser
import hashlib
import json
from pathlib import Path
import sys

from verify import PHRASE, WAV, flags, integer, png, require, unique, vendor

PROGRAMS = {
    'iFlyIMEConfig.exe': 'e8254b734036e6573f0d23a29efb38e887251adf0f3ecb6b4a9d23540b28fbfc',
    'iFlyVoice.exe': '7de9ec1dfc6d17c07beaa2671cfd9b8ec4d35efdf006cd3f3247ebde5d05ac1d',
    'iFlySpeechLogic.dll': '7eb19ad64ef7285bd953198a5c622a58c76952b445ea5819cc92deb23e26d181',
}
# Audited 700x260 crops of official 3.0.1756 in the isolated 100% desktop.
# Any new rendering needs human review before it can be accepted.
DEFAULT = '6e8f70954a5b30b2c47a68266fb9ede7534a36e5a23731b5d088af898c1713b6'
OFF = 'a030faf9e86bc35afd37d22bd7d51a3aeb06135ff654c99c6ebcc783692e4fcf'


def check_page(folder, name, expected):
    path = folder / ('cloud-' + name + '.png')
    require(hashlib.sha256(path.read_bytes()).hexdigest() == expected,
            f'{name} setting screenshot differs from reviewed reference')


def probe(p, kind):
    inflight = kind == 'in-flight'
    blocked = kind in ('blocked', 'in-flight')
    flags(p, 'networkStable played focusStable speechLogic')
    require(not p['error'] and p['localModules'] == [], 'probe error or known local engine seen')
    require(p['input'].startswith('CABLE Output') and p['output'].startswith('CABLE In') and
            all('VB-Audio' in p[a] for a in ('input', 'output')), 'wrong audio routing')
    require(integer(p, 'processId') > 0 and integer(p, 'sourceSamples') == 57023 and
            57023 <= integer(p, 'recordedSamples') <= 109023, 'PID or recording length')
    require(type(p['cosine']) in (float, int) and 0.98 <= p['cosine'] <= 1.0, 'cable similarity')
    n = integer(p, 'networkSamples')
    require(n == integer(p, 'moduleSamples') and n >= 30 and
            1 <= integer(p, 'popupSamples') <= n, 'sampling incomplete')
    active = integer(p, 'activeSamples')
    connected = integer(p, 'connectedSamples')
    require(0 < active <= n and integer(p, 'micReadErrors') == 0, 'no verified voice PID capture')
    if kind != 'observe':
        flags(p, 'exactProcess')
        require(integer(p, 'focusSamples') == n, 'focus observations incomplete')
        both = integer(p, 'activeAndConnected')
        speech = integer(p, 'connectedDuringSpeech')
        require(0 <= both <= min(speech, active) and speech <= connected <= n, 'inconsistent TCP')
        require(both == 0 if blocked else both > 0, 'simultaneous capture/TCP')
        if blocked:
            require(p['texts'] == [], 'interim text while egress blocked')
        else:
            require(p['texts'] and p['texts'][-1] == PHRASE, 'missing transcript trace')
    if blocked:
        if inflight:
            flags(p, 'blockedAtCapture')
            prior = integer(p, 'preBlockConnections')
            require(prior > 0 and integer(p, 'warmMic') > 0 and integer(p, 'blockMs') >= 0,
                    'no prior capture with TCP')
            require(prior + integer(p, 'postBlockConnections') == connected and speech == 0,
                    'TCP observed after speech onset or missing samples')
        else:
            require(connected == 0, 'cold block with TCP connection')
        require(p['text'] == '' and integer(p, 'firstTextMs') == -1, 'control produced text')
    else:
        require(0 < connected <= n and p['text'] == PHRASE and
                500 <= integer(p, 'firstTextMs') <= 11000, 'TCP connection, text or time mismatch')
    return (f'{kind}: PID={p["processId"]} mic={active} TCP={connected} samples={n} '
            f'cosine={p["cosine"]} text={p["text"]!r}')


def control(folder, record):
    require(record['stage'] == 'captured', 'control never completed')
    flags(record, 'ruleRemoved')
    for name in PROGRAMS:
        require(record['signatures'][name] == 'Valid', f'component signature error: {name}')
    require(record['labels']['off'] == record['labels']['reopen'] != record['labels']['before'],
            'setting was not persisted')
    check_page(folder, 'reopened', OFF)
    trials = record['trials']
    # Startup never counts as a pass for document-focus testing. An interruption
    # before playback and losses during playback have separate evidence.
    if 'cold' in record:
        for t in [record['cold'], *trials]:
            p = t['probe']
            if not t.get('complete') or p.get('startupFocusInterruptions'):
                print(f"STARTUP {t['kind']} interruptions={p.get('startupFocusInterruptions', 'unknown')} "
                      f"error={t.get('error', 'none')}")
    middle = 'in-flight' if record.get('inFlight') is True else 'blocked'
    require([t['kind'] for t in trials] == ['online', middle, 'restored-network'], 'unexpected phase order')
    for t in trials:
        require(t['complete'] is True and not t.get('error'), f"{t['kind']} incomplete: {t.get('error', '')}")
        if 'docPid' in t:
            require(integer(t, 'docPid') == integer(t, 'focusPidBefore') > 0, 'unexpected editor PID')
        print(probe(t['probe'], t['kind']))
        png(folder, 'cloud-' + t['kind'] + '-note')
    flags(record, 'ruleActive')
    require(len({t['probe']['processId'] for t in trials}) == 3, 'fresh processes not proved')
    require(record.get('restoreRequested') is True and not record.get('restoreError'), 'offline setting not restored')
    check_page(folder, 'restored', DEFAULT)


def verify(folder, observe):
    phase = 'observe' if observe else 'control'
    vendor(folder, 'cloud')
    r = json.loads((folder / ('cloud-' + phase + '.json')).read_text(encoding='utf-8-sig'),
                   object_pairs_hook=unique)
    require(r['phase'] == phase and not r.get('error') and not r.get('settingError'),
            'execution error: ' + str(r.get('error') or r.get('settingError')))
    require(r['sha'] == PROGRAMS and r['wav'] == WAV, 'changed Windows client, component or WAV')
    flags(r, 'originalInstalled link requestedOff')
    check_page(folder, 'before', DEFAULT)
    check_page(folder, 'off', OFF)
    if observe:
        require(r['stage'] == 'observed', 'no observation')
        print(probe(r['probe'], phase))
        print('OBSERVATION ONLY. No negative control. Restore:', r.get('restoreError') or 'see screenshot')
        return 2
    control(folder, r)
    flags(r, 'complete')
    print('PASS network dependence on tested clip. No known offline module observed. '
          'Cannot identify the server model or exclude all on-device processing.')
    return 0


def main():
    cli = ArgumentParser()
    cli.add_argument('folder', type=Path)
    cli.add_argument('--observe', action='store_true')
    args = cli.parse_args()
    try:
        return verify(args.folder, args.observe)
    except (OSError, KeyError, IndexError, TypeError, ValueError) as e:
        print('INCOMPLETE', e)
        return 1


if __name__ == '__main__':
    sys.exit(main())
