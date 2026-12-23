#!/usr/bin/env bash
# Prints the title ID of the 3DS package at URL, as the store writes IDs, a tab and the package's version number.
# Reads the package's first bytes only. Prints nothing when they hold no ID of a 3DS app.
# Usage: title-id.sh URL
set -uo pipefail

curl -fsSL --globoff --retry 2 --retry-max-time 9 --max-time 10 --range 0-20479 --url "$1" 2> /dev/null | head -c 20480 | od -An -v -tu1 | awk '
  function number(at) { return b[at] + 256 * (b[at + 1] + 256 * (b[at + 2] + 256 * b[at + 3])) }
  function aligned(size) { return int((size + 63) / 64) * 64 }
  { for (i = 1; i <= NF; i++) b[n++] = $i }
  END {
    header = 8224
    if (n < 32 || number(0) != header) exit
    # The certificates and the ticket come before the title data.
    at = aligned(header) + aligned(number(8)) + aligned(number(12))
    if (b[at] != 0 || b[at + 1] != 1 || b[at + 2] != 0) exit
    # The signature is as long as its kind says.
    if (b[at + 3] == 3) at += 576; else if (b[at + 3] == 4) at += 320; else if (b[at + 3] == 5) at += 128; else exit
    version = at + 156
    at += 76
    if (version + 2 > n || b[at] != 0 || b[at + 1] != 4 || b[at + 2] != 0 || b[at + 3] != 0) exit
    printf "%X\t%d\n", (b[at + 4] % 16) * 65536 + b[at + 5] * 256 + b[at + 6], b[version] * 256 + b[version + 1]
  }'
exit 0
