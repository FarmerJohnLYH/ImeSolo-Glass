from pathlib import Path
import re
import zipfile

root = Path('skin/glass')
if not root.exists():
    with zipfile.ZipFile('skin/glass.zip') as z:
        z.extractall(root)
files = sorted(root.glob('*/*'))
assert len(files) == 107
with open('build/art.rc','w') as rc, open('build/art.inc','w') as inc:
    rc.write('101 ICON "src/solo.ico"\n1 24 "src/glass.manifest"\n')
    for i, f in enumerate(files,1000):
        assert re.fullmatch(r'[a-zA-Z]+/[A-Za-z0-9_@.]+\.(png|bmp)',f.relative_to(root).as_posix())
        rc.write(f'{i} RCDATA "{f.as_posix()}"\n')
        inc.write('  {L"%s",L"%s",%s},\n' % (f.parent.name, f.name, i))
