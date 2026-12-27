# dBattleText

<img src=".github/logo.png" alt="" width="128" align="right">

Scrolling battle text for World of Warcraft: Forever: your damage and healing as moving numbers with the
spell's icon, what is done to you beside them, and short notices (combat, interrupts, dispels).

The button on the minimap opens the settings, a right-click on it a menu. So do `/dbt` (the settings), `/dbt test` (made-up
numbers) and `/dbt move` (unlocks the areas: drag them, then press the lock button on any of them, or `/dbt lock`).

For **World of Warcraft: Forever** (1.60). Downloads: [CurseForge](https://www.curseforge.com/wow/addons/dbattletext) and [GitHub releases](https://github.com/Danpiel/dBattleText/releases).

- Hits and heals of one spell within 0.3 seconds become one number with their count: `600 (3)`. The time can be
  changed (0 turns it off); 0.3 is what Mik's Scrolling Battle Text takes.
- A heal of no known spell, such as somebody else's on you, has a green cross for an icon.
- Ticks of healing add up to numbers that grow: one for each cast of Wild Growth or Tranquility, and one for each other
  spell (Rejuvenation on however many) every 3 seconds. The time can be changed (0 turns it off).
- Heals below an amount of your choice can be left out; each character has its own. What counts is the number on the screen, so small heals that
  add up to enough do show. What you drain yourself (Drain Life) always shows.
- Ticks of damage of one spell add up for a second.
- Icons can be turned off for damage and for healing.
- In and out of combat: crossed swords from the game's own art come down with a flash, and dim as the fight is over.
  A switch makes both plain text.
- Four areas (right, left, below and above you), each with its own way of moving: a column (down or up, straight or bent),
  popping up, a fountain, or sliding sideways; its own size, opacity, alignment and place. Your damage, your healing, damage
  to you and healing on you each go to the area you pick.
- A critical hit is a quarter bigger and stands still beside the column; its icon stays small. Both can be changed.
- Any font other addons share (LibSharedMedia), or the game's; crits can have their own.
- Your damage is counted by the game's own damage meter, so nobody else's gets in, whoever your target is.

**After installing it, type `/reload` once.** The addon's Combat Log filter comes in with that (see below).
If BattleText Forever or ZSBT is on too, dBattleText offers to turn it off: both would show every number.

## How it works without the combat log

The game no longer lets addons read the combat log. Four things are left, and none is enough alone:

| What an addon gets | What it says | What it doesn't |
|---|---|---|
| `UNIT_COMBAT` | a unit was hit, healed or missed: school, crit, and the amount as a hidden value that can be drawn | who did it, with what |
| `COMBAT_LOG_MESSAGE` | that the Combat Log window got a line, and the line's colour | the text (sealed) |
| your own casts and swings | what you cast, on whom, when | what came of it |
| the game's damage meter | your total damage of the fight, as a hidden value | single hits, crits, when |

The colours are the Combat Log filter's, and a filter is the player's own setting. So the addon saves a filter
that lets only your own events through and gives each kind of event its colour (`LogFilter.lua`). From then on a
line says "you just did a direct hit" or "a tick of yours". The hit of that kind in the same frame is yours. If there
are several, their order tells: the game sends a heal or a tick right before its line and an instant spell's hit right
after it (in a record of a 40-player raid all 655 of a druid's heals came so). What gives you back what it takes, like the
undead's Touch of the Grave, is known by your heal right after its hit. Missiles, wands and weapon blows land later, and
the addon waits for them. A hit
no line speaks for is somebody else's and never shows, whoever your target is. Each line stands for one number, so
there are never more numbers than things you did. Which spell it was follows from what you have going: the cast, its school,
its travel time, the beat of its ticks, seals, poisons, totems and worn gear (`Engine.lua`, `Spells.lua`).

BattleText Forever and ZSBT start from the same first two events; the code here is its own. So is the display's, though
its idea (the ways to move, crits that stay in place, a look for each area) is BattleText Forever's, by severd8.

### Your damage and nobody else's

`UNIT_COMBAT` doesn't say who hit, so in a crowd a stranger's hit in the same frame can pass for yours. The damage
meter counts each player apart. So the line says *that* you hit, and what the meter then has more than before is what
you hit *for* (`Meter.lua`):

- One hit of yours since the meter's last change: that is its exact number, and it shows even if the game told of the
  hit nowhere else.
- Several at once: those that can only be yours show by themselves, and the rest as one number with the icons of all of
  them and their count: `340 (2)`.

How soon the meter follows a hit isn't documented, so the addon learns it from your first hits (three of them, each after
a quiet moment) and keeps it. `/dbt check` tells. If the meter is turned off in the game's settings, can't be measured, or
the Combat Log runs another filter, the numbers come from `UNIT_COMBAT` alone. Healing always does.

### How often it is right

Measured on 15 fights of a 19-player raid (`tests/accuracy.lua`). By the damage meter, all of a player's 58,600 damaging
hits are shown and 99.4% of the numbers are exact, if the meter follows at once; 97.3% if it changes only once a
second. Without the meter, 93% of a player's own hits and heals are shown and 94% of what is shown is theirs. 87% carry
the right spell either way. That is the hardest case; alone or in
a party hardly anything lands in the same frame. The raid's log was turned into the events an addon would get, so
this is a model of the game, not a recording from it.

### Adding up what can't be read

An amount is a hidden value: an addon can't add two of them or compare one with a limit. But the game's own functions
take them and give hidden values back (`Hidden.lua`):

- **A sum**: two invisible bars end to end, each as long as its amount. The second one ends at the sum.
- **A difference**: two bars from the same start; the gap between their ends.
- **A limit**: the amount divided by the limit without the fraction is 0 for whatever is below it, and the game can
  write a 0 as an empty text.

The addon never learns the numbers. As you log in it tries all three on numbers it knows and only uses what comes out
right; otherwise hits stay apart, every heal shows and the meter isn't used. `/dbt check` tells what works in your game.

### What can't be done

- A hit on something you neither see a nameplate of nor have targeted has a line but no number.
- A heal below the limit is an empty text, so it still takes its place in the column for a moment.
- What others do to you comes without a name, so hits of one school on you within the time add up, whoever they are from.
- Heals of one kind in the same frame can be swapped, and so can the crit and the icon of a hit; its number can't.
- Ticks of the same school that fall together can swap their icons.
- The filter is written as you log out. If another filter is picked in the Combat Log window, your hits are told
  apart only roughly until the next login.

## Development

- `tools/build_spells.py` makes `Spells.lua` from the client's tables (needs dLootTable beside this folder).
- `tools/make_fixture.py` turns a combat log file into what an addon would have seen of it.
- `Debug.lua` is only in the working copy (the packager leaves it out). It records all the time what you cast and when,
  what the game told, and what was drawn, without amounts and names, into `dBattleTextLog`, saved on logout or /reload.
  `py tools/read_log.py --spell 1238215` tells what came after each cast of a spell; `/dbt record` sets a mark.
- `tools/make_icon.py` draws the icon and the logo.
- Tests: `lua5.1 tests/run.lua`, `lua5.1 tests/locales.lua`,
  `lua5.1 tests/accuracy.lua -least 85 82 72 tests/raid/*.tsv`,
  `lua5.1 tests/accuracy.lua -meter 0 0 -exact 93 tests/raid/*.tsv`.

MIT, see [LICENSE](LICENSE).
