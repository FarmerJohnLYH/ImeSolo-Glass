"""Generate the four small, alpha-blended tray resources with Python 3."""
from math import hypot
from pathlib import Path
import struct


def glyph(name, x, y):
    # All geometry is in 16px tray coordinates. Use whole-pixel strokes
    # where possible so the four glyphs remain different without color.
    if name == "solo":
        capsule = hypot(x - 8, max(0, abs(y - 6) - 1.5)) <= 2
        cradle = 3.2 <= hypot(x - 8, max(0, y - 7)) <= 4.6 and y >= 6
        return capsule or cradle or (abs(x - 8) <= 0.85 and 11 <= y < 13.5)
    if name == "recording":
        return any(hypot(x - c, max(0, abs(y - 8) - h)) <= 1
                   for c, h in [(4.5, 1.5), (8, 4), (11.5, 2.5)])
    if name == "transcribing":
        return any(hypot(max(0, 4.8 - x, x - end), y - mid) <= 0.88
                   for mid, end in [(4.5, 11.2), (8, 11.2), (11.5, 8.5)])
    curve = 1.55 <= hypot(x - 8, y - 5.8) <= 3.25 and (y <= 5.8 or x >= 8)
    return curve or (7.1 <= x <= 8.9 and 7.5 <= y <= 9.7) or hypot(x - 8, y - 12) <= 1.05


def bitmap(name, color, size):
    pixels = bytearray()
    samples = 8
    for j in reversed(range(size)):
        for i in range(size):
            inside = white = 0
            for v in range(samples):
                y = (j + (v + 0.5) / samples) * 16 / size
                for u in range(samples):
                    x = (i + (u + 0.5) / samples) * 16 / size
                    if hypot(x - 8, y - 8) <= 7.95:
                        inside += 1
                        white += int(glyph(name, x, y))
            # ICO stores straight alpha, bottom-up BGRA.
            for ch in reversed(color):
                pixels.append(round(ch + (255 - ch) * white / inside) if inside else 0)
            pixels.append(round(255 * inside / samples ** 2))
    header = struct.pack("<IiiHHIIiiII", 40, size, 2 * size, 1, 32, 0, len(pixels), 0, 0, 0, 0)
    return header + pixels + bytes(4 * ((size + 31) // 32) * size)


def write(name, color):
    sizes = [16, 20, 24, 28, 32, 40, 48, 64] if name == "solo" else [16, 20, 24, 28, 32]
    images = [bitmap(name, color, size) for size in sizes]
    path = Path(__file__).resolve().parents[1] / "src" / (name + ".ico")
    with path.open("wb") as stream:
        stream.write(struct.pack("<HHH", 0, 1, len(images)))
        offset = 6 + 16 * len(images)
        for n, data in zip(sizes, images):
            stream.write(struct.pack("<BBBBHHII", n, n, 0, 0, 1, 32, len(data), offset))
            offset += len(data)
        for data in images:
            stream.write(data)


if __name__ == "__main__":
    write("solo", (0, 126, 116))
    write("recording", (225, 38, 62))
    write("transcribing", (56, 89, 221))
    write("unknown", (103, 111, 123))
