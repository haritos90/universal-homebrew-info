#!/usr/bin/env python3
"""Adds to the table what the store does not say about its apps.

Usage: facts.py TABLE APPS BEFORE ADDED

TABLE is rewritten, with the columns of FACTS at its end. APPS holds the details files that TABLE names.
BEFORE is the folder of the table published last; what is known from it is not fetched again.
ADDED is written: the added.tsv of BEFORE with the apps that are new in TABLE.
A fetch that fails leaves its cell empty.
"""

import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
FACTS = ["added", "packed"]
ADDED = ["name", "added", "ids", "repository"]
# All fetches together; what is not asked by then is asked by the next build.
SECONDS = 60
AT_ONCE = 8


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


def add_numbers(rows, apps, before, old, until):
    """The IDs that the store does not give, and the version number inside each app's package."""

    def read(at):
        left = until - time.monotonic()
        if left <= 0:
            return None
        try:
            done = subprocess.run([os.path.join(HERE, "title-id.sh"), at], capture_output=True, text=True, timeout=left)
        except subprocess.TimeoutExpired:
            return None
        found = re.fullmatch(r"([0-9A-F]+)\t([0-9]+)\n", done.stdout)
        return found and found.groups()

    asked = {}
    for row in rows:
        had = old.get(row["name"], {})
        # An ID read before stays, also when its package is gone.
        row["ids"] = row["ids"] or had.get("ids", "")
        row["packed"] = ""
        wanted = packages(scripts_of(apps, row))
        is_same = all(row[cell] == had.get(cell) for cell in ("version", "released"))
        if row["ids"] and had.get("packed") and is_same and wanted == packages(scripts_of(before, had)):
            row["packed"] = had["packed"]
        elif wanted:
            asked[row["name"]] = wanted

    with ThreadPoolExecutor(AT_ONCE) as pool:
        jobs = {name: [pool.submit(read, at) for at in wanted] for name, wanted in asked.items()}
    answers = {name: [job.result() for job in told if job.result()] for name, told in jobs.items()}

    listed = [own for row in rows for own in row["ids"].split("|")]
    first = {row["name"]: answers[row["name"]][0][0] for row in rows if not row["ids"] and answers.get(row["name"])}
    for row in rows:
        own = first.get(row["name"])
        # An ID that two apps share names neither.
        if own and own not in listed and list(first.values()).count(own) == 1:
            row["ids"] = own
        ids = row["ids"].split("|") if row["ids"] else None
        numbers = {number for app, number in answers.get(row["name"], []) if ids is None or app in ids}
        if len(numbers) == 1:
            row["packed"] = numbers.pop().lstrip("0")


def repository(scripts):
    """The repository of an app's first download, as host/owner/name; empty when no address tells it."""
    for step in (step for steps in scripts for step in steps):
        if step["type"] == "downloadRelease" and step.get("repo"):
            return "github.com/" + step["repo"].lower()
        found = step["type"] == "downloadFile" and re.match(r"https://([^/]+/[^/]+/[^/]+)/(-/)?releases/", step.get("file", ""))
        if found:
            return found[1].lower()
    return ""


def add_days(rows, apps, known, today):
    """The day each app joined the store. An app that only changed its name keeps its day."""

    def marks(line):
        return set(filter(None, line["ids"].split("|") + [line["repository"]]))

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
    add_numbers(rows, apps, os.path.join(before, "apps"), old, until)
    known = {line["name"]: line for line in read_table(os.path.join(before, "added.tsv"))[1]}
    today = time.strftime("%Y-%m-%d", time.gmtime(int(os.environ.get("SOURCE_DATE_EPOCH") or time.time())))
    add_days(rows, apps, known, today)
    write_table(added, ADDED, [known[name] for name in sorted(known, key=str.encode)])
    write_table(table, columns + FACTS, rows)


main()
