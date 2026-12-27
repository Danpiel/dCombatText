#!/usr/bin/env python3
"""Tells what Debug.lua kept: what was cast, and what became of each spell's hits on the screen.

    py tools/read_log.py [file] [--spell 1238215] [--last 3] [--raw] [--order]

Without a file it takes the newest record of the installed game. --spell: the seconds after each cast of that
spell, event by event. --last: only the last so many casts of it. --order: for each kind of line, how often its hit
stood right before or right after it.
"""
import argparse
import csv
import glob
import os
import re
import sys
from collections import Counter, defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GAME = "E:/World of Warcraft/_forever_/WTF/Account"
UNESCAPE = {"n": "\n", "t": "\t", '"': '"', "\\": "\\"}


def newest():
    found = [p for p in glob.glob(GAME + "/**/SavedVariables/dCombatText.lua", recursive=True)
             if "dCombatTextLog = {" in open(p, encoding="utf-8", errors="replace").read()]
    if not found:
        sys.exit("no record yet: play with this copy of the addon, then /reload")
    return max(found, key=os.path.getmtime)


def load(path):
    """the entries, the oldest first (they are kept round and round)"""
    text = open(path, encoding="utf-8", errors="replace").read()
    body = text[text.index("dCombatTextLog = {"):]
    after = int(re.search(r'\["next"\] = (\d+)', body)[1])
    rows = [re.sub(r"\\(.)", lambda m: UNESCAPE.get(m[1], m[1]), m[1]).split("\t")
            for m in re.finditer(r'^"((?:[^"\\]|\\.)*)",?(?: -- \[\d+\])?$', body, re.M)]
    return rows[after - 1:] + rows[:after - 1]


def spell_names():
    files = sorted(glob.glob(os.path.join(os.path.dirname(ROOT), "dLootTable/cache/db2/SpellName-*ruRU.csv")))
    if not files:
        return {}
    with open(files[-1], encoding="utf-8") as f:
        return {r["ID"]: r["Name_lang"] for r in csv.DictReader(f)}


def order(rows):
    """where hits stand to their lines (Engine.lua goes by it)"""
    rows = [r for r in rows if r[0] in "LHI" and r[1] != "?"]
    table = defaultdict(Counter)
    for i, r in enumerate(rows):
        if r[0] != "L":
            continue
        want = "HEAL" if r[2] in ("heal", "hot") else "WOUND"

        def beside(j):
            return 0 <= j < len(rows) and rows[j][0] == "H" and rows[j][1] == r[1] and rows[j][3] == want
        before, after = beside(i - 1), beside(i + 1)
        table[r[2]]["both" if before and after else "before" if before else "after" if after else "neither"] += 1
    print("%-12s" % "line" + "".join("%9s" % w for w in ("before", "after", "both", "neither")))
    for kind, c in sorted(table.items()):
        print("%-12s" % kind + "".join("%9d" % c[w] for w in ("before", "after", "both", "neither")))


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("file", nargs="?")
    ap.add_argument("--spell")
    ap.add_argument("--last", type=int, default=3)
    ap.add_argument("--raw", action="store_true")
    ap.add_argument("--order", action="store_true")
    args = ap.parse_args()
    path = args.file or newest()
    rows, names = load(path), spell_names()

    def name(spell):
        return "%s (%s)" % (names[spell], spell) if spell in names else spell

    print(path, len(rows), "entries")
    if args.order:
        return order(rows)
    if args.raw:
        for r in rows:
            print("\t".join(r))
        return
    for r in rows:
        if r[0] in "VNG":
            print("  %9s  %s" % (r[1], "  ".join(r[2:])))
    count = Counter(r[0] for r in rows)
    print("\nheals told: %d, yours: %d, others': %d; lines of yours: %s" % (
        sum(r[0] == "H" and r[3] == "HEAL" for r in rows), sum(r[0] == "S" and r[2] in ("heal", "hot") for r in rows),
        sum(r[0] == "X" and r[2] == "heal" for r in rows), dict(Counter(r[2] for r in rows if r[0] == "L"))))
    print("all entries:", dict(count))
    spells = defaultdict(Counter)
    for r in rows:
        if r[0] == "P":
            spells[r[2]]["pressed"] += 1
        elif r[0] == "C":
            spells[r[2]]["cast"] += 1
        elif r[0] == "F" and r[2] in ("failed", "interrupted"):
            spells[r[3]][r[2]] += 1
        elif r[0] == "S":
            spells[r[3]]["hits"] += 1
        elif r[0] == "T" and r[3] == "new":
            spells[r[4]]["texts"] += 1
    columns = ("pressed", "cast", "failed", "interrupted", "hits", "texts")
    print("\n%-44s" % "spell" + "".join("%12s" % c for c in columns))
    for spell, c in sorted(spells.items(), key=lambda x: -sum(x[1].values())):
        print("%-44s" % name(spell)[:43] + "".join("%12s" % (c[k] or "") for k in columns))
    if args.spell:
        casts = [i for i, r in enumerate(rows) if r[0] == "C" and r[2] == args.spell]
        for i in casts[-args.last:]:
            t0 = float(rows[i][1])
            print("\n== %s at %.3f" % (name(args.spell), t0))
            for r in rows[max(0, i - 60):i + 3000]:
                if r[1] == "?" or not -3 <= float(r[1]) - t0 <= 9 or r[0] in "AVW":
                    continue
                if r[0] == "H" and r[3] != "HEAL" or r[0] == "X" and r[2] != "heal":
                    continue
                print("  %7.3f  %s  %s" % (float(r[1]) - t0, r[0], "  ".join(name(x) if x == args.spell else x for x in r[2:])))


if __name__ == "__main__":
    main()
