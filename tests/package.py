#!/usr/bin/env python3
"""Makes the tests' packages.

Usage: package.py OUT ID [NUMBER [LANGUAGE=NAME...] [mark=MARK]]

ID is the package's title ID, 16 hex digits, and NUMBER its version number. LANGUAGE is 0 to 15, 1 for English, and
NAME the short title in it; without any, the package has no names. MARK is what its names start with, in place of SMDH.
"""

import struct
import sys

# The lengths of a real package's parts, which each start at a multiple of 64 bytes; the contents are made up.
CERTIFICATES, TICKET, TITLE, CONTENTS = 0xA00, 0x350, 0xB34, 5000
ICON = 0x36C0


def padded(data):
    return data + bytes(-len(data) % 64)


def text(name, length):
    return name.encode("utf-16-le")[:length].ljust(length, b"\0")


def last_part(names, mark):
    """What follows the contents: the names are 0x400 bytes in."""
    icon = mark.encode().ljust(8, b"\0")
    for language in range(16):
        name = names.get(language)
        icon += bytes(0x200) if name is None else text(name, 0x80) + text("A long title", 0x100) + text("A publisher", 0x80)
    return b"\xff" * 0x400 + icon.ljust(ICON, b"\xff")


def package(app, number, last):
    title = bytearray(TITLE)
    title[:4] = b"\0\1\0\4"
    # After the kind of the signature and its 320 bytes.
    title[320 + 76:320 + 84] = bytes.fromhex(app)
    title[320 + 156:320 + 158] = struct.pack(">H", number)
    head = struct.pack("<IHHIIIIQ", 0x2020, 0, 0, CERTIFICATES, TICKET, TITLE, len(last), CONTENTS)
    parts = [head + bytes(0x2020 - len(head)), bytes(CERTIFICATES), bytes(TICKET), bytes(title), bytes(CONTENTS), last]
    return b"".join(padded(part) for part in parts)


out, app, number, *more = [*sys.argv[1:], "0"] if len(sys.argv) == 3 else sys.argv[1:]
given = dict(pair.split("=", 1) for pair in more)
mark = given.pop("mark", "SMDH")
last = last_part({int(language): name for language, name in given.items()}, mark) if given else b""
with open(out, "wb") as file:
    file.write(package(app, int(number), last))
