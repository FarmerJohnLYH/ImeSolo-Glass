#!/usr/bin/env python3
"""Rebuild the native 3.0.1756 artwork, with no installed IME required.

Requires Python 3.9+, Inkscape 1.2+, ImageMagick 7, Noto Sans CJK SC Bold
and DejaVu Sans Bold. Only writes the generated files under glass/.
Run with: python make_glass.py
"""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

OUT = Path(__file__).resolve().parent / "glass"
NAVY = "#183a4b"
TEAL = "#00786f"
WHITE = "#ffffff"
DEFS = """
<defs>
 <linearGradient id="teal" x1="0.26" x2="0.68" y1="0" y2="1">
  <stop stop-color="#15bca1"/>
  <stop offset="0.60" stop-color="#009889"/>
  <stop offset="1" stop-color="#007477"/>
 </linearGradient>
 <linearGradient id="edge" x1="0" x2="0" y1="0" y2="1">
  <stop stop-color="#ffffff" stop-opacity=".96"/>
  <stop offset=".52" stop-color="#ffffff" stop-opacity=".15"/>
  <stop offset="1" stop-color="#ffffff" stop-opacity=".58"/>
 </linearGradient>
</defs>
"""


def rect(x, y, w, h, r, color, extra=""):
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}"'
            f' fill="{color}" {extra}/>')


def surface(w, h, r, top, bottom, floating=False):
    # For 33Mesh_TILE the stretch rectangle must be a single solid color.
    # Gradient stops sit inside the cap insets, away from repeated pixels.
    opacity = 'fill-opacity=".86"' if floating else ''
    body = f"""
    <defs><linearGradient id="pane" x1="0" x2="0" y1="0" y2="1">
      <stop stop-color="#ffffff"/>
      <stop offset="{top}" stop-color="#f0f9fb"/>
      <stop offset="{bottom}" stop-color="#f0f9fb"/>
      <stop offset="1" stop-color="#d6edf2"/>
    </linearGradient></defs>"""
    if floating:
        body += rect(1, 3, w-2, h-3, r, "#133b4d", 'opacity=".13"')
        body += rect(1, 2, w-2, h-3, r, "#133b4d", 'opacity=".09"')
    else:
        # Opaque Win32 status and 24-bit candidate backgrounds.
        body += rect(0, 0, w, h, 0, "#cadfe5")
    a = 1.5 if floating else 0.5
    foot = 1 if floating else 0
    body += rect(a, a, w-2*a, h-2*a-foot, r, "url(#pane)",
                 f'stroke="#aac8d1" {opacity}')
    body += rect(a+1, a+1, w-2*a-2, h-2*a-foot-2, r-1, "none",
                 'stroke="#ffffff" stroke-opacity=".94"')
    return body


def outline(d, c, weight=1.6):
    return (f'<path d="{d}" fill="none" stroke="{c}" stroke-width="{weight}"'
            ' stroke-linecap="round" stroke-linejoin="round"/>')


def mark(d, c):
    return f'<path d="{d}" fill="{c}"/>'


def mic(c):
    return (rect(8.6, 4.4, 4.8, 9.1, 2.4, c)
            + outline("M6.5 10.7a4.5 4.5 0 0 0 9 0 M11 15.3V18M9 18h4", c, 1.42))


def toolbar(key, pressed):
    c = WHITE if pressed else NAVY
    labels = {"jian": "简", "fan": "繁", "en": "英", "caption": "A"}
    if key in labels:
        font = "DejaVu Sans" if key == "caption" else "Noto Sans CJK SC"
        y = 16.5 if key == "caption" else 16.75
        return (f'<text x="11" y="{y}" font-family="{font}" font-size="16"'
                f' text-anchor="middle" font-weight="bold" fill="{c}">{labels[key]}</text>')
    if key == "cn":
        return outline("M4.75 6.7H17.25V14.2H4.75Z M11 3.2V18.8", c, 1.8)
    if key == "user":
        return (f'<circle cx="11" cy="7.4" r="3.1" stroke="{c}" stroke-width="1.6" fill="none"/>'
                + outline("M4.8 17.3c0-6.2 12.4-6.2 12.4 0Z", c))
    if key == "quanjiao":
        return f'<circle cx="11" cy="11" r="6.5" fill="{c}"/>'
    if key == "banjiao":
        return mark("M12 4a7.1 7.1 0 1 1-8 8A6.15 6.15 0 0 0 12 4Z", c)
    if key in ("punctuation", "half"):
        dot = "none" if key == "punctuation" else c
        return (f'<circle cx="7.25" cy="8.3" r="2.55" stroke="{c}" stroke-width="1.8" fill="{dot}"/>'
                + mark("M14.75 11a2.6 2.6 0 0 1 2.56 3.05Q17 17 13.9 18l-.75-1.1q1.95-.95 1.85-1.9a2.07 2.07 0 1 1-.25-4", c))
    if key == "set_up":
        return (rect(4, 4, 6, 6, 1.6, c) + rect(4, 12, 6, 6, 1.6, c)
                + rect(12, 12, 6, 6, 1.6, c)
                + rect(12.3, 4.3, 5.4, 5.4, 1.35, c, 'transform="rotate(45 15 7)"'))
    if key == "voice":
        return ("" if pressed else '<circle cx="11" cy="11" r="10.2" fill="url(#teal)"/>') + mic(WHITE)
    raise ValueError(key)


def control(key, c):
    if key == "setup":
        return (outline("M5.85 3H12.15L15.65 9L12.15 15H5.85L2.35 9Z", c, 1.55)
                + f'<circle cx="9" cy="9" r="2.45" fill="none" stroke="{c}" stroke-width="1.5"/>')
    if key == "help":
        return (f'<circle cx="9" cy="9" r="6.45" fill="none" stroke="{c}" stroke-width="1.45"/>'
                + outline("M7.15 7Q7.3 5.5 9 5.5C11.55 5.5 11.6 7.8 10.1 8.8Q9 9.45 9 10.4M9 12.5v.06", c, 1.45))
    paths = {
        "handwriting": "M3 13l.9-3L11.6 2.3l2.85 2.85-7.7 7.7L3 13.7Z M10 4l2.8 2.8 M9 15h6",
        "hide": "M4 12Q2.4 10.85 1.7 9Q5.1 2.9 11.2 4.5 M14 6Q15.6 7.15 16.3 9Q12.9 15.1 6.8 13.5 M3 15L15 3 M6.75 9A2.25 2.25 0 0 1 9 6.75 M11.25 9A2.25 2.25 0 0 1 9 11.25",
        "omega": "M2.8 14.8H6.75V13.4A5.65 5.65 0 1 1 11.25 13.4V14.8H15.2",
        "recovery": "M14.4 6.6A5.8 5.8 0 1 0 14.5 11.3 M14.5 3.1V6.6H11",
        "skin": "M2 5.6L6.55 2.9Q9 6.5 11.45 2.9L16 5.6L14.7 8.8L12.85 8V15H5.15V8L3.3 8.8Z",
        "voice": "M6.2 12.7H4Q2.4 12.7 2.4 11.1V4.4Q2.4 2.8 4 2.8H12.7Q14.35 2.8 14.35 4.4 M10 6.6h4.2q1.4 0 1.4 1.4v6q0 1.4-1.4 1.4H10q-1.4 0-1.4-1.4V8q0-1.4 1.4-1.4 M11.5 13.1h1.2",
        "minimum": "M4.7 9.25H13.3",
        "more": "M7 4.9L11.35 9L7 13.1",
    }
    return outline(paths[key], c, 1.8 if key in ("minimum", "more") else 1.45)


def artwork():
    # Each tuple is a stream path relative to default.dat, canvas and body.
    yield "StatusFrame/bg", 27, 27, surface(27, 27, 9.3, .34, .68, True)
    yield "CanidateFrame/compose_bkg", 57, 62, surface(57, 62, 3.6, .38, .93)
    yield "Voice/voice_main_bg", 40, 40, surface(40, 40, 11, .37, .73, True)
    yield "Voice/voice_main_mic", 66, 66, (
        '<circle cx="33" cy="34" r="31" fill="#155267" opacity=".15"/>'
        '<circle cx="33" cy="32" r="31" fill="url(#teal)" stroke="#018f87"/>'
        '<circle cx="33" cy="32" r="30" fill="none" stroke="url(#edge)" stroke-width="1.15"/>'
        f'<g transform="translate(6.6 4.6) scale(2.4)">{mic(WHITE)}</g>')
    # Style.xml statusButton tiles 3,3,22,22 even on a smaller button.
    for suffix, fill, line in (("h", "#d4eeef", "#b2dedc"), ("p", "#00887f", "#007772")):
        yield "StatusFrame/toolbtn_" + suffix, 27, 27, rect(.5, .5, 26, 26, 2.25, fill, f'stroke="{line}"')
    for key in "banjiao caption cn en fan half jian punctuation quanjiao set_up user voice".split():
        for state in ("", "_p"):
            yield "StatusFrame/" + key + state, 22, 22, toolbar(key, bool(state))
    for key in "handwriting help hide omega recovery setup skin voice".split():
        states = [""] if key == "skin" else ["", "_p"]
        if key == "voice":
            states.append("_disable")
        for state in states:
            c = {"": NAVY, "_p": WHITE, "_disable": "#96a9b1"}[state]
            yield "StatusFrame/bar_menu_" + key + state, 18, 18, control(key, c)
    for key in ("minimum", "more", "moreset"):
        for state in ("", "_p", "_suspension"):
            if key == "more" and state == "_suspension":
                continue
            background = rect(0, 0, 18, 18, 5, "#cae6e9") if state == "_p" else ""
            drawing = control("setup" if key == "moreset" else key, TEAL if state else NAVY)
            yield "Voice/voice_" + key + state, 18, 18, background + drawing


def build():
    with TemporaryDirectory() as temp:
        root = Path(temp)
        commands, exports = [], []
        for i, (name, w, h, body) in enumerate(artwork()):
            svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">{DEFS}{body}</svg>'
            (root / f"{i}.svg").write_text(svg, encoding="utf-8")
            for scale in ((1,) if name == "Voice/voice_main_bg" else (1, 2)):
                stem = name + ("@2x" if scale == 2 else "")
                ext = ".bmp" if name == "CanidateFrame/compose_bkg" else ".png"
                tmp = f"{i}-{scale}.png"
                commands.append(f"file-open:{i}.svg;export-type:png;export-filename:{tmp};export-dpi:{96*scale};export-do;file-close")
                exports.append((tmp, stem + ext, w * scale, h * scale))
        subprocess.run(["inkscape", "--shell"], input="\n".join(commands) + "\nquit\n",
                       text=True, check=True, cwd=root, stdout=subprocess.DEVNULL,
                       stderr=subprocess.PIPE)
        for tmp, dest, width, height in exports:
            # Both 24-bit BMPs use 3780 pixels/m. The PNGs have no pHYs.
            if dest.endswith(".bmp"):
                subprocess.run(["magick", tmp, "-alpha", "off", "-type", "TrueColor",
                                "-units", "PixelsPerInch", "-density", "96.012",
                                "BMP3:candidate.bmp"], cwd=root, check=True)
                src = root / "candidate.bmp"
                data = src.read_bytes()
                if (data[:2] != b"BM" or data[18:26] != width.to_bytes(4, "little") + height.to_bytes(4, "little")
                        or data[28:30] != b"\x18\x00" or data[38:46] != (3780).to_bytes(4, "little") * 2):
                    raise ValueError(f"Unexpected BMP layout: {dest}")
            else:
                # White pressed icons are grayscale; keep 8-bit RGBA for all.
                subprocess.run(["magick", "-quiet", tmp, "-define", "png:exclude-chunk=all",
                                "PNG32:resource.png"], cwd=root, check=True)
                src = root / "resource.png"
                data = src.read_bytes()
                if data[16:26] != width.to_bytes(4, "big") + height.to_bytes(4, "big") + b"\x08\x06":
                    raise ValueError(f"Unexpected PNG layout: {dest}")
            path = OUT / dest
            path.parent.mkdir(exist_ok=True, parents=True)
            if not path.is_file() or path.read_bytes() != data:
                path.write_bytes(data)
        print(f"{len(exports)} resources written to {OUT}")


if __name__ == "__main__":
    build()
