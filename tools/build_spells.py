#!/usr/bin/env python3
"""Builds Spells.lua: what each player spell does, from the WoW: Forever client's own tables.

The game hides from addons which spell a hit came from. The engine works it out from the casts, so it
has to know, for each spell a player can cast: its school, whether it hits at once, flies or ticks,
how often, for how long, and what it sets off (a seal's hit, a poison, a totem's bolt).

The tables are the wago.tools exports dLootTable keeps in its cache; a missing one is downloaded there.

    py tools/build_spells.py [--build 1.60.1.71619]
"""
import argparse
import os
import re
import sys
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOOT = os.path.join(os.path.dirname(ROOT), "dLootTable")
sys.path.insert(0, os.path.join(LOOT, "tools"))
import sources  # noqa: E402

# What a spell does (Engine.lua reads the same bits)
DIRECT, TICK, HEAL, HOT, SHIELD, AREA, CHANNEL, PROC, SWING, PASSIVE, SELF, QUICKENS = \
    1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048
HITS = DIRECT | TICK | HEAL | HOT | SHIELD

# SpellEffect.Effect
DAMAGE_EFFECTS = {2, 7, 9, 17, 31, 58, 121}   # school damage, environmental, leech, the weapon ones
WEAPON_EFFECTS = {17, 31, 58, 121}
HEAL_EFFECTS = {10, 67, 75, 136}
TRIGGERS = {32, 64, 101, 142, 148, 151, 155}
AURAS = {6, 27, 35, 65, 119, 128, 129, 143, 174, 202}
ENCHANTS = {53, 54, 92, 360}
SUMMONS = {28, 74, 87, 88, 89, 90}
# SpellEffect.EffectAura
A_LEECH = 53
A_DAMAGE, A_HEAL, A_SHIELD, A_TRIGGER, A_PROC = {3, 53, 64, 89, 162}, {8, 20}, {15}, {23, 48, 227}, {42, 43, 109, 231}
# What the server's scripts bring under another name than the cast's, which no table says
SCRIPTED = {
    "Deep Wounds": r"Deep Wound$",
    "Flametongue Weapon": r"Flametongue Attack$",
    "Flametongue Totem": r"Flametongue Attack$",
    "Flametongue Totem Proc": r"Flametongue Attack$",
    "Lifebloom": r"Bloom$",
    "Searing Totem": r"Attack$",
}
# What the tables tell wrong or not at all, as a raid's log has it: [name] = { (what, period, duration) }
# (areas that hit every second come as plain hits, not as ticks)
KNOWN = {
    "Consecration": {(DIRECT | AREA | PROC, 1, 8)},
    "Volley": {(DIRECT | AREA | PROC | CHANNEL, 1, 6)},
    "Blizzard": {(DIRECT | AREA | PROC | CHANNEL, 1, 8)},
    "Hurricane": {(DIRECT | AREA | PROC | CHANNEL, 1, 10)},
    "Rain of Fire": {(DIRECT | AREA | PROC | CHANNEL, 2, 8)},
    "Wrack": {(TICK | CHANNEL | QUICKENS, 1, 6)},   # (your other ticks come twice as fast meanwhile)
    "Judgement": {(DIRECT, 0, 0)},   # (Judgement of Command, of Fury: whichever seal was on)
    "Prayer of Mending": {(HEAL | AREA | PROC, 0, 30)},
    "Vampiric Embrace": {(HEAL | AREA | PROC, 0, 60)},
    "Siphon Life": {(TICK, 3, 30), (HEAL | SELF | PROC, 3, 30)},
    "Devouring Plague": {(TICK, 3, 24), (HEAL | SELF | PROC, 3, 24)},
}
# Names unlike spells have in common: these don't tell of each other (some food makes you regenerate, and there is a
# Corruption that hits at once, which the warlock's own never did in a player's record)
COMMON = {"Food", "Drink", "Food & Drink", "Refreshment", "Well Fed", "Corruption"}
# Of several spells of one name, the players' own
PLAYERS = {"Flametongue Attack": 16368}
# Implicit targets that are more than one enemy or friend
AREA_TARGETS = {8, 15, 16, 20, 22, 24, 28, 30, 31, 33, 34, 37, 52, 53, 54, 56, 57, 61, 87, 88, 89, 90, 104, 118}


def num(v):
    return int(float(v or 0))


class Build:
    def __init__(self, build):
        w = sources.Wago(os.path.join(LOOT, "cache"), build)
        self.build = build
        self.names = {num(r["ID"]): r["Name_lang"] for r in w.rows("SpellName")}
        self.effects = defaultdict(list)
        for r in w.rows("SpellEffect"):
            if num(r["DifficultyID"]) == 0:
                self.effects[num(r["SpellID"])].append(r)
        durations = {num(r["ID"]): num(r["Duration"]) / 1000 for r in w.rows("SpellDuration")}
        self.misc = {}
        for r in w.rows("SpellMisc"):
            if num(r["DifficultyID"]) == 0:
                self.misc[num(r["SpellID"])] = (num(r["SchoolMask"]), float(r["Speed"] or 0),
                                                durations.get(num(r["DurationIndex"]), 0),
                                                num(r["Attributes_0"]), num(r["Attributes_1"]))
        self.family = {num(r["SpellID"]): num(r["SpellClassSet"]) for r in w.rows("SpellClassOptions")}
        self.enchants = {num(r["ID"]): r for r in w.rows("SpellItemEnchantment")}
        self.skills = {num(r["ID"]): r for r in w.rows("SkillLine")}
        self.abilities = w.rows("SkillLineAbility")
        self.talents = w.rows("TraitDefinition")
        self.items = w.rows("ItemEffect")
        effects = {num(r["ID"]): r for r in self.items}
        self.worn = defaultdict(set)   # [item] = what it does by itself while worn (equip, chance on hit)
        for r in w.rows("ItemXItemEffect"):
            e = effects.get(num(r["ItemEffectID"]))
            if e and num(e["TriggerType"]) in (1, 2):
                self.worn[num(r["ItemID"])].add((num(e["SpellID"]), num(e["TriggerType"])))
        self.byname = defaultdict(set)
        for sid, name in self.names.items():
            if name:
                self.byname[name].add(sid)
        self.facts = {}

    def player_spells(self):
        """the spells of the class, pet and racial skill lines, and what usable items cast"""
        found = set()
        for r in self.abilities:
            skill = self.skills.get(num(r["SkillLine"]))
            if skill and (num(r["ClassMask"]) or num(skill["CategoryID"]) in (7, 8, 10)):
                found.add(num(r["Spell"]))
        # (Forever's new talents are in no skill line: Bloom, Thrill of Adventure)
        for r in self.talents:
            found |= {num(r["SpellID"]), num(r["OverridesSpellID"]), num(r["VisibleSpellID"])}
        for r in self.items:
            found.add(num(r["SpellID"]))
        found.discard(0)
        # What those set off is told of as a cast too (each arcane missile, a seal's blow)
        for sid in list(found):
            _, sets_off, on_proc, _ = self.own(sid)
            found |= {o for o, _ in sets_off} | on_proc
        return found

    def own(self, sid):
        """what the spell's own effects do: { (flag, school, period) }, and the spells it sets off"""
        if sid in self.facts:
            return self.facts[sid]
        school, _, _, a0, a1 = self.misc.get(sid, (0, 0, 0, 0, 0))
        does, sets_off, on_proc = set(), set(), set()
        for e in self.effects.get(sid, ()):
            kind, aura = num(e["Effect"]), num(e["EffectAura"])
            area = AREA if {num(e["ImplicitTarget_0"]), num(e["ImplicitTarget_1"])} & AREA_TARGETS \
                or num(e["EffectChainTargets"]) > 1 else 0
            own = num(e["ImplicitTarget_0"]) == 1 and not area
            trigger, period = num(e["EffectTriggerSpell"]), num(e["EffectAuraPeriod"]) / 1000
            if own and (kind in DAMAGE_EFFECTS or kind in AURAS and aura in A_DAMAGE):
                continue   # (what it costs you)
            if kind in DAMAGE_EFFECTS:
                swing = SWING if kind in WEAPON_EFFECTS and a0 & 0x404 else 0   # on the next swing
                does.add((DIRECT | area | swing, school, 0))
                if kind == 9:
                    does.add((HEAL | SELF, school, 0))
            elif kind in HEAL_EFFECTS:
                does.add((HEAL | area | (SELF if own else 0), school, 0))
            elif kind in TRIGGERS and trigger:
                sets_off.add((trigger, 0))
            elif kind in ENCHANTS:
                row = self.enchants.get(num(e["EffectMiscValue_0"]))
                for i in range(3):
                    if row and num(row["Effect_%d" % i]) in (1, 3) and num(row["EffectArg_%d" % i]):
                        on_proc.add(num(row["EffectArg_%d" % i]))
            elif kind in AURAS:
                if aura in A_DAMAGE:
                    does.add((TICK | area | (AREA if kind == 27 else 0), school, period))
                    if aura == A_LEECH:
                        # (what a tick of it takes heals you in the same moment, as a heal at once: Drain Life)
                        does.add((HEAL | SELF | PROC, school, period))
                elif aura in A_HEAL:
                    does.add((HOT | area | (SELF if own else 0), school, period))
                elif aura in A_SHIELD:
                    does.add((SHIELD, school, 0))
                elif aura in A_TRIGGER and trigger:
                    sets_off.add((trigger, period))
                elif aura in A_PROC and trigger:
                    on_proc.add(trigger)
        self.facts[sid] = (does, sets_off, on_proc, bool(a1 & 0x44))
        return self.facts[sid]

    def all(self, sid, depth=0, seen=None):
        """everything a cast of the spell can bring: { (flag, school, period, spell): longest duration },
        spell: the one the hit comes as"""
        seen = seen or set()
        if sid in seen or depth > 3:
            return {}
        seen.add(sid)
        does, sets_off, on_proc, channel = self.own(sid)
        length = self.misc.get(sid, (0, 0, 0, 0, 0))[2]
        out = {}

        def add(flag, school, period, spell, dur):
            key = (flag, school, period, spell)
            out[key] = max(out.get(key, 0), dur)

        for flag, school, period in does:
            add(flag | (CHANNEL if channel and flag & (TICK | HOT) else 0), school, period, sid, length)
        for other, period in sets_off:
            for (flag, school, p, spell), dur in self.all(other, depth + 1, seen).items():
                if period and flag & (DIRECT | HEAL):
                    # a channel or an area that casts a spell every so often: its hits come like ticks
                    add(flag | PROC | (CHANNEL if channel else 0), school, period, spell, length)
                else:
                    add(flag, school, p, spell, dur or length)
        for other in on_proc:
            for (flag, school, p, spell), dur in self.all(other, depth + 1, seen).items():
                add(flag | (PROC if flag & (DIRECT | HEAL) else 0), school, p, spell, length or 1800)
        return out

    def spell(self, sid):
        """the same with what the server scripts (Holy Shock, Penance, a seal, Judgement): the tables have no
        link there, the spells of the same name (or SCRIPTED's) say what comes of it"""
        got = self.all(sid)
        name = self.names.get(sid, "")
        if name in KNOWN and (got or self.family.get(sid)):
            school = self.misc.get(sid, (0,))[0]
            return {(flag, school, p, 0): dur for flag, p, dur in KNOWN[name]}
        length, passive = self.misc.get(sid, (0, 0, 0, 0, 0))[2], self.misc.get(sid, (0, 0, 0, 0, 0))[3] & 0x40
        have = {(flag & HITS, school) for flag, school, _, _ in got}
        # (of the same class: creatures have spells of the same names)
        # (of no class: only what isn't as common as "Food", some of which makes you regenerate)
        family = self.family.get(sid, 0)
        others = {o for o in self.byname.get(name, ()) if o != sid and self.family.get(o, 0) == family} \
            if name and name not in COMMON else set()
        if name in SCRIPTED:
            others |= {o for n, ids in self.byname.items() if re.match(SCRIPTED[name], n) for o in ids}
        extra = {}
        for other in sorted(others):
            for (flag, school, p, spell), dur in self.all(other).items():
                if (flag & HITS, school) in have or (got and flag & (TICK | HOT | SHIELD)):
                    continue
                if flag & (DIRECT | HEAL) and not p \
                        and (length > 1 or passive or name.endswith("Totem")):
                    flag |= PROC
                key = (flag, school, p)
                was = extra.get(key)
                # (one part for all of them; a class's own spell before a creature's, then the newest: Forever's
                # own have the high numbers)
                best = max((spell, was[0]) if was else (spell,), key=lambda o: (self.family.get(o, 0) > 0, o))
                extra[key] = (best, max(dur, length, was[1] if was else 0))
        for (flag, school, p), (spell, dur) in extra.items():
            got[(flag, school, p, spell)] = dur
        if passive:
            got = {(flag | PASSIVE, school, p, spell): dur for (flag, school, p, spell), dur in got.items()}
        got = {(flag, school, p, PLAYERS.get(self.names.get(spell), spell)): dur
               for (flag, school, p, spell), dur in got.items()}
        # A hit that comes under the cast's own name needs no spell of its own
        out = {}
        for (flag, school, p, spell), dur in got.items():
            key = (flag, school, p, 0 if self.names.get(spell) == name else spell)
            out[key] = max(out.get(key, 0), dur)
        return out


def fmt(v):
    return ("%.2f" % v).rstrip("0").rstrip(".") or "0"


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--build", default="1.60.1.71619")
    ap.add_argument("--out", default=os.path.join(ROOT, "Spells.lua"))
    args = ap.parse_args()
    b = Build(args.build)
    rows = {}
    wanted = b.player_spells()
    # What worn gear and enchants do by themselves
    items, enchants = {}, {}
    for item, spells in b.worn.items():
        ids = sorted(s for s, _ in spells if b.spell(s))
        if ids:
            items[item] = ids
            wanted.update(ids)
    for eid, r in b.enchants.items():
        ids = sorted({num(r["EffectArg_%d" % i]) for i in range(3) if num(r["Effect_%d" % i]) in (1, 3, 7)} - {0})
        ids = [s for s in ids if b.spell(s)]
        if ids:
            enchants[eid] = ids
            wanted.update(ids)
    for sid in sorted(wanted):
        got = b.spell(sid)
        if not got:
            continue
        speed = b.misc.get(sid, (0, 0, 0, 0, 0))[1]
        parts = ["%d,%d,%s,%s%s" % (flag, school, fmt(period), fmt(dur), ",%d" % spell if spell else "")
                 for (flag, school, period, spell), dur in sorted(got.items())]
        rows[sid] = "%s;%s" % (fmt(speed), ";".join(parts))
    # The same text for many ranks: each once, then the spells that have it
    groups = defaultdict(list)
    for sid, text in rows.items():
        groups[text].append(sid)
    lines = ["-- Made by tools/build_spells.py from the client's tables, build %s. Don't edit." % args.build,
             "-- [what it does] = the spells: \"speed;flags,school,period,duration[,the hit's own spell];...\" (flags: Engine.lua)",
             "local _, ns = ...", "ns.SPELL_BUILD = \"%s\"" % args.build, "ns.SPELL_DATA = {"]
    for text in sorted(groups, key=lambda t: groups[t][0]):
        lines.append('["%s"]="%s",' % (text, " ".join(map(str, groups[text]))))
    lines.append("}")
    # The same spell on many items: the spell once, then the items (or enchants)
    for label, table in (("ITEM_SPELLS", items), ("ENCHANT_SPELLS", enchants)):
        by = defaultdict(list)
        for key, ids in table.items():
            for sid in ids:
                by[sid].append(key)
        lines.append("ns.%s = {" % label)
        for sid in sorted(by):
            lines.append('[%d]="%s",' % (sid, " ".join(map(str, sorted(by[sid])))))
        lines.append("}")
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("%d spells, %d kinds, %d bytes" % (len(rows), len(groups), os.path.getsize(args.out)))


if __name__ == "__main__":
    main()
