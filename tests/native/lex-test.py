"""Unit tests for the offline verifier; no IME or Windows session is launched."""
import contextlib
import io
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch

lex = runpy.run_path(str(Path(__file__).with_name('lex-verify.py')))
check = lex['check']


class Tests(unittest.TestCase):
    def setUp(self):
        frames = dict.fromkeys(('phrase-entry phrase-before phrase-added phrase-reopened phrase-after '
                              'controlled category-before category-downloaded category-installed '
                              'category-reopened correction-off correction-on restored').split(), 'fake')
        self.data = dict(frames=frames, setup=lex['SETUP'], profile=lex['TSF'], expansion=True,
                         removed=True, downloadList=True, persisted=True, optionsRestored=True,
                         issues=[], input=[])
        for stage, terms in [('initial', 'PHRASE'), ('added', 'PHRASE'), ('removed', 'PHRASE'),
                             ('base', 'BASE'), ('installed', 'BASE'), ('off', 'TYPO'), ('on', 'TYPO')]:
            for code, term in lex[terms].items():
                hit = stage in ('added', 'installed', 'on')
                row = dict(stage=stage, code=code, expected=term, actual=term if hit else '测试', match=hit)
                self.data['input'].append(row)
                for phase in ('candidates', 'commit'):
                    frames[f'{stage}-{code}-{phase}'] = 'fake'

    def replay(self):
        with patch.dict(check.__globals__, dict(load=lambda folder, name: self.data,
                                                vendor=lambda folder, name: None,
                                                png=lambda folder, name: None)), \
                patch.object(Path, 'read_bytes', return_value=b''), \
                patch('hashlib.sha256') as sha, contextlib.redirect_stdout(io.StringIO()):
            sha.return_value.hexdigest.return_value = 'fake'
            return check(Path('.'))

    def test_complete(self):
        self.assertEqual(self.replay(), 0)

    def add_full_set(self):
        self.data['frames'].update({'catalog-online': 'fake', 'post-controlled': 'fake'})
        for stage, terms in [('base', 'EXTENDED'), ('installed', 'EXTENDED'),
                             ('off', 'ADDITIONAL'), ('on', 'ADDITIONAL')]:
            for code, term in lex[terms].items():
                hit = stage in ('installed', 'on')
                self.data['input'].append(dict(stage=stage, code=code, expected=term,
                                                actual=term if hit else '测试', match=hit))
                for phase in ('candidates', 'commit'):
                    self.data['frames'][f'{stage}-{code}-{phase}'] = 'fake'

    def test_current_complete(self):
        self.add_full_set()
        self.assertEqual(self.replay(), 0)

    def test_missing_offline_control_after_catalog(self):
        self.add_full_set()
        self.data['frames'].pop('post-controlled')
        self.assertEqual(self.replay(), 1)

    def test_current_set_truncated(self):
        self.data['frames'].update({'catalog-online': 'fake', 'post-controlled': 'fake'})
        self.assertEqual(self.replay(), 1)

    def add_second(self):
        self.add_full_set()
        for row in self.data['input']:
            row['key'] = 32
            if row['stage'] == 'installed':
                row['actual'], row['match'] = '测试', False
        for code, term in lex['SECOND'].items():
            self.data['input'].append(dict(stage='second', key=50, code=code, expected=term,
                                           actual=term, match=True))
            for phase in ('candidates', 'commit'):
                self.data['frames'][f'second-{code}-{phase}'] = 'fake'

    def test_second_selected_with_unchanged_first(self):
        self.add_second()
        self.assertEqual(self.replay(), 0)

    def test_wrong_selection_key(self):
        self.add_second()
        self.data['input'][-1]['key'] = 32
        with self.assertRaisesRegex(ValueError, 'wrong key'):
            self.replay()

    def test_wrong_second_candidate(self):
        self.add_second()
        self.data['input'][-1].update(actual='真中级', match=False)
        self.assertEqual(self.replay(), 1)

    def test_missing_second_candidate(self):
        self.add_second()
        self.data['input'].pop()
        self.assertEqual(self.replay(), 1)

    def test_no_gain(self):
        for row in self.data['input']:
            if row['stage'] == 'base':
                row['actual'], row['match'] = row['expected'], True
        self.assertEqual(self.replay(), 2)

    def test_no_removal(self):
        self.data['removed'] = False
        self.assertEqual(self.replay(), 1)

    def test_malformed(self):
        self.data['input'][0]['match'] = True
        with self.assertRaisesRegex(ValueError, 'inconsistent'):
            self.replay()

    def test_missing_candidate(self):
        self.data['frames'].pop('added-qzlex-candidates')
        with self.assertRaisesRegex(ValueError, 'missing capture'):
            self.replay()

    def test_blank_baseline(self):
        self.data['input'][0]['actual'] = ''
        with self.assertRaisesRegex(ValueError, 'inconsistent'):
            self.replay()

    def test_missing_restoration(self):
        self.data['optionsRestored'] = False
        self.assertEqual(self.replay(), 1)

    def test_absent_download(self):
        self.data['downloadList'] = False
        self.assertEqual(self.replay(), 1)

    def test_no_corrected_typo(self):
        for row in self.data['input']:
            if row['stage'] == 'on':
                row['actual'], row['match'] = '原样', False
        self.assertEqual(self.replay(), 2)

    def test_incomplete_typo_set(self):
        self.data['input'].append(dict(stage='off', code='beijign', actual='测试', expected='北京', match=False))
        for phase in ('candidates', 'commit'):
            self.data['frames'][f'off-beijign-{phase}'] = 'fake'
        self.assertEqual(self.replay(), 1)

    def test_missing_control(self):
        self.data['input'].pop()
        self.assertEqual(self.replay(), 1)


if __name__ == '__main__':
    unittest.main()
