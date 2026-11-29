#!/usr/bin/env python3
"""Render Drift's original vector-style icon using only the Python standard library."""
import math
import struct
import zlib
from pathlib import Path

SIZE = 1024
ROOT = Path(__file__).resolve().parents[1]


def blend(base, top, amount):
    amount = max(0.0, min(1.0, amount))
    return [base[i] * (1 - amount) + top[i] * amount for i in range(3)]


def roundbox(x, y, width, height, radius):
    qx, qy = abs(x) - width + radius, abs(y) - height + radius
    return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - radius


def local(x, y, cx, cy, angle):
    c, s = math.cos(angle), math.sin(angle)
    return (x - cx) * c + (y - cy) * s, -(x - cx) * s + (y - cy) * c


def pixel(x, y):
    aura = math.exp(-(((x - 610) / 355) ** 2 + ((y - 380) / 400) ** 2))
    blue = math.exp(-(((x - 300) / 360) ** 2 + ((y - 760) / 285) ** 2))
    color = [5 + 4 * aura + 10 * blue, 12 + 29 * aura + 7 * blue, 23 + 27 * aura + 21 * blue]
    bx, by = local(x, y, 445, 514, -0.19)
    back = roundbox(bx, by, 217, 267, 64)
    glow = math.exp(-max(0.0, abs(back)) / 16.0) * 0.18
    color = blend(color, [60, 192, 195], glow)
    if back < 0:
        color = blend(color, [18, 56, 78], 0.58)
    color = blend(color, [82, 164, 194], max(0.0, 1.0 - abs(back) / 3.0) * 0.8)
    fx, fy = local(x, y, 565, 516, 0.16)
    front = roundbox(fx, fy, 221, 271, 62)
    color = blend(color, [61, 205, 181], math.exp(-max(0.0, abs(front)) / 31.0) * 0.1)
    if front < 0:
        t = max(0.0, min(1.0, (fy + 271) / 542))
        color = blend(color, [14 + 16 * t, 53 + 25 * t, 67 + 13 * t], 0.92)
        # A flowing horizon, with a second quieter ridge reflected beneath it.
        horizon = 56 + 74 * math.sin((fx + 40) / 120.0)
        ridge = 120 + 50 * math.sin((fx - 90) / 115.0)
        distance = fy - horizon
        if distance > 0:
            fade = min(0.66, 0.38 + distance / 620)
            color = blend(color, [70, 188, 166], fade)
        if fy > ridge:
            color = blend(color, [41, 99, 132], 0.62)
        color = blend(color, [154, 245, 210], math.exp(-(distance / 2.6) ** 2) * 0.78)
        color = blend(color, [109, 202, 212], math.exp(-((fy - ridge) / 2.2) ** 2) * 0.45)
        sun = math.hypot(fx - 87, fy + 113)
        color = blend(color, [129, 235, 213], math.exp(-max(0, sun - 34) / 24) * 0.17)
        color = blend(color, [190, 255, 229], max(0, min(1, (35 - sun))) * 0.96)
        sheen = max(0.0, 1.0 - abs(fx + 90 + fy * 0.42) / 94) * 0.07
        color = blend(color, [180, 255, 236], sheen)
    edge = max(0.0, 1.0 - abs(front) / 3.1)
    bright = 0.75 + 0.22 * max(0.0, -fy / 271)
    color = blend(color, [159, 237, 217], edge * bright)
    # A tiny light glint along the upper rim, still readable at home-screen size.
    sparkle = math.exp(-(((fx + 114) / 40) ** 2 + ((fy + 270) / 4) ** 2)) * 0.55
    color = blend(color, [232, 255, 244], sparkle)
    return bytes(max(0, min(255, round(value))) for value in color)


def chunk(kind, content):
    return struct.pack(">I", len(content)) + kind + content + struct.pack(">I", zlib.crc32(kind + content) & 0xFFFFFFFF)


def main():
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        for x in range(SIZE):
            rows.extend(pixel(x + 0.5, y + 0.5))
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(rows), 9))
    png += chunk(b"IEND", b"")
    path = ROOT / "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)
    print(f"Generated {path.name}: {len(png)} bytes")


if __name__ == "__main__":
    main()
