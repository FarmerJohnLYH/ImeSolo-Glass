"""Synthetic negative controls for the official-client observation verifier."""
from copy import deepcopy
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('cloud_verify', Path(__file__).with_name('cloud-verify.py'))
v = importlib.util.module_from_spec(spec)
spec.loader.exec_module(v)


def sample(blocked=False):
    return dict(input="CABLE Output (VB-Audio Virtual", output="CABLE In 16ch (VB-Audio Virtual",
                text="" if blocked else v.PHRASE, texts=[] if blocked else [v.PHRASE],
                error=None, processId=441, networkSamples=136, moduleSamples=136, focusSamples=136,
                connectedSamples=0 if blocked else 71, connectedDuringSpeech=0 if blocked else 45,
                activeAndConnected=0 if blocked else 39, activeSamples=39, popupSamples=133,
                firstTextMs=-1 if blocked else 6419, recordedSamples=109023, sourceSamples=57023,
                speechLogic=True, played=True, focusStable=True, networkStable=True,
                exactProcess=True, cosine=0.99991, localModules=[], micReadErrors=0)


class Verify(unittest.TestCase):
    def test_correct(self):
        for kind in ['observe', 'online', 'blocked', 'restored-network']:
            self.assertTrue(v.probe(sample(kind == 'blocked'), kind))

    def reject(self, updates, blocked=False):
        for key, value in updates.items():
            with self.subTest(key=key), self.assertRaises(ValueError):
                v.probe(dict(sample(blocked), **{key: value}), 'blocked' if blocked else 'online')

    def test_online(self):
        self.reject(dict(text='其他文本', firstTextMs=-1, texts=[], exactProcess=False,
                         input='Realtek Mic', output='Speaker', processId=0, focusSamples=3,
                         activeSamples=0, connectedSamples=0, connectedDuringSpeech=0, activeAndConnected=0,
                         moduleSamples=5, sourceSamples=1500, speechLogic=False, played=False, focusStable=False,
                         networkStable=False, cosine=0.1, localModules=['EdgeEsr.dll'], micReadErrors=1))

    def test_blocked(self):
        self.reject(dict(activeSamples=0, text=v.PHRASE, texts=['有输出'], firstTextMs=4321,
                         connectedSamples=10, localModules=['msc.dll'], activeAndConnected=11), blocked=True)

    def test_in_flight(self):
        p = dict(sample(True), connectedSamples=8, preBlockConnections=7,
                 postBlockConnections=1, warmMic=3, blockedAtCapture=True, blockMs=210)
        self.assertTrue(v.probe(p, 'in-flight'))
        for key, value in dict(preBlockConnections=0, warmMic=0, blockedAtCapture=False,
                               connectedDuringSpeech=1, postBlockConnections=0, activeSamples=0).items():
            with self.subTest(key=key), self.assertRaises(ValueError):
                v.probe(dict(p, **{key: value}), 'in-flight')

    def test_controls(self):
        r = dict(stage='captured', ruleActive=True, ruleRemoved=True,
                 signatures={k: 'Valid' for k in v.PROGRAMS}, restoreRequested=True,
                 labels=dict(before='a', off='b', reopen='b'), trials=[
                     dict(kind=kind, probe=dict(sample(j == 2), processId=j), complete=True)
                     for j, kind in enumerate(['online', 'blocked', 'restored-network'], 1)])
        with patch.object(v, 'check_page'), patch.object(v, 'png'), patch('builtins.print'):
            v.control(None, r)
            for key, val in dict(ruleActive=False, ruleRemoved=False, restoreRequested=False,
                                 restoreError='Lost focus', trials=r['trials'][1:]).items():
                with self.subTest(key=key), self.assertRaises(ValueError):
                    v.control(None, dict(r, **{key: val}))
            reused = deepcopy(r)
            reused['trials'][1]['probe']['processId'] = 1
            with self.assertRaises(ValueError):
                v.control(None, reused)


if __name__ == '__main__':
    unittest.main()
