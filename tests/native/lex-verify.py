#!/usr/bin/env python3
"""Replay the lexicon and correction probes without requiring the IME."""
import hashlib
from pathlib import Path
import sys
from verify import SETUP, TSF, load, png, require, vendor


BASE = dict(huanchongqu='缓冲区', erchashu='二叉树', xianchengchi='线程池',
            siyouhanshu='私有函数', gongxiangneicun='共享内存', bianyiyuanli='编译原理',
            zuiduanlujing='最短路径', duoxiancheng='多线程')
EXTENDED = dict(diguixiajiang='递归下降', banjiaqi='半加器', sanliebiao='散列表',
                zhenzhongji='帧中继', duolufuyongqi='多路复用器', chongruchengxu='重入程序',
                zhilingliushuixian='指令流水线', huijiluxian='汇集路线')
TYPO = dict(niaho='你好', zhognguo='中国', womne='我们', shenem='什么', daija='大家', jitaian='今天')
ADDITIONAL = dict(zhognxin='中心', zhognwen='中文', zhongugo='中国', beijign='北京', pignguo='苹果',
                  gognsi='公司', wagnluo='网络', pnegyou='朋友', sahnghai='上海', tiqani='天气',
                  zhongguorne='中国人', hsurufa='输入法')
PHRASE = dict(qzlex='凝露听写验收七三')
SECOND = {code: EXTENDED[code] for code in ('banjiaqi', 'zhenzhongji')}


def check(folder):
    vendor(folder, 'lex')
    d = load(folder, 'lex')
    require(d['setup'].lower() == SETUP and d['profile'].lower() == TSF, "Wrong fresh install")
    for label, digest in d['frames'].items():
        require(label.replace('-', '').isalnum(), "invalid label")
        file = 'lex-' + label
        png(folder, file)
        require(hashlib.sha256((folder / (file + '.png')).read_bytes()).hexdigest() == digest.lower(),
                'Screenshot changed ' + label)
    evidence = {}
    tracked_keys = any('key' in r for r in d['input'])
    for r in d['input']:
        stage, code = r['stage'], r['code']
        if tracked_keys or stage == 'second':
            require(r.get('key') == (50 if stage == 'second' else 32), f'{stage} {code} wrong key')
        evidence.setdefault(stage, {})
        require(code not in evidence[stage], 'duplicate observation')
        for phase in ('candidates', 'commit'):
            require(f'{stage}-{code}-{phase}' in d['frames'], 'missing capture')
        require(isinstance(r['actual'], str) and r['actual'].strip() and not r['actual'].startswith('(') and
                r['match'] is (r['actual'] == r['expected']), f'{stage} {code} inconsistent')
        evidence[stage][code] = r

    failed, incomplete = [], []

    def compare(expected, old, new):
        for stage in (old, new):
            require({k: row['expected'] for k, row in evidence.get(stage, {}).items()} == expected,
                    f'Incomplete comparison {stage}')
        changed, lost, hits = [], [], [0, 0]
        for key, text in expected.items():
            before, after = evidence[old][key]['actual'], evidence[new][key]['actual']
            print(f'{key:<20} {before!r} -> {after!r} target={text}')
            if before != text and after == text:
                changed.append(key)
            if before == text and after != text:
                lost.append(key)
            hits[0] += before == text
            hits[1] += after == text
        print(f'{old} {hits[0]}/{len(expected)} -> {new} {hits[1]}/{len(expected)}; '
              f'new {len(changed)}, lost {len(lost)}')
        return changed

    def pictures(*names):
        missing = [name for name in names if name not in d['frames']]
        require(not missing, 'Missing ' + ', '.join(missing))
    try:
        pictures('phrase-entry', 'phrase-before', 'phrase-added', 'phrase-reopened', 'phrase-after')
        require(compare(PHRASE, 'initial', 'added') and d.get('expansion') is True,
                'custom shortcut did not take effect')
        require(compare(PHRASE, 'removed', 'added') and d.get('removed') is True and
                evidence['removed']['qzlex']['actual'], 'custom shortcut still expands or result missing')
        print('PASS custom shortcut and removal')
    except ValueError as e:
        failed.append(str(e))
    try:
        pictures('controlled', 'category-before', 'category-downloaded', 'category-installed', 'category-reopened')
        if 'catalog-online' in d['frames'] or 'post-controlled' in d['frames']:
            pictures('catalog-online', 'post-controlled')
        require(d.get('downloadList') is True and d.get('persisted') is True,
                'computer lexicon not visible after reopening')
        print('PASS 计算机 8751 install and reopen')
        full = 'catalog-online' in d['frames'] or set(evidence.get('base', {})) & EXTENDED.keys()
        expected = BASE | EXTENDED if full else BASE
        changed = compare(expected, 'base', 'installed')
        if changed:
            print('OBSERVED target newly committed after download', *changed)
        else:
            print('No new correct first candidate after download')
        if tracked_keys:
            second = evidence.get('second', {})
            require({k: row['expected'] for k, row in second.items()} == SECOND, 'missing second candidate test')
            for code, text in SECOND.items():
                require(second[code]['actual'] == text, f'{code}: key 2 did not commit {text}')
                print('PASS second candidate committed with key 2', code, text)
        elif not changed:
            incomplete.append('No first-candidate gain or second-candidate commit evidence')
    except ValueError as e:
        failed.append(str(e))
    try:
        pictures('correction-off', 'correction-on')
        full = 'catalog-online' in d['frames'] or set(evidence.get('off', {})) & ADDITIONAL.keys()
        expected = TYPO | ADDITIONAL if full else TYPO
        changed = compare(expected, 'off', 'on')
        if changed:
            print('OBSERVED target newly committed with correction enabled', *changed)
        else:
            incomplete.append('No demonstrated correction benefit')
    except ValueError as e:
        failed.append(str(e))
    if d.get('optionsRestored') is not True or 'restored' not in d['frames']:
        failed.append('settings not restored')
    for problem in d['issues'] + failed:
        print('FAIL', problem)
    for problem in incomplete:
        print('UNPROVEN', problem)
    return 1 if d['issues'] or failed else (2 if incomplete else 0)


if __name__ == '__main__':
    try:
        sys.exit(check(Path(sys.argv[1])))
    except (KeyError, OSError, TypeError, AttributeError, IndexError, ValueError) as e:
        print('FAIL', e)
        sys.exit(1)
