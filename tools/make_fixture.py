#!/usr/bin/env python3
"""Turns a combat log file into what an addon would have seen of it, to measure the engine against.

The log file (Logs/WoWCombatLog*.txt) has everything: who hit whom, with what. An addon gets only
UNIT_COMBAT (a unit was hit, for a hidden amount), the colour of the combat log lines of its own
player, and its own casts. For one player and a stretch of time this writes those events, one a line,
with the truth beside each hit (mine or not, the spell), which only the test reads.

    py tools/make_fixture.py <log> <out folder> [--fight N] [--player N] [--until SECONDS]

One file per player and fight. Players' and creatures' names are left out; units are numbers.

Lines (tab separated):
    C time spell unit        a cast of the player's (unit: whom it hit, "-" unknown)
    W time hand              a swing of the player's (PLAYER_SWING)
    T time unit              the player's target from here on
    L time kind hit          a line of the player's or their pet's
    H time unit action flag school hostile mine spell name amount hit     UNIT_COMBAT; the last five are the truth
                             (hit: a number a line and its hit have in common)
    I item enchant           what they wear, and
    B spell                  the buffs on them as the fight starts (both readable outside a fight)
"""
import argparse
import csv
import os
import random
import re
from collections import Counter, defaultdict

FRAME = 1 / 60
KIND = {"SPELL_DAMAGE": "direct", "SPELL_PERIODIC_DAMAGE": "tick", "SWING_DAMAGE": "swing", "RANGE_DAMAGE": "shot",
        "DAMAGE_SHIELD": "shield", "SPELL_HEAL": "heal", "SPELL_PERIODIC_HEAL": "hot",
        "SPELL_MISSED": "directMiss", "SPELL_PERIODIC_MISSED": "tickMiss", "SWING_MISSED": "swingMiss",
        "RANGE_MISSED": "shotMiss", "DAMAGE_SHIELD_MISSED": "shieldMiss"}


MISSILES = set()


def missiles():
    """the spells that fly, from Spells.lua"""
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Spells.lua")
    with open(path, encoding="utf-8") as f:
        for speed, ids in re.findall(r'\["([\d.]+);[^"]*"\]="([\d ]+)"', f.read()):
            if float(speed) > 0:
                MISSILES.update(ids.split())


def seconds(stamp):
    h, m, s = stamp.split(" ")[1].split(":")
    return int(h) * 3600 + int(m) * 60 + float(s)


def rows(path):
    with open(path, encoding="utf-8") as f:
        for line in f:
            stamp, _, rest = line.partition("  ")
            if rest.startswith("COMBATANT_INFO"):
                yield seconds(stamp), ["COMBATANT_INFO", rest]
            else:
                yield seconds(stamp), next(csv.reader([rest.rstrip("\n")]))


def carried(text):
    """what a COMBATANT_INFO line says is worn (item, enchants) and on the player (buffs)"""
    gear, _, auras = text.rpartition("],[")
    gear = gear[gear.rfind("[("):]
    worn = [(i, e) for i, e in re.findall(r"\((\d+),\d+,\(([\d,]*)\)", gear)]
    return worn, re.findall(r"[A-Za-z]+-[\w-]+,(\d+),\d+", auras)


def fights(path):
    now, out = None, []
    owners, casts = {}, defaultdict(list)
    for t, r in rows(path):
        ev = r[0]
        if ev == "ENCOUNTER_START":
            now = {"name": r[2], "start": t, "rows": [], "owners": owners, "info": {},
                   "before": {p: [c for c in list_ if t - c[0] < 1800] for p, list_ in casts.items()}}
        elif ev == "ENCOUNTER_END" and now:
            now["end"] = t
            out.append(now)
            now = None
        if ev == "COMBATANT_INFO":
            if now:
                now["info"][r[1].split(",", 2)[1]] = carried(r[1])
            continue
        if ev == "SPELL_CAST_SUCCESS" and r[1].startswith("Player"):
            casts[r[1]].append((t, r[9], r[5]))
        if ev == "SPELL_SUMMON":
            owners[r[5]] = r[1]
        elif ev in ("SWING_DAMAGE", "SPELL_CAST_SUCCESS") and not r[1].startswith("Player"):
            i = 9 if ev == "SWING_DAMAGE" else 12
            if len(r) > i + 1 and r[i] == r[1] and r[i + 1].startswith("Player"):
                owners[r[1]] = r[i + 1]
        if now and len(r) > 8:
            now["rows"].append((t, r))
    return out


def fixture(fight, player, out, rng):
    owners, units = fight["owners"], {}
    delay = {}

    def unit(guid):
        if guid == player:
            return "me"
        return units.setdefault(guid, "u%d" % (len(units) + 1))

    def mine(guid):
        g = guid
        for _ in range(3):
            if g == player:
                return True
            g = owners.get(g)
        return False

    ev = []

    def put(t, order, *fields):
        ev.append((round(t / FRAME) * FRAME, order, fields))

    worn, buffs = fight["info"].get(player, ((), ()))
    for item, enchant in worn:
        put(-1, 0, "I", item, enchant or "0")
    for spell in buffs:
        put(-1, 0, "B", spell)
    for t, spell, dst in fight["before"].get(player, ()):
        put(t - fight["start"], 0, "C", spell, unit(dst) if dst and not dst.startswith("0000") else "-")
    n, target = Counter(), None
    for serial, (t, r) in enumerate(fight["rows"]):
        t -= fight["start"]
        name, src, dst = r[0], r[1], r[5]
        hostile = not (dst.startswith("Player") or owners.get(dst, "").startswith("Player"))
        if name == "SPELL_CAST_SUCCESS" and src == player:
            put(t, 0, "C", r[9], unit(dst) if dst and not dst.startswith("0000") else "-")
            continue
        # (a swing or a shot always goes to the target)
        if src == player and name.startswith(("SWING_", "RANGE_")) and dst != target:
            target = dst
            put(t - 0.3, 0, "T", unit(dst))
        kind = KIND.get(name)
        if not kind:
            continue
        own = mine(src)
        swing = name.startswith("SWING")
        spell, label, school = ("0", "swing", 1) if swing else (r[9], r[10], int(r[11], 16))
        flag, amount = "", "0"
        if name.endswith("_MISSED"):
            action = r[9] if swing else r[12]
            school = 1
        elif "HEAL" in name:
            action, school, amount = "HEAL", 1, r[-5]
            flag = "CRITICAL" if r[-1] == "1" else ""
        else:
            action = "WOUND"
            tail = r[9 if swing else 12:]
            # (19 fields of the unit's state, then: amount, base, overkill, school, resisted, blocked, absorbed, crit, glancing)
            tail = tail[19:]
            school, amount = int(tail[3]), tail[0]
            flag = "CRITICAL" if tail[7] == "1" else "GLANCING" if tail[8] == "1" else ""
        if own:
            put(t, 1, "L", kind, str(serial))
            n[kind] += 1
            if swing and src == player:
                put(t, 0, "W", "1" if name == "SWING_DAMAGE" and len(r) > 36 and r[-1] == "1" else "0")
        # A blow shows as the weapon lands: some time after its line, about the same each time
        if swing:
            if src not in delay:
                delay[src] = rng.uniform(0.2, 0.6)
            t += delay[src] + rng.gauss(0, 0.012)
        elif own and rng.random() < (0.5 if name == "SPELL_DAMAGE" and r[9] in MISSILES else 0.03):
            t += rng.uniform(0.02, 0.1)   # (a missile's number waits for it to land)
        if dst == player and action != "HEAL":
            continue
        put(t, 2, "H", unit(dst), action, flag or "-", str(school), "1" if hostile else "0", "1" if own else "0",
            spell, label, amount, str(serial))
    if sum(n.values()) < 60:
        return None
    ev.sort(key=lambda e: (e[0], 0 if e[1] == 0 else 1))
    # (lines and hits of one frame come mixed: shuffle within the frame, the casts first)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        for t, _, fields in ev:
            f.write("\t".join((fields[0], "%.3f" % t) + fields[1:]) + "\n")
    return n


def main():
    csv.field_size_limit(10 ** 7)
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("log")
    ap.add_argument("out")
    ap.add_argument("--fight", type=int)
    ap.add_argument("--player", type=int, help="only this one of the fight's players")
    ap.add_argument("--until", type=float, default=1e9, help="only so many seconds of the fight")
    args = ap.parse_args()
    rng = random.Random(7)
    missiles()
    for i, fight in enumerate(fights(args.log)):
        if args.fight is not None and i != args.fight:
            continue
        players = sorted({r[1] for _, r in fight["rows"] if r[1].startswith("Player")})
        print(i, fight["name"], round(fight["end"] - fight["start"]), len(players), "players")
        for k, p in enumerate(players):
            if args.player is not None and k != args.player:
                continue
            fight["rows"] = [r for r in fight["rows"] if r[0] - fight["start"] < args.until]
            fixture(fight, p, os.path.join(args.out, "f%02d-p%02d.tsv" % (i, k)), rng)


if __name__ == "__main__":
    main()
