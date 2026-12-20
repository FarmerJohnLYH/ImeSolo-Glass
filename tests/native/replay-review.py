"""Check the private 1.6.1 evidence ZIP offline without launching a Windows executable."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
BUNDLE = HERE.parents[1] / "portable" / "ImeSolo-1.6.1-Full-Portable.zip"
BUNDLE_SHA = "d4dd44f5aaaa0e57c5efb9e826427a5bc8ce05ffd64a88eaeb37e74d840cb3f1"


def verify(ok, msg):
    if not ok:
        raise ValueError(msg)


def replay(archive, work):
    sha = lambda b: hashlib.sha256(b).hexdigest()
    verify(sha(BUNDLE.read_bytes()) == BUNDLE_SHA, "Unexpected portable ZIP")
    main, theme = work / "ImeSolo.exe", work / "Glass.exe"
    with zipfile.ZipFile(BUNDLE) as pack:
        for path in (main, theme):
            path.write_bytes(pack.read("ImeSolo/" + path.name))
    with zipfile.ZipFile(archive) as files:
        names = set(files.namelist())
        verify(len(names) == len(files.namelist()), "Duplicate entries")
        verify(sum(e.file_size for e in files.infolist()) < 512 * 1024**2, "Oversized archive")
        checks = {}
        for line in files.read("SHA256SUMS").decode().splitlines():
            digest, name = line.split("  ", 1)
            verify(name not in checks and re.fullmatch(r"[A-Za-z0-9-]+/[A-Za-z0-9_-]+\.(?:txt|json|png)", name), name)
            checks[name] = digest
        verify(names == set(checks) | {"SHA256SUMS", "RUNS.json"}, "Unexpected evidence files")
        runs = json.loads(files.read("RUNS.json"))
        verify(set(runs) == {n.split("/")[0] for n in checks}, "Missing suite")
        for name, digest in checks.items():
            content = files.read(name)
            verify(sha(content) == digest, "Checksum mismatch " + name)
            dest = work / name
            dest.parent.mkdir(exist_ok=True)
            dest.write_bytes(content)
    print("Verified", len(checks), "records", flush=True)
    status = []
    def run(script, *args):
        print("Checking", script, flush=True)
        code = subprocess.call([sys.executable, "-B", "-u", str(HERE / script), *map(str, args)],
                               cwd=work, stderr=subprocess.STDOUT)
        status.append((script, code))
    for case in ("two", "stress"):
        run("verify.py", case, work / (case+"-a"))
    run("verify-selfcheck.py", work/"selfcheck-a", main, theme, BUNDLE)
    run("route-verify.py", work/"route-win1", main)
    run("cloud-diagnose.py", work/"cloud-win5")
    run("display-verify.py", work/"display-a")
    for suite in ("lex", "dual", "ssh"):
        folder = sorted(n for n in runs if n.startswith(suite+"-"))
        verify(folder, "No records for " + suite)
        for name in folder:
            run(("display" if suite=="dual" else suite)+"-verify.py", work/name)
    print("Exit codes:", status)
    if any(code not in (0,2) for _,code in status):
        return 1
    return 2 if any(code for _,code in status) else 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python -B tests/native/replay-review.py Windows-1.6.1-Checks.zip")
    with tempfile.TemporaryDirectory() as tmp:
        sys.exit(replay(Path(sys.argv[1]), Path(tmp)))
