#!/usr/bin/env python3
"""Adds to the table what the store does not say about its apps.

Usage: facts.py TABLE APPS BEFORE ADDED

TABLE is rewritten, with the columns of FACTS before those of LAST. APPS holds the details files that TABLE names.
BEFORE is the folder of the table published last; what is known from it is not fetched again.
ADDED is written: the added.tsv of BEFORE with the apps that are new in TABLE.
A fetch that fails leaves its cell empty, or as BEFORE has it for the same release.
"""

import collections
import hashlib
import io
import json
import os
import re
import struct
import subprocess
import sys
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor

FACTS = ["added", "packed", "launcher", "called"]
# The store's own columns that came after those.
LAST = ["consoles", "ai"]
ADDED = ["name", "added", "ids", "repository"]
# All fetches together; what is not asked by then is asked by the next build.
SECONDS = 60
AT_ONCE = 8
# What the console starts as its homebrew launcher.
LAUNCHER = "/boot.3dsx"
# The largest download, and the largest file of an archive, that is read for it.
MAX_BYTES = 16 << 20
# The first bytes of a package, which hold its title data. A longer answer can stall over HTTP/2.
HEAD_BYTES = 16384
# How long a signature of each kind is, with its kind and the space after it.
SIGNATURES = {b"\0\1\0\3": 576, b"\0\1\0\4": 320, b"\0\1\0\5": 128}
# The upper half of a 3DS app's title ID; a DSi app has another.
APP_KIND = 0x00040000
# Where the part after a package's contents holds the app's names, and how long they are.
# Each language has a short title, a long one and a publisher.
NAMES_AT, LANGUAGES, NAME_BYTES, SHORT_BYTES = 0x400, 16, 0x200, 0x80
ENGLISH = 1


def read_table(path):
    """The lines of a table as dictionaries by column, in their order."""
    try:
        with open(path, encoding="utf-8", newline="\n") as file:
            lines = file.read().split("\n")
    except FileNotFoundError:
        return [], []
    columns = lines[0].split("\t")
    return columns, [dict(zip(columns, line.split("\t"))) for line in lines[1:] if line]


def write_table(path, columns, rows):
    with open(path, "w", encoding="utf-8", newline="\n") as file:
        for cells in [columns] + [[row[column] for column in columns] for row in rows]:
            file.write("\t".join(cells) + "\n")


def unescape(cell):
    return re.sub(r"\\([tnr\\])", lambda at: {"t": "\t", "n": "\n", "r": "\r", "\\": "\\"}[at[1]], cell)


def ids_of(cell):
    return cell.split("|") if cell else []


def scripts_of(folder, row):
    """The scripts of an app's details file: a list of steps for each, a step as a dictionary."""
    scripts = []
    try:
        with open(os.path.join(folder, row["app"] + ".tsv"), encoding="utf-8", newline="\n") as file:
            lines = file.read().split("\n")
    except (FileNotFoundError, KeyError):
        return scripts
    for line in lines:
        kind, *cells = [unescape(cell) for cell in line.split("\t")]
        if kind == "script":
            scripts.append([])
        elif kind == "step" and scripts and cells:
            scripts[-1].append({**dict(zip(cells[1::2], cells[2::2])), "type": cells[0]})
    return scripts


def address(step):
    """Where a download step's file is; none for a release whose file is given as a pattern."""
    if step["type"] == "downloadFile":
        return step.get("file")
    if step["type"] == "downloadRelease" and step.get("includePrereleases") != "true":
        repository, file = step.get("repo", ""), step.get("file", "")
        if re.fullmatch(r"[\w.-]+/[\w.-]+", repository) and re.fullmatch(r"[\w.-]+", file):
            return f"https://github.com/{repository}/releases/latest/download/{file}"
    return None


def packages(scripts):
    """The addresses of the packages that an app's scripts download, each once."""
    found = []
    for steps in scripts:
        installed = {step.get("file") for step in steps if step["type"] == "installCia"}
        for step in steps:
            at = address(step)
            if at and (step.get("output") in installed or at.lower().endswith(".cia")) and at not in found:
                found.append(at)
    return found


def read_part(at, first, length, until):
    """`length` bytes of the file at an address, from `first` on; fewer when they do not come in time."""
    left = until - time.monotonic()
    if left <= 0:
        return b""
    ask = ["curl", "-fsSL", "--globoff", "--retry", "2", "--retry-max-time", "9", "--max-time", f"{min(10, left):.3f}"]
    ask += ["--range", f"{first}-{first + length - 1}", "--url", at]
    with subprocess.Popen(ask, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as curl:
        # A host that ignores the range sends the whole file; the rest of it is not waited for.
        data = curl.stdout.read(length)
        curl.kill()
    return data


def aligned(size):
    return (size + 63) // 64 * 64


def short_title(names):
    """The English short title, or that of the first language that has one."""
    for language in [ENGLISH, *range(LANGUAGES)]:
        start = language * NAME_BYTES
        text = names[start:start + SHORT_BYTES].decode("utf-16-le", "replace").split("\0")[0]
        # What would end the cell or its item becomes a space.
        text = re.sub(r"[|\x00-\x1f\x7f-\x9f]+", " ", text).strip()
        if text:
            return text
    return ""


def read_package(at, until):
    """The title ID of a package, as the store writes IDs, its version number, and the name it shows on the console.

    None when it did not read, and no name when only that did not. The ID is empty when it is not a 3DS app's."""
    head = read_part(at, 0, HEAD_BYTES, until)
    try:
        header, certificates, ticket, titles, last, contents = struct.unpack_from("<I4xIIIIQ", head)
        if header != 0x2020:
            return None
        start = aligned(header) + aligned(certificates) + aligned(ticket)
        title = start + SIGNATURES[head[start:start + 4]]
        kind, app = struct.unpack_from(">II", head, title + 76)
        number, = struct.unpack_from(">H", head, title + 156)
    except (struct.error, KeyError):
        return None
    if kind != APP_KIND:
        return "", "", ""
    name, length = "", 8 + LANGUAGES * NAME_BYTES
    if last >= NAMES_AT + length:
        icon = read_part(at, start + aligned(titles) + aligned(contents) + NAMES_AT, length, until)
        # Some packages leave the mark out; anything else is not the part that was asked for.
        name = short_title(icon[8:]) if len(icon) == length and icon[:4] in (b"SMDH", bytes(4)) else None
    return f"{app >> 8 & 0xFFFFF:X}", str(number), name


def add_packages(rows, apps, before, old, until):
    """The IDs of the packages that the store does not list, and the version number and the names inside each app's.

    Names are told only when all packages of an app were read, so an app that has some is not asked again."""
    asked, more = {}, {}
    for row in rows:
        had = old.get(row["name"], {})
        listed, before_ids = ids_of(row["ids"]), ids_of(had.get("ids", ""))
        # An ID read before stays while the store lists the same, also when its package is gone.
        more[row["name"]] = before_ids[len(listed):] if before_ids[:len(listed)] == listed else []
        wanted = packages(scripts_of(apps, row))
        is_same = all(row[cell] == had.get(cell) for cell in ("version", "released")) and wanted == packages(scripts_of(before, had))
        for cell in ("packed", "called"):
            row[cell] = had.get(cell, "") if is_same else ""
        if wanted and not row["called"]:
            asked[row["name"]] = wanted

    with ThreadPoolExecutor(AT_ONCE) as pool:
        jobs = {name: [pool.submit(read_package, at, until) for at in wanted] for name, wanted in asked.items()}
    answers = {name: [job.result() for job in told] for name, told in jobs.items()}

    for row in rows:
        read_now = [told[0] for told in answers.get(row["name"], []) if told and told[0]]
        more[row["name"]] = [app for app in dict.fromkeys(more[row["name"]] + read_now) if app not in ids_of(row["ids"])]
    # An ID that two apps share is added to neither.
    apps_of = collections.Counter(app for row in rows for app in {*ids_of(row["ids"]), *more[row["name"]]})
    for row in rows:
        row["ids"] = "|".join(ids_of(row["ids"]) + [app for app in more[row["name"]] if apps_of[app] == 1])
        ids = ids_of(row["ids"])
        told = answers.get(row["name"], [])
        is_whole = bool(told) and all(answer and answer[2] is not None for answer in told)
        own = [answer for answer in told if answer and answer[0] and (not ids or answer[0] in ids)]
        # A number known for this release stands until all is read.
        if is_whole or not row["packed"]:
            numbers = {number for _, number, _ in own}
            row["packed"] = numbers.pop() if len(numbers) == 1 else ""
        if is_whole:
            row["called"] = "|".join(dict.fromkeys(name for _, _, name in own if name))


def repository(scripts):
    """The repository of an app's first download, as host/owner/name; empty when no address tells it."""
    for step in (step for steps in scripts for step in steps):
        if step["type"] == "downloadRelease" and step.get("repo"):
            return "github.com/" + step["repo"].lower()
        found = step["type"] == "downloadFile" and re.match(r"https://([^/]+/[^/]+/[^/]+)/(-/)?releases/", step.get("file", ""))
        if found:
            return found[1].lower()
    return ""


def fetch(at, until):
    """The bytes at an address; none when they do not come in time."""
    left = until - time.monotonic()
    if left <= 0:
        return None
    ask = ["curl", "-fsSL", "--globoff", "--retry", "2", "--retry-max-time", "15", "--max-time", "30", "--max-filesize", str(MAX_BYTES), "--url", at]
    try:
        done = subprocess.run(ask, capture_output=True, timeout=left)
    except subprocess.TimeoutExpired:
        return None
    return done.stdout if done.returncode == 0 else None


def download(step, until):
    """The bytes that a download step brings now."""
    at = address(step)
    if at is None:
        which = "releases?per_page=1" if step.get("includePrereleases") == "true" else "releases/latest"
        try:
            told = json.loads(fetch(f"https://api.github.com/repos/{step['repo']}/{which}", until) or "null")
            release = told[0] if isinstance(told, list) else told
            at = next(asset["browser_download_url"] for asset in release["assets"] if re.fullmatch(step["file"], asset["name"]))
        except (ValueError, LookupError, TypeError, StopIteration, re.error):
            return None
    return fetch(at, until)


def unpacked(archive, step, path):
    """The file of a ZIP that an extract step puts at `path`."""
    try:
        with zipfile.ZipFile(io.BytesIO(archive)) as files:
            for file in files.infolist():
                found = re.search(step.get("input", ""), file.filename)
                # The step's output takes the place of all that comes before the match's end.
                if found and step.get("output", "") + file.filename[found.end():] == path and file.file_size <= MAX_BYTES:
                    return files.read(file)
    except (zipfile.BadZipFile, NotImplementedError, RuntimeError, OSError, ValueError, re.error):
        pass
    return None


def left_at(path, steps, until):
    """What a script leaves at a path of the card."""
    card = {}
    for step in steps:
        if step["type"] in ("downloadFile", "downloadRelease"):
            card[step.get("output")] = download(step, until)
        elif step["type"] == "extractFile":
            card[path] = unpacked(card.get(step.get("file")) or b"", step, path) or card.get(path)
        elif step["type"] == "move":
            card[step.get("new")] = card.pop(step.get("old"), None)
        elif step["type"] == "deleteFile":
            card.pop(step.get("file"), None)
    return card.get(path)


def add_launchers(rows, apps, before, old, until):
    """The hash of the file that an app's script would make the homebrew launcher now."""
    for row in rows:
        row["launcher"] = ""
        if LAUNCHER not in row["files"].split("|"):
            continue
        scripts = scripts_of(apps, row)
        for steps in scripts:
            # An unpacked file's path starts with its step's output; other scripts do not reach the place.
            if any(LAUNCHER.startswith(step.get("output") or step.get("new") or "-") for step in steps):
                data = left_at(LAUNCHER, steps, until)
                if data:
                    row["launcher"] = hashlib.sha256(data).hexdigest()[:32]
                    break
        else:
            had = old.get(row["name"], {})
            # What was read for this release stands until a fetch says otherwise.
            if row["version"] == had.get("version") and scripts == scripts_of(before, had):
                row["launcher"] = had.get("launcher", "")


def add_days(rows, apps, known, today):
    """The day each app joined the store. An app that only changed its name keeps its day."""

    def marks(line):
        return set(filter(None, ids_of(line["ids"]) + [line["repository"]]))

    days_of = {}
    for line in known.values():
        for mark in marks(line):
            days_of.setdefault(mark, set()).add(line["added"])
    listed = {row["name"] for row in rows}
    gone = [line for name, line in known.items() if name not in listed]
    for row in rows:
        now = {"name": row["name"], "added": today, "ids": row["ids"], "repository": repository(scripts_of(apps, row))}
        line = known.get(row["name"])
        if line:
            now = {cell: line[cell] if cell == "added" else now[cell] or line[cell] for cell in ADDED}
        else:
            # A mark that came with two apps, such as a template's ID, tells nothing.
            own = {mark for mark in marks(now) if len(days_of.get(mark, ())) == 1}
            now["added"] = min((old["added"] for old in gone if own & marks(old)), default=today)
        row["added"] = now["added"]
        known[row["name"]] = now


def main():
    table, apps, before, added = sys.argv[1:]
    columns, rows = read_table(table)
    old = {row["name"]: row for row in read_table(os.path.join(before, "homebrew.tsv"))[1]}
    until = time.monotonic() + SECONDS
    add_launchers(rows, apps, os.path.join(before, "apps"), old, until)
    add_packages(rows, apps, os.path.join(before, "apps"), old, until)
    known = {line["name"]: line for line in read_table(os.path.join(before, "added.tsv"))[1]}
    today = time.strftime("%Y-%m-%d", time.gmtime(int(os.environ.get("SOURCE_DATE_EPOCH") or time.time())))
    add_days(rows, apps, known, today)
    write_table(added, ADDED, [known[name] for name in sorted(known, key=str.encode)])
    write_table(table, [column for column in columns if column not in LAST] + FACTS + LAST, rows)


main()
