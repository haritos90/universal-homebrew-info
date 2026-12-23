#!/usr/bin/env python3
"""Writes homebrew.icons: the apps' icons, cut out of the store's Tex3DS sheets, each a PNG of 48x48.

Usage: icons.py LIST SHEETS OUT
LIST has a line per app: its name, the number of its sheet and its number there, parted by tabs.
SHEETS is a folder that holds each sheet in a file named by its number.
"""

import hashlib
import struct
import sys
import zlib
from pathlib import Path

MAGIC = b"UHI1"
KEY_BYTES = 8
SIDE = 48
CLEAR = (0, 0, 0, 0)
RGBA8 = 0
STORED, LZ10, LZ11 = 0x00, 0x10, 0x11
# A sub-image's edges are counted in 1024ths of the sheet.
WHOLE = 1024
# The place of each pixel of an 8x8 tile, row by row.
TILE = [sum((x >> k & 1) << 2 * k | (y >> k & 1) << 2 * k + 1 for k in range(3)) for y in range(8) for x in range(8)]


class Damaged(Exception):
    """A sheet or an icon that does not read."""


def unpacked(data, at, size):
    """The first `size` bytes of what is packed at `at`."""
    kind, declared = data[at], int.from_bytes(data[at + 1 : at + 4], "little")
    at += 4
    if kind & 0x80:
        kind, declared = kind & 0x7F, declared | data[at] << 24
        at += 4
    if declared < size:
        raise Damaged(f"it holds {declared} bytes of {size}")
    if kind == STORED:
        return data[at : at + size]
    if kind not in (LZ10, LZ11):
        raise Damaged(f"packed as {kind:#x}")
    out = bytearray()
    while len(out) < size:
        flags = data[at]
        at += 1
        for bit in range(7, -1, -1):
            if not flags >> bit & 1:
                out.append(data[at])
                at += 1
            else:
                form = data[at] >> 4
                if kind == LZ10:
                    count = form + 3
                elif form == 0:
                    count = (data[at] << 4 | data[at + 1] >> 4) + 0x11
                    at += 1
                elif form == 1:
                    count = ((data[at] & 15) << 12 | data[at + 1] << 4 | data[at + 2] >> 4) + 0x111
                    at += 2
                else:
                    count = form + 1
                back = ((data[at] & 15) << 8 | data[at + 1]) + 1
                at += 2
                if back > len(out):
                    raise Damaged("it copies from before its start")
                # A copy may reach into itself.
                while count > 0:
                    piece = out[len(out) - back :][:count]
                    out += piece
                    count -= len(piece)
            if len(out) >= size:
                break
    return bytes(out[:size])


class Sheet:
    def __init__(self, data):
        try:
            count, shape, kind = struct.unpack_from("<HBB", data)
            self.width, self.height = 8 << (shape & 7), 8 << (shape >> 3 & 7)
            self.parts = [struct.unpack_from("<6H", data, 5 + 12 * n) for n in range(count)]
            if kind != RGBA8:
                raise Damaged(f"its colour format is {kind}")
            self.pixels = unpacked(data, 5 + 12 * count, self.width * self.height * 4)
        except (IndexError, struct.error):
            raise Damaged("it is cut off") from None
        if len(self.pixels) < self.width * self.height * 4:
            raise Damaged("it is cut off")

    def pixel(self, x, y):
        tile = y // 8 * (self.width // 8) + x // 8
        at = (tile * 64 + TILE[y % 8 * 8 + x % 8]) * 4
        alpha, blue, green, red = self.pixels[at : at + 4]
        return red, green, blue, alpha

    def icon(self, number):
        """Icon `number` as rows of SIDE pixels, centred, its colours cut to 5-6-5 bits."""
        if number >= len(self.parts):
            raise Damaged(f"the sheet has {len(self.parts)} icons")
        width, height, *edges = self.parts[number]
        # Upright edges count from the bottom.
        left, right = (edge * self.width // WHOLE for edge in edges[0::2])
        top, bottom = (self.height - edge * self.height // WHOLE for edge in edges[1::2])
        is_whole = (right - left, bottom - top) == (width, height) and right <= self.width and top >= 0
        if not (is_whole and 0 < width <= SIDE and 0 < height <= SIDE):
            raise Damaged(f"it is {width}x{height} at {left}, {top}")
        rows = [[CLEAR] * SIDE for _ in range(SIDE)]
        over, beside = (SIDE - height) // 2, (SIDE - width) // 2
        for y in range(height):
            rows[over + y][beside : beside + width] = [cut(self.pixel(left + x, top + y)) for x in range(width)]
        return rows


def cut(pixel):
    """A colour as 5-6-5 bits widen to it; one that cannot be seen is CLEAR."""
    red, green, blue, alpha = pixel
    return (red & 0xF8 | red >> 5, green & 0xFC | green >> 6, blue & 0xF8 | blue >> 5, alpha) if alpha else CLEAR


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def png(rows):
    """`rows` as a PNG file, with a palette when 256 colours do."""
    # See-through colours come first: only they need their alpha listed.
    colours = sorted({pixel for row in rows for pixel in row}, key=lambda pixel: (pixel[3], pixel))
    alphas = bytes(alpha for *_, alpha in colours if alpha < 255)
    lists = []
    if len(colours) <= 256:
        depth = next(bits for bits in (1, 2, 4, 8) if len(colours) <= 1 << bits)
        form = 3
        lists.append(chunk(b"PLTE", b"".join(bytes(colour[:3]) for colour in colours)))
        if alphas:
            lists.append(chunk(b"tRNS", alphas))
        place = {colour: n for n, colour in enumerate(colours)}
        lines = []
        for row in rows:
            line = 0
            for pixel in row:
                line = line << depth | place[pixel]
            lines.append(line.to_bytes(len(row) * depth // 8, "big"))
    else:
        depth, form, channels = (8, 6, 4) if alphas else (8, 2, 3)
        lines = [b"".join(bytes(pixel[:channels]) for pixel in row) for row in rows]
    head = struct.pack(">IIBBBBB", len(rows[0]), len(rows), depth, form, 0, 0, 0)
    # The PNG filters make icons of so few colours larger.
    packed = zlib.compress(b"".join(b"\0" + line for line in lines), 9)
    return b"".join([b"\x89PNG\r\n\x1a\n", chunk(b"IHDR", head), *lists, chunk(b"IDAT", packed), chunk(b"IEND", b"")])


def key(name):
    return hashlib.sha256(name.encode()).digest()[:KEY_BYTES]


def main(list_path, sheets_path, out_path):
    sheets, icons = {}, {}
    for line in Path(list_path).read_text(encoding="utf-8").split("\n")[:-1]:
        name, sheet, number = line.split("\t")
        if sheet not in sheets:
            try:
                sheets[sheet] = Sheet((Path(sheets_path) / sheet).read_bytes())
            except (Damaged, OSError) as error:
                sys.exit(f"warning: icon sheet {sheet} did not read: {error}")
        try:
            icons.setdefault(key(name), png(sheets[sheet].icon(int(number))))
        except Damaged as error:
            print(f"warning: {name} has no icon: number {number} of sheet {sheet}: {error}", file=sys.stderr)
    if not icons:
        sys.exit("warning: the store has no icons")
    at = len(MAGIC) + 4 + len(icons) * (KEY_BYTES + 8)
    index = []
    for app, icon in sorted(icons.items()):
        index.append(app + struct.pack("<II", at, len(icon)))
        at += len(icon)
    pieces = [MAGIC, struct.pack("<I", len(icons)), *index, *(icon for _, icon in sorted(icons.items()))]
    Path(out_path).write_bytes(b"".join(pieces))
    print(f"{len(icons)} icons")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
