#!/usr/bin/env python3
"""Validate every group from an extracted evidence package, offline."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

import verify


def manifests(root):
    items = set()
    for line in (root / "SHA256SUMS").read_text(encoding="utf-8").splitlines():
        digest, name = line.split("  ", 1)
        path = (root / name).resolve()
        if not path.is_relative_to(root) or name in items:
            raise ValueError(f"unexpected file: {name}")
        items.add(name)
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f"checksum mismatch: {name}")
    runs = json.loads((root / "runs.json").read_text(encoding="utf-8"), object_pairs_hook=verify.unique)
    if "runs.json" not in items or set(runs) != set(verify.SUITES):
        raise ValueError("missing or unknown suite")
    for suite in runs:
        for p in (root / suite).iterdir():
            if p.suffix.lower() in (".png", ".json") and p.relative_to(root).as_posix() not in items:
                raise ValueError(f"unlisted observation: {p.name}")
    return runs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=Path.cwd())
    root = parser.parse_args().directory.resolve()
    try:
        runs = manifests(root)
    except (OSError, ValueError, TypeError) as exc:
        print("INCOMPLETE", exc)
        return 2
    failed, changed = [], []
    for suite in verify.SUITES:
        code = subprocess.call([sys.executable, "-B", verify.__file__, suite, root / suite])
        if code != 0:
            failed.append(suite)
        if code not in (0, 1) or (code == 0) is not runs[suite].get("passed"):
            changed.append(suite)
    print("Not passed:", ", ".join(failed) or "none")
    print("Different from archived verdict:", ", ".join(changed) or "none")
    return 2 if changed else int(bool(failed))


if __name__ == "__main__":
    raise SystemExit(main())
