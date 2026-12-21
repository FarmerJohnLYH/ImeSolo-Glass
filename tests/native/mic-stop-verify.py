"""Recompute microphone stop invariants from observations, independent of producer flags."""
from hashlib import sha256
from pathlib import Path
import json
import sys

WAV = 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'
ACTIONS = ['Alt+F2', 'Esc', 'rapid', 'hide', 'exit', 'kill']


def require(value, why):
    if not value:
        raise ValueError(why)


def verify(report, digest, mode):
    require(report['mode'] == mode and mode in ('local', 'native'), 'mode')
    require(report['exeSha'].lower() == digest and report['wavSha'].lower() == WAV, 'hash')
    require([case['action'] for case in report['cases']] == ACTIONS, 'missing stop case')
    summary = []
    for case in report['cases']:
        name = case['action']
        samples = case['samples']
        external = name in ('hide', 'kill')
        stop = case['stopMs']
        require(all(a['ms'] <= b['ms'] for a, b in zip(samples, samples[1:])), 'clock')
        require(all(type(s['capturePid']) is int and s['capturePid'] >= 0 and
                    s['hud'] == (s['display'] != 'hidden') for s in samples), 'invalid observation')
        require(samples[0]['phase'] == 'idle' and not samples[0]['capturePid'] and
                not samples[0]['hud'] and not samples[0]['panel'], 'not quiet before start')
        before = [s for s in samples if s['phase'] in ('start', 'speech')]
        require(before[-1]['display'] == 'listening' and before[-1]['focus'], 'start indicator or focus')
        if name != 'rapid':
            require(before[-1]['capturePid'] > 0, 'capture not proven')
        if mode == 'local':
            pid = report['restartPid'] if name == 'kill' else report['shellPid']
            require(all(s['focus'] and s['capturePid'] in (0, pid) for s in samples), 'focus or owner')
        if name == 'Alt+F2':
            require(any(s['phase'] == 'speech' and s['capturePid'] for s in before), 'no speech capture')
            require('第二种意见' in samples[-1]['doc'][len(samples[0]['doc']):], 'no real dictation')
        hidden = next(i for i, s in enumerate(samples) if s['phase'] == 'stop' and not s['hud'])
        tail = samples[hidden:]
        require(0 <= tail[0]['ms']-stop < 8000, 'missing or late hide')
        require(all(not s['hud'] and s['doc'] == tail[0]['doc'] for s in tail), 'late HUD or text')
        silent = next(i for i, s in enumerate(tail) if not s['capturePid'] and not s['panel'])
        require(all(not s['capturePid'] and not s['panel'] for s in tail[silent:]), 'reopened')
        require(tail[silent]['ms']-tail[0]['ms'] <= (750 if external else 0), 'slow release')
        require(all(not s['capturePid'] or s['display'] == 'listening' for s in samples[:hidden+silent]
                    if not external or s['ms'] < stop), 'recorded outside listening')
        replay = [s for s in tail if s['phase'] == 'replay']
        require(replay[-1]['ms']-replay[0]['ms'] >= 3500 and replay[-1]['focus'], 'replay or focus')
        require(all(not s['capturePid'] for s in replay if s['ms'] >= tail[silent]['ms']), 'late audio')
        require(case['pass'] and case['lateChanges'] == case['reactivations'] == 0, 'probe failure')
        summary.append((name, tail[0]['ms']-stop, tail[silent]['ms']-stop, len(replay)))
    require(report['pass'] and report['stage'] == 'observed', 'incomplete report')
    return summary


if __name__ == '__main__':
    evidence, binary, engine = sys.argv[1:]
    data = json.loads(Path(evidence).read_text(encoding='utf-8-sig'))
    print(engine, verify(data, sha256(Path(binary).read_bytes()).hexdigest(), engine))
