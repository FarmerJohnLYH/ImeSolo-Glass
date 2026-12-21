"""Build and check the portable ZIP without copying settings or optional components."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import sys

root = Path(__file__).resolve().parent.parent
directory = root / "portable"
previous = directory / "ImeSolo-1.7.0-Portable.zip"
baseline = "a2f9c862c5efcd9b59787ffaa3d1294c70dea85a727b913fbc00db0cad4d5eff"
target = directory / "ImeSolo-1.8.0-Portable.zip"
sums = directory / "SHA256SUMS"
runtime = "ImeSolo/runtime/"
program = "ImeSolo/ImeSolo.exe"
theme = "ImeSolo/Glass.exe"
docs = {"ImeSolo/" + name: (root / name).read_bytes() for name in ("README.md", "NOTICE")}


def require(ok, msg):
    if not ok:
        raise SystemExit(msg)


def digest(file):
    return sha256(file.read_bytes()).hexdigest()


def verify(archive, engine):
    with ZipFile(archive) as z:
        names = set(engine) | set(docs) | {program, theme}
        require(sorted(z.namelist()) == sorted(names), "Unexpected or duplicate entries")
        require(z.testzip() is None, "Failed ZIP integrity check")
        for name, data in {**engine, **docs}.items():
            require(z.read(name) == data, f"Changed file: {name}")
        exe = z.read(program)
        require(exe.startswith(b"MZ") and z.read(theme).startswith(b"MZ"), "Missing PE images")
        require("1.8.0".encode("utf-16-le") in exe, "Incorrect executable version")
        for marker in ("--install-polish", "--test-polish", "润色", "model.gguf", "llama-completion", "Qwen3", "ImeSolo-AI.log"):
            for encoding in ("utf-8", "utf-16-le"):
                require(marker.encode(encoding) not in exe, f"Unexpected executable string: {marker}")
        print(f"PASS {len(names)} entries, {len(engine)} identical runtime files, EXE {sha256(exe).hexdigest()}")


def main():
    require(sys.argv[1:] in ([], ["--check"]), "Usage: python tools/portable.py [--check]")
    require(digest(previous) == baseline, "Incorrect reference package")
    with ZipFile(previous) as z:
        engine = {name: z.read(name) for name in z.namelist() if name.startswith(runtime)}
    require(len(engine) == 15, "Wrong reference runtime")
    if len(sys.argv) == 1:
        files = {name: (root / "build" / Path(name).name).read_bytes() for name in (program, theme)}
        files.update(docs)
        files.update(engine)
        staging = target.with_suffix(".zip.tmp")
        try:
            with ZipFile(staging, "w") as z:
                for name, data in sorted(files.items()):
                    info = ZipInfo(name, (2026, 12, 21, 0, 0, 0))
                    info.create_system = 0
                    info.external_attr = 0x20
                    z.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=9)
            verify(staging, engine)
            staging.replace(target)
        finally:
            staging.unlink(missing_ok=True)
        lines = [x for x in sums.read_text().splitlines() if not x.endswith("  " + target.name)]
        sums.write_text("\n".join(lines + [f"{digest(target)}  {target.name}"]) + "\n", newline="\n")
    else:
        verify(target, engine)
    line = f"{digest(target)}  {target.name}"
    require(sums.read_text().splitlines().count(line) == 1, "Missing or incorrect archive checksum")
    print(line, target.stat().st_size)


if __name__ == "__main__":
    main()
