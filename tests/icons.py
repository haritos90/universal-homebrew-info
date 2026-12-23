#!/usr/bin/env python3
"""Makes the tests' sheet of icons, and reads what the build made of it.

Usage: icons.py sheet stored|lz10|lz11 OUT
       icons.py count FILE
       icons.py show FILE APP X,Y...
"""

import hashlib
import struct
import sys
import zlib

WIDTH, HEIGHT = 128, 64
# Each icon's width, height, left and top.
PARTS = [(48, 48, 0, 0), (32, 32, 48, 0), (48, 48, 80, 0), (128, 64, 0, 0)]
RED, GREEN, BLUE, WHITE = (255, 0, 0, 255), (0, 255, 0, 255), (0, 0, 255, 255), (255, 255, 255, 255)


def colour(x, y):
    """Four squares; a half see-through icon of 32x32; one of many colours."""
    if x < 48 and y < 48:
        return [[RED, GREEN], [BLUE, WHITE]][y // 24][x // 24]
    if 48 <= x < 80 and y < 32:
        return (255, 0, 0, 128) if x < 64 else GREEN
    if 80 <= x and y < 48:
        return ((x - 80) * 5, y * 5, 131, 255)
    return (9, 9, 9, 0)


def place(x, y):
    """Which pixel of the sheet is at x, y: tiles of 8x8, each in Z order."""
    inside = sum((x >> k & 1) << 2 * k | (y >> k & 1) << 2 * k + 1 for k in range(3))
    return (y // 8 * (WIDTH // 8) + x // 8) * 64 + inside


def token(kind, count, back):
    back -= 1
    if kind == "lz10":
        return bytes([count - 3 << 4 | back >> 8, back & 255])
    if count <= 0x10:
        return bytes([count - 1 << 4 | back >> 8, back & 255])
    if count <= 0x110:
        count -= 0x11
        return bytes([count >> 4, (count & 15) << 4 | back >> 8, back & 255])
    count -= 0x111
    return bytes([1 << 4 | count >> 12, count >> 4 & 255, (count & 15) << 4 | back >> 8, back & 255])


def packed(kind, data):
    if kind == "stored":
        return b"\0" + len(data).to_bytes(3, "little") + data
    out, most, at = bytearray(), 18 if kind == "lz10" else 0x10110, 0
    while at < len(data):
        flags, group = 0, b""
        for bit in range(8):
            best = (0, 0)
            for back in (4, 8, 16, 32, 64, 256, 1024, 4096):
                count = 0
                while back <= at and count < most and at + count < len(data) and data[at + count] == data[at + count - back]:
                    count += 1
                best = max(best, (count, back))
            if best[0] >= 3:
                flags |= 0x80 >> bit
                group += token(kind, *best)
                at += best[0]
            else:
                group += data[at : at + 1]
                at += 1
        out += bytes([flags]) + group
    return bytes([0x10 if kind == "lz10" else 0x11]) + len(data).to_bytes(3, "little") + bytes(out)


def sheet(kind, out):
    pixels = bytearray(WIDTH * HEIGHT * 4)
    for y in range(HEIGHT):
        for x in range(WIDTH):
            red, green, blue, alpha = colour(x, y)
            at = place(x, y) * 4
            pixels[at : at + 4] = bytes([alpha, blue, green, red])
    parts = b""
    for width, height, left, top in PARTS:
        right, bottom = left + width, top + height
        edges = (left * 1024 // WIDTH, 1024 - top * 1024 // HEIGHT, right * 1024 // WIDTH, 1024 - bottom * 1024 // HEIGHT)
        parts += struct.pack("<6H", width, height, *edges)
    with open(out, "wb") as file:
        file.write(struct.pack("<HBBB", len(PARTS), 4 | 3 << 3, 0, 0) + parts + packed(kind, bytes(pixels)))


def chunks(png):
    if png[:8] != b"\x89PNG\r\n\x1a\n":
        sys.exit("not a PNG file")
    found, at = {}, 8
    while at < len(png):
        size = struct.unpack_from(">I", png, at)[0]
        kind, data = png[at + 4 : at + 8], png[at + 8 : at + 8 + size]
        if zlib.crc32(kind + data) != struct.unpack_from(">I", png, at + 8 + size)[0]:
            sys.exit(f"the {kind} chunk is damaged")
        found[kind] = data
        at += 12 + size
    return found


def pixel(found, x, y):
    width, _, depth, form = struct.unpack_from(">IIBB", found[b"IHDR"])
    channels = {2: 3, 3: 1, 6: 4}[form]
    line = width * depth * channels // 8
    row = zlib.decompress(found[b"IDAT"])[y * (line + 1) :][1 : line + 1]
    if form != 3:
        return tuple(row[x * channels :][:channels])
    number = int.from_bytes(row, "big") >> (width - 1 - x) * depth & (1 << depth) - 1
    alphas = found.get(b"tRNS", b"")
    return tuple(found[b"PLTE"][number * 3 :][:3]) + ((alphas[number],) if number < len(alphas) else ())


def entries(path):
    with open(path, "rb") as file:
        data = file.read()
    magic, count = struct.unpack_from("<4sI", data)
    if magic != b"UHI1":
        sys.exit(f"it starts with {magic}")
    index = [struct.unpack_from("<8sII", data, 8 + 16 * n) for n in range(count)]
    if [key for key, _, _ in index] != sorted({key for key, _, _ in index}):
        sys.exit("the keys are not in order")
    if index and max(at + size for _, at, size in index) != len(data):
        sys.exit("the icons do not end with the file")
    return {key: data[at : at + size] for key, at, size in index}


def show(path, app, places):
    icon = entries(path).get(hashlib.sha256(app.encode()).digest()[:8])
    if icon is None:
        return print("none")
    found = chunks(icon)
    width, height, _, form = struct.unpack_from(">IIBB", found[b"IHDR"])
    kind = {2: "colours", 3: "palette", 6: "see-through colours"}[form]
    print(f"{width}x{height}", kind, *(",".join(map(str, pixel(found, *map(int, at.split(","))))) for at in places))


if __name__ == "__main__":
    if sys.argv[1] == "sheet":
        sheet(*sys.argv[2:])
    elif sys.argv[1] == "count":
        print(len(entries(sys.argv[2])))
    else:
        show(sys.argv[2], sys.argv[3], sys.argv[4:])
