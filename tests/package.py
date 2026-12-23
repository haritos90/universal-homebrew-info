#!/usr/bin/env python3
"""Makes the tests' packages.

Usage: package.py OUT ID [NUMBER]

ID is the package's title ID, 16 hex digits, and NUMBER its version number.
"""

import struct
import sys

# The lengths of a real package's parts, which each start at a multiple of 64 bytes; the contents are made up.
CERTIFICATES, TICKET, TITLE, CONTENTS = 0xA00, 0x350, 0xB34, 5000


def padded(data):
    return data + bytes(-len(data) % 64)


def package(app, number):
    title = bytearray(TITLE)
    title[:4] = b"\0\1\0\4"
    # After the kind of the signature and its 320 bytes.
    title[320 + 76:320 + 84] = bytes.fromhex(app)
    title[320 + 156:320 + 158] = struct.pack(">H", number)
    head = struct.pack("<IHHIIIIQ", 0x2020, 0, 0, CERTIFICATES, TICKET, TITLE, 0, CONTENTS)
    parts = [head + bytes(0x2020 - len(head)), bytes(CERTIFICATES), bytes(TICKET), bytes(title), bytes(CONTENTS)]
    return b"".join(padded(part) for part in parts)


out, app, *more = sys.argv[1:]
with open(out, "wb") as file:
    file.write(package(app, int(more[0]) if more else 0))
