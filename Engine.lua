-- Which hits are yours, and what they were.
--
-- The game keeps the combat log from addons. What an addon gets:
--   * UNIT_COMBAT: a unit was hit, healed or missed: the school, whether it was a crit, and the amount as a
--     hidden value (it can be drawn, not read or compared). Not who did it, nor with what.
--   * COMBAT_LOG_MESSAGE: each line of the Combat Log window. Its text is sealed, its colour isn't, and the
--     colours are the log filter's own (LogFilter.lua). With a colour for each kind of event and only your
--     own events let through, a line says "you just did something of this kind".
--   * your own casts and swings.
-- A line and its hit come in the same frame, except a blow with a weapon: that one shows as the weapon lands,
-- some tenths of a second after its line, about as long each time. So each line takes one hit of its kind,
-- the one that fits best, and a hit no line takes is somebody else's.
-- Among many hits in a frame their order tells: a heal or a tick comes right before its line, what a spell does at
-- once right after it (a player's own record of a raid: 655 of 655 heals; tools/read_log.py --order).
-- What takes health and gives it to you at once (Touch of the Grave) heals you right after its hit: 44 of 44.
--
-- Nothing here asks the game for anything: Feed.lua brings the events with their times, the tests bring
-- those of a real raid (tests/accuracy.lua).

local _, ns = ...
local E = {}
ns.Engine = E

-- What a spell does (the bits tools/build_spells.py writes)
local DIRECT, TICK, HEAL, HOT, SHIELD, AREA, CHANNEL, PROC, SWING, PASSIVE, SELF, QUICKENS =
	1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048
E.PASSIVE = PASSIVE

local floor, abs, min, max = math.floor, math.abs, math.min, math.max
local remove = table.remove

local function Has(flags, bit) return floor(flags / bit) % 2 == 1 end

-- Two school masks that have a school in common (a Frostfire hit comes as either)
local function SameSchool(a, b)
	if not a or not b or a == b then return true end
	local bit = 1
	while bit <= 64 do
		if Has(a, bit) and Has(b, bit) then return true end
		bit = bit * 2
	end
	return false
end

---------------------------------------------------------------------------
-- What each spell does
---------------------------------------------------------------------------
local spells   -- [id] = the text of its group, until it's asked for
local parsed = {}

local function Load()
	spells = {}
	for text, ids in pairs(ns.SPELL_DATA or {}) do
		for id in ids:gmatch("%d+") do spells[tonumber(id)] = text end
	end
end

-- { speed =, { flags =, school =, period =, duration =, id = }, ... }, or nil for a spell that hits nobody
function E:Spell(id)
	if not spells then Load() end
	local text = spells[id]
	if not text then return nil end
	if not parsed[text] then
		local spell = { speed = tonumber(text:match("^[^;]+")) or 0 }
		for flags, school, period, duration, own in text:gmatch(";(%d+),(%d+),([%d.]+),([%d.]+),?(%d*)") do
			flags = tonumber(flags)
			spell[#spell + 1] = {
				flags = flags, school = tonumber(school), period = tonumber(period), duration = tonumber(duration),
				id = tonumber(own),   -- the hit's own spell, when it has another name
				direct = Has(flags, DIRECT), tick = Has(flags, TICK), heal = Has(flags, HEAL), hot = Has(flags, HOT),
				shield = Has(flags, SHIELD), area = Has(flags, AREA), proc = Has(flags, PROC),
				channel = Has(flags, CHANNEL), swing = Has(flags, SWING), passive = Has(flags, PASSIVE),
				self = Has(flags, SELF), quickens = Has(flags, QUICKENS),
			}
		end
		local hurts, heals
		for _, part in ipairs(spell) do
			hurts, heals = hurts or part.direct, heals or part.heal and part.self and part.period == 0
		end
		spell.gives = hurts and heals and true or false   -- (Touch of the Grave, Death Coil)
		parsed[text] = spell
	end
	return parsed[text]
end

-- Whether it takes health to give it to you (Drain Life). Not what goes off by itself
function E:Drains(id)
	local gives, takes
	for _, part in ipairs(self:Spell(id) or {}) do
		if part.passive then return false end
		gives = gives or part.heal and part.self
		takes = takes or part.direct or part.tick
	end
	return gives and takes and true or false
end

-- The passives that can go off, for Feed.lua to ask which of them you have
function E:Passives()
	if not spells then Load() end
	local list = {}
	for id, text in pairs(spells) do
		local spell = self:Spell(id)
		if spell[1] and spell[1].passive then list[#list + 1] = id end
	end
	return list
end

local function Index(data)
	local index = {}
	for spell, keys in pairs(data or {}) do
		for key in keys:gmatch("%d+") do
			key = tonumber(key)
			index[key] = index[key] or {}
			index[key][#index[key] + 1] = spell
		end
	end
	return index
end
local ofItem, ofEnchant
-- What a worn item (or an enchant on it) does by itself: its spells, or nil
function E:ItemSpells(item)
	ofItem = ofItem or Index(ns.ITEM_SPELLS)
	return ofItem[item]
end
function E:EnchantSpells(enchant)
	ofEnchant = ofEnchant or Index(ns.ENCHANT_SPELLS)
	return ofEnchant[enchant]
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
-- A line's kind: which hits it can be of
local CATEGORY = {
	direct = "damage", tick = "damage", swing = "damage", shot = "damage", shield = "damage",
	directMiss = "miss", tickMiss = "miss", swingMiss = "miss", shotMiss = "miss", shieldMiss = "miss",
	heal = "heal", hot = "heal", damage = "damage", healing = "heal", any = "any",
}
local PLAIN = { directMiss = "direct", tickMiss = "tick", swingMiss = "swing", shotMiss = "shot", shieldMiss = "shield" }

local EARLY, LATE = 0.04, 0.13     -- a hit this long before its line, or after it (a blow aside)
local FLYING, SHOT = 0.32, 0.25    -- the same after the line of a missile, and of a wand or a bow
local HITCH = 0.06                 -- a frame this long is a stutter
local BLOW_MOST = 1.0              -- a blow this long after its line at most
local BLOW_BIN = 0.03              -- how finely the usual delay of your blows is learnt
local BLOW_NEAR = 0.075            -- a blow this near the usual delay is yours
local FLIGHT_YARDS = 41            -- a missile's longest way
local HIT_KEEP = 1.4
local LONGER = 1.35                -- talents and gear make what ticks last longer than the tables say (Rejuvenation 15 s
                                   -- instead of 12, Regrowth 27 instead of 21): up to so many times as long

E.me = "me"   -- the key of your own unit

function E:Reset()
	self.target = nil
	self.lines, self.hits, self.live, self.quick = {}, {}, {}, nil
	self.order = 0   -- of the lines and hits, as the game told them
	self.blows = { [0] = {}, [1] = {}, [2] = {} }   -- [hand, 2: your pet] = { [bin] = how often a hit came that long after the line }
	self.hands = {}
	self.swung = nil
	self.strange = {}      -- when the last blows came that were nobody's of yours, the newest first
	self.shots = {}        -- [school] = how many of your shots were of it
	self.unmeasured = {}   -- lines of damage the meter hasn't got yet (Meter.lua)
end
E:Reset()

---------------------------------------------------------------------------
-- What you have going: each part of each cast that can still bring a hit
---------------------------------------------------------------------------
local NOTHING = { speed = 0, { flags = 0, school = 1, period = 0, duration = 0, direct = true, missOnly = true } }

local function Ends(part, spell, now, standing)
	if part.passive or standing then return math.huge end
	if part.tick or part.hot or part.shield or part.proc then
		local longer = (part.tick or part.hot) and not (part.area or part.channel or part.proc) and LONGER or 1
		return now + (part.duration > 0 and part.duration * longer or 30) + 0.6
	end
	return now + (spell.speed > 0 and FLIGHT_YARDS / spell.speed or 0) + 0.5
end

-- What works by itself, all of it anew. A buff cast since stays as the cast it was.
-- enchants: of the weapons (poisons, totems' too) and worn gear. buffs: on you. passives: that you have.
-- items: what worn ones do by themselves. The first are the likelier ones where several fit.
function E:Standing(now, enchants, buffs, passives, items)
	for i = #self.live, 1, -1 do
		if self.live[i].standing then remove(self.live, i) end
	end
	for _, id in ipairs(enchants or {}) do self:Cast(now, id, nil, 1) end
	for _, id in ipairs(buffs or {}) do self:Cast(now, id, nil, 2) end
	for _, id in ipairs(passives or {}) do self:Cast(now, id, nil, 3) end
	for _, id in ipairs(items or {}) do self:Cast(now, id, nil, 4) end
end

-- A cast of yours. unit: whom it went to, when that's known. standing: see above
function E:Cast(now, id, unit, standing)
	local spell = self:Spell(id)
	if not spell then
		-- A spell that brings no number (Sunder Armor) can still miss
		if standing or unit == self.me then return end
		spell = NOTHING
	end
	local cast = { id = id, at = now, unit = unit }
	for _, part in ipairs(spell) do
		if standing ~= 2 or part.shield or part.proc or part.passive then
			-- The same spell on the same unit again starts it over; an area, a buff or a channel has only one.
			-- (whom it went to not told: it may be another one's, so both stay till a tick tells)
			if not (part.direct or part.heal) or part.proc then
				for i = #self.live, 1, -1 do
					local old = self.live[i]
					if old.id == id and old.part == part
						and (part.area or part.shield or part.proc or part.channel or unit and old.unit == unit) then
						remove(self.live, i)
					end
				end
			end
			if part.quickens then self.quick = now + part.duration end
			self.live[#self.live + 1] = { id = id, part = part, spell = spell, cast = cast, at = now, unit = unit,
				ends = Ends(part, spell, now, standing), last = {}, standing = standing }
		end
	end
end

function E:ChannelStop(now, id)
	self.quick = nil
	for _, live in ipairs(self.live) do
		if live.id == id and live.part.channel then live.ends = min(live.ends, now + 0.4) end
	end
end

function E:UnitGone(unit)
	for i = #self.live, 1, -1 do
		local live = self.live[i]
		live.last[unit] = nil
		if live.unit == unit and not live.part.area and (live.part.tick or live.part.hot) then remove(self.live, i) end
	end
end

-- The same unit under another key (a target found to be that nameplate)
function E:Rename(old, new)
	if old == new then return end
	for _, live in ipairs(self.live) do
		if live.unit == old then live.unit = new end
		live.last[new], live.last[old] = live.last[new] or live.last[old], nil
	end
	for _, line in ipairs(self.lines) do if line.unit == old then line.unit = new end end
	for _, hit in ipairs(self.hits) do if hit.unit == old then hit.unit = new end end
	if self.target == old then self.target = new end
end

local AUTO = { [75] = true, [5019] = true }   -- Auto Shot, a wand's Shoot: their lines are shots

-- How well a hit fits a part of a cast (nil: it can't be of it)
local function Fit(live, kind, hit)
	local part, now = live.part, hit.at
	if now < live.at - EARLY or now > live.ends then return nil end
	if hit.kind == "heal" then
		if not (part.heal or part.hot) then return nil end
		-- (the log tells a heal over time from one at once)
		if part.heal and kind == "hot" and part.period == 0 then return nil end
		if part.hot and not part.heal and kind == "heal" then return nil end
	else
		if part.heal or part.hot then return nil end
		if hit.kind == "damage" and (part.missOnly or not SameSchool(part.school, hit.school)) then return nil end
		-- (a pet's Torment, whose target isn't told: only right as it's cast)
		if part.missOnly and not live.unit and now - live.at > EARLY then return nil end
	end
	if part.self and hit.unit ~= E.me or kind == "direct" and AUTO[live.id] then return nil end
	local since = now - live.at
	local score
	if hit.kind == "miss" and kind == "direct" and part.tick and not live.standing and not live.used
		and since <= 0.1 + (live.spell.speed > 0 and FLIGHT_YARDS / live.spell.speed or 0) then
		-- What was to work over time didn't take: that is told as a miss at once
		score = 7
	elseif part.shield then
		if kind ~= "shield" and kind ~= "damage" then return nil end
		score = 6
	elseif kind == "shield" then
		return nil
	elseif live.standing and not part.passive and not (part.period > 0 and live.last[hit.unit]) then
		-- Set off by a weapon or an item: any time
		if kind == "shot" or (part.tick or part.hot) ~= (kind == "tick" or kind == "hot") then return nil end
		score = 2.5
	elseif part.period > 0 then
		-- A tick: on its beat, counted from the last one on that unit (or the cast)
		-- (a heal on many ticks on all of them at once: on the beat of its cast, never at the cast itself, once on each)
		local many = part.hot and part.area
		if many and (now - live.at < part.period / 2 or live.last[hit.unit] and now - live.last[hit.unit] < part.period / 2) then
			return nil
		end
		local from = not many and live.last[hit.unit] or live.at
		local period = part.period
		if E.quick and not part.quickens and now <= E.quick + 0.1 then period = period / 2 end
		local beat = (now - from) / period
		local off = abs(beat - floor(beat + 0.5)) * period
		if beat < 0.5 and not (part.area and not live.last[hit.unit]) then off = period end
		score = 6.5 - min(max(off - 0.04, 0), 0.25) * 20
		local ticks = part.tick or part.hot
		if ticks and (kind == "direct" or kind == "heal") then score = score - 4
		elseif not ticks and (kind == "tick" or kind == "hot") then score = score - 2 end
		if kind == "shot" or kind == "swing" then return nil end
		-- (past its time in the tables: only if nothing else fits as well)
		if ticks and part.duration > 0 and since > part.duration + 0.6 then score = score - 1 end
	elseif part.tick or part.hot then
		score = (kind == "tick" or kind == "hot") and 2 or -2
	elseif part.proc or part.passive then
		if kind == "shot" then return nil end
		score = (kind == "tick" or kind == "hot") and 0 or live.standing and 2.5 or 3.5
	else
		-- A hit at once, or as the missile lands
		if kind == "tick" or kind == "hot" then return nil end
		if live.used and not (part.area and live.used == now) then return nil end
		if live.spell.speed > 0 then
			score = 7 - max(0, since - FLIGHT_YARDS / live.spell.speed) * 8 + min(since, 1)
		else
			score = 8 - max(0, since - 0.1) * 40
		end
	end
	-- Whom it went to
	if live.unit then
		if live.unit == hit.unit then score = score + 2
		elseif not (part.area or part.proc or part.shield or part.passive) then score = score - 6 end
	elseif part.tick or part.hot then
		score = score + (live.last[hit.unit] and 1 or -0.5)
	elseif (part.proc or live.standing) and not part.heal and hit.unit == E.target then
		score = score + 0.5
	end
	if part.self then score = score + 1 end
	-- What gives you back what it takes: your heal comes right after its hit
	if live.spell.gives and part.direct and hit.kind == "damage" and kind ~= "tick" then
		if hit.gives then score = score + 9 elseif live.standing then score = score - 1.5 end
	end
	if live.standing then score = score - live.standing * 0.2 end
	return score > 0 and score or nil
end

-- What a hit was, as well as can be told: the part of a cast, and how well it fits
function E:Name(kind, hit)
	local best, score
	for _, live in ipairs(self.live) do
		local fit = Fit(live, kind, hit)
		if fit and (not score or fit > score) then best, score = live, fit end
	end
	return best, score or 0
end

---------------------------------------------------------------------------
-- What came
---------------------------------------------------------------------------
-- The time of this frame, and of the one before
function E:Moment(now)
	if now ~= self.frame then self.framed, self.frame = self.frame, now end
end

function E:Line(now, kind)
	if not CATEGORY[kind] then return end
	-- (a filter that isn't ours tells no kinds: your swing at that moment does)
	if (kind == "any" or kind == "damage") and self.hands[1] and now - self.hands[1].at < 0.05 then kind = "swing" end
	self.order = self.order + 1
	local line = { at = now, kind = kind, category = CATEGORY[kind], order = self.order }
	-- Now and then a line comes a frame after its hit, mostly as the game stutters
	self:Moment(now)
	line.prior = self.framed
	if line.prior and now - line.prior > HITCH and now - line.prior < 1 then line.hitch = line.prior end
	if kind == "swing" or kind == "swingMiss" then
		local hand = self.hands[1]
		line.blow = true
		-- (without a swing of yours it is your pet's, who has a target of its own)
		line.hand = hand and now - hand.at < 0.3 and remove(self.hands, 1).hand or (self.swung or self.pet) and 2 or 0
		line.unit = line.hand < 2 and self.target or nil
		line.likely = line.hand == 2 and self.petTarget or nil
		self:FadeBlows(line.hand)
	end
	line.late = (kind == "shot" or kind == "shotMiss") and SHOT
		or (kind == "direct" or kind == "directMiss") and self:Flies(now) and FLYING or LATE
	self.lines[#self.lines + 1] = line
	if self.metered and line.category == "damage" then
		line.metered = true
		self.unmeasured[#self.unmeasured + 1] = line
	end
	return line
end

-- Whether a missile of yours is on its way
function E:Flies(now)
	for _, live in ipairs(self.live) do
		if live.part.direct and not live.used and live.spell.speed > 0 and now <= live.ends then return true end
	end
	return false
end

-- Whom you have targeted (nil: nobody, or not known)
function E:Target(unit) self.target = unit end

-- Whether you have a pet, and whom it is after (nil: nobody, or not known)
function E:Pet(has, unit) self.pet, self.petTarget = has, has and unit or nil end

-- A swing of yours (hand: 0 main, 1 off)
function E:Swing(now, hand)
	self.swung = true
	while self.hands[1] and now - self.hands[1].at > 0.3 do remove(self.hands, 1) end
	self.hands[#self.hands + 1] = { at = now, hand = hand == 1 and 1 or 0 }
end

-- unit: any key that stays the same for it. amount: passed on untouched
function E:Hit(now, unit, action, flag, amount, school)
	local kind = action == "WOUND" and "damage" or action == "HEAL" and "heal" or "miss"
	self:Moment(now)
	self.order = self.order + 1
	local before = self.hits[#self.hits]
	if kind == "heal" and unit == self.me and before and before.at == now and before.order == self.order - 1
		and before.kind == "damage" and not before.past then
		before.gives = true
	end
	self.hits[#self.hits + 1] = { at = now, unit = unit, kind = kind, action = action, flag = flag, amount = amount,
		school = school, order = self.order }
	-- What comes after a blow's line teaches the usual delay: yours falls in the same place each time, the
	-- others' anywhere
	if kind == "heal" or school ~= 1 then return end
	for _, line in ipairs(self.lines) do
		if line.blow and now - line.at <= BLOW_MOST then self:LearnBlow(line.hand, now - line.at) end
	end
end

-- A hit that isn't told here (one you took, a heal of an enemy). A line right beside it may be of it: Life Tap's
function E:Past(now, action, school)
	self.order = self.order + 1
	if action == "WOUND" and school == 1 or action ~= "WOUND" and action ~= "HEAL" then return false end
	self.hits[#self.hits + 1] = { at = now, unit = self.me, kind = action == "HEAL" and "heal" or "damage", action = action,
		school = school, order = self.order, past = true }
	return true
end

---------------------------------------------------------------------------
-- Lines and hits put together
---------------------------------------------------------------------------
-- Where the hit stands to its line, as proof: right beside it on the side where its kind has it (more than whatever a
-- spell's school, beat and target say together), or on the other one
local RIGHT_SIDE, OTHER_SIDE = 12, 3
local BEFORE = { heal = true, hot = true, tick = true, tickMiss = true, healing = true }
local function Beside(line, hit, live)
	if hit.at ~= line.at then return 0 end
	local side = hit.order - line.order
	if side ~= 1 and side ~= -1 then return 0 end
	local before = BEFORE[line.kind] or false
	-- (what drains tells its line first)
	if line.kind == "tick" and live and live.part.channel and E:Drains(live.id) then before = false end
	if (side == -1) ~= before then return OTHER_SIDE end
	-- (a missile lands later as often as not: then it is a stranger's hit that stands there)
	if not before and line.category == "damage" and not (live and live.spell.speed == 0) then return OTHER_SIDE end
	return RIGHT_SIDE
end

-- (heals and ticks are never apart from their lines: 1,250 of 1,250 in a player's record)
local TOGETHER = { heal = true, hot = true, tick = true, tickMiss = true }

-- (a wand's shot is of its school: one that never was, while another often is, isn't the wand's)
local function Strange(school)
	if E.shots[school] then return false end
	for _, n in pairs(E.shots) do if n >= 3 then return true end end
	return false
end

local function CanBe(line, hit)
	if hit.at ~= line.at then
		if TOGETHER[line.kind] and hit.at ~= line.prior then return false end
		if line.kind == "shot" and hit.kind == "damage" and Strange(hit.school) then return false end
	end
	if hit.past and (line.blow or hit.at ~= line.at or abs(hit.order - line.order) ~= 1) then return false end
	if line.category ~= "any" and line.category ~= hit.kind then return false end
	if line.blow and hit.kind == "damage" and hit.school ~= 1 then return false end
	if line.unit and line.unit ~= hit.unit then return false end
	return true
end

-- The hit is yours: tell what it was. sure: no other hit could have been it
function E:Give(line, hit, live, sure)
	hit.taken = true
	line.done = true
	if hit.past then
		if live then live.used = hit.at end
		if line.metered then self:Resolve(line) end
		return
	end
	local kind = PLAIN[line.kind] or line.kind
	if line.kind == "shot" and hit.at == line.at and hit.school and abs(hit.order - line.order) == 1 then
		self.shots[hit.school] = (self.shots[hit.school] or 0) + 1
	end
	if live then
		local part = live.part
		-- (a line that doesn't tell ticks from the rest: the spell does)
		if kind == "any" or kind == "damage" or kind == "healing" then
			kind = part.tick and "tick" or part.hot and "hot" or kind
		end
		-- (Drain Life heals at once, but with each of its ticks)
		if kind == "heal" and part.self and part.period > 0 then kind = "hot" end
		live.last[hit.unit] = hit.at
		if (part.direct or part.heal) and not part.proc and part.period == 0 then live.used = hit.at end
		-- One part of a cast says whom the rest went to
		if not part.area and not part.proc and not live.unit then
			for _, other in ipairs(self.live) do
				if other.cast == live.cast and not other.unit then other.unit = hit.unit end
			end
			-- (the one on that unit from before is over)
			for i = #self.live, 1, -1 do
				local old = self.live[i]
				if old.id == live.id and old.unit == hit.unit and old.at < live.at and (old.part.tick or old.part.hot)
					and not old.part.area and not old.part.channel and not old.standing then
					remove(self.live, i)
				end
			end
		end
	end
	if line.metered and hit.kind == "damage" then return self:Resolve(line, hit, kind, live, sure) end
	if self.Show then self.Show(hit, kind, live and (live.part.id or live.id) or nil, live and live.id or nil, live and live.at or nil) end
end

---------------------------------------------------------------------------
-- Steps of the damage meter: what it has more than before is the damage of the lines since
---------------------------------------------------------------------------
-- A line whose hit is known (or, hit = nil, isn't to be found: the meter tells its amount all the same)
function E:Resolve(line, hit, kind, live, sure)
	if not hit then
		kind = PLAIN[line.kind] or line.kind
		hit = { at = line.at, unit = line.unit or self.target, kind = "damage", action = "WOUND", school = line.blow and 1 or nil }
		if not line.blow then
			live = self:Name(kind, hit)
			hit.school = live and live.part.school
		end
		sure = false
		line.lost = true
	end
	line.hit, line.as, line.sure = hit, kind, sure
	line.spell, line.parent = live and (live.part.id or live.id) or nil, live and live.id or nil
	local step = line.step
	-- (alone in its step: then the meter has the very number)
	if sure and not (step and #step == 1) then
		line.shown = true
		self.Show(hit, kind, line.spell, line.parent)
	end
	if step then
		step.left = step.left - 1
		if step.left == 0 then self:Finish(step) end
	end
end

function E:Unmeasured() return self.unmeasured[1] ~= nil end

-- The meter has changed: the lines up to then make a step (nil: there are none)
function E:Step(upTo)
	local step, list = { left = 0 }, self.unmeasured
	while list[1] and list[1].at <= upTo do
		local line = remove(list, 1)
		step[#step + 1] = line
		line.step = step
		if not line.hit then step.left = step.left + 1 end
	end
	return step[1] and step or nil
end

-- step.from and step.to are there: your total before and after it
function E:Measured(step)
	if step.left == 0 then self:Finish(step) end
end

-- Every line of the step has its hit: what didn't show by itself shows as one number
function E:Finish(step)
	local rest, known = {}, {}
	for _, line in ipairs(step) do
		if line.shown then known[#known + 1] = line.hit.amount else rest[#rest + 1] = line end
	end
	if rest[1] then self.Rest(step, known, rest) end
end

-- One number for these lines (amount: nil if the meter couldn't tell it: then each by itself, as far as it is known)
function E:ShowRest(rest, amount)
	if type(amount) == "nil" then
		for _, line in ipairs(rest) do
			if not line.lost then self.Show(line.hit, line.as, line.spell, line.parent) end
		end
		return
	end
	local first, crits, spells, found = rest[1], 0, {}, {}
	-- (a tick among other hits: those name it, for ticks can be left out)
	for i = #rest, 1, -1 do if rest[i].as ~= "tick" then first = rest[i] end end
	local school, same = first.hit.school, true
	for _, line in ipairs(rest) do
		if line.hit.flag == "CRITICAL" then crits = crits + 1 end
		local what = line.spell or line.as
		if not found[what] then
			found[what] = true
			spells[#spells + 1] = { kind = line.as, spell = line.spell }
		end
		same = same and line.hit.school == school
	end
	self.Show({ kind = "damage", action = "WOUND", amount = amount, unit = first.hit.unit, school = same and school or nil,
		flag = #rest == 1 and first.hit.flag or nil, hits = #rest, crits = crits, lines = rest,
		spells = spells[2] and spells or nil }, first.as, first.spell, first.parent)
end

-- Lines the meter never followed: the engine's own numbers. true: there were some
function E:GiveUp(before)
	local list, any = self.unmeasured, false
	while list[1] and list[1].at < before do
		any = true
		local line = remove(list, 1)
		line.metered = nil
		if line.hit and not line.shown and not line.lost then self.Show(line.hit, line.as, line.spell, line.parent) end
	end
	return any
end

-- How long after their line this hand's blows usually land: a list, the shortest first; nil: not known yet.
-- (Mostly it is one. A creature can have two ways to strike: a demon's land after .50 s or .86 s.)
local BLOW_APART = 5   -- bins between two of them at least
function E:BlowDelays(hand)
	local bins = self.blows[hand]
	local function Around(bin) return (bins[bin] or 0) + (bins[bin - 1] or 0) + (bins[bin + 1] or 0) end
	local all, best, most = 0, nil, 2.5
	for bin, n in pairs(bins) do
		all = all + n
		if Around(bin) > most then best, most = bin, Around(bin) end
	end
	if not best then return nil end
	-- (strangers' hits come any time: another one has to stand out of them)
	local second
	local need = max(4, most * 0.12, 3 * 3 * (all - most) / (BLOW_MOST / BLOW_BIN))
	for bin in pairs(bins) do
		if abs(bin - best) >= BLOW_APART and Around(bin) >= need then second, need = bin, Around(bin) end
	end
	local list = {}
	for _, at in ipairs({ best, second }) do
		local sum, weight = 0, 0
		for bin = at - 1, at + 1 do
			local n = bins[bin] or 0
			sum, weight = sum + n * (bin + 0.5) * BLOW_BIN, weight + n
		end
		list[#list + 1] = sum / weight
	end
	table.sort(list)
	return list
end

function E:LearnBlow(hand, delay)
	local bins = self.blows[hand]
	local bin = floor(delay / BLOW_BIN)
	bins[bin] = (bins[bin] or 0) + 1
end

function E:FadeBlows(hand)
	local bins = self.blows[hand]
	for bin, n in pairs(bins) do bins[bin] = n > 0.05 and n * 0.97 or nil end
end

-- Whether hardly anybody else strikes what you see: fewer than three blows of others in ten seconds
function E:Alone(now) return not self.strange[3] or now - self.strange[3] > 10 end

function E:MatchBlow(line, now)
	local delays = self:BlowDelays(line.hand)
	-- (known: wait till it's due; not known: the first that comes)
	for _, usual in ipairs(delays or { false }) do
		if usual and now < line.at + usual + BLOW_NEAR then return end
		local best, off
		local count = 0
		for _, hit in ipairs(self.hits) do
			local delay = hit.at - line.at
			if delay >= 0 and delay <= BLOW_MOST and CanBe(line, hit) then
				local d = usual and abs(delay - usual) or delay
				local other = line.likely and hit.unit ~= line.likely
				if usual and d <= BLOW_NEAR or not usual and not other then
					count = count + 1
					-- (one on whom your pet is after comes first)
					if other then d = d + BLOW_NEAR end
					if not hit.taken and (not off or d < off) then best, off = hit, d end
				end
			end
		end
		if best then return self:Give(line, best, nil, usual and count == 1 and #delays == 1) end
	end
	-- One that takes another time than usual: with nobody else striking around, the only blow there is
	if delays and self:Alone(now) then
		local only, others
		for _, hit in ipairs(self.hits) do
			local delay = hit.at - line.at
			if delay >= 0 and delay <= BLOW_MOST and not hit.taken and hit.school == 1 and CanBe(line, hit) then
				if only then others = true end
				only = hit
			end
		end
		-- (a moment for the line it may belong to)
		if only and not others and now - only.at > 2 * BLOW_NEAR then return self:Give(line, only) end
	end
	if now - line.at > (delays and not self:Alone(now) and delays[#delays] + BLOW_NEAR or BLOW_MOST + 3 * BLOW_NEAR) then
		line.done = true
		if line.metered then self:Resolve(line) end
	end
end

-- How many hits more than lines of yours each frame has: with none, the frame's hits are all yours
local crowds = {}
function E:Crowd(now)
	for at in pairs(crowds) do crowds[at] = nil end
	for _, hit in ipairs(self.hits) do
		if hit.kind == "damage" and not hit.past then crowds[hit.at] = (crowds[hit.at] or 0) + 1
		else crowds[hit.at] = crowds[hit.at] or 0 end
	end
	for _, line in ipairs(self.lines) do
		if line.category == "damage" and not line.blow and crowds[line.at] then crowds[line.at] = crowds[line.at] - 1 end
	end
	return crowds
end

local pairsOf = {}
function E:MatchFrame(now)
	-- Every line with every hit it can be
	local n = 0
	local crowd = self:Crowd(now)
	for _, line in ipairs(self.lines) do
		if not line.done and not line.blow and line.at < now then
			local waiting = now - line.at <= LATE
			line.waiting = waiting
			for _, hit in ipairs(self.hits) do
				local delay = hit.at - line.at
				-- (a hit from another frame only once no more can come)
				if not hit.taken and hit.at < now and (delay == 0 or not waiting and (delay >= -EARLY and delay <= line.late or hit.at == line.hitch
					or hit.at == line.prior and TOGETHER[line.kind]))
					and CanBe(line, hit) then
					n = n + 1
					local p = pairsOf[n] or {}
					pairsOf[n] = p
					p.line, p.hit, p.near, p.given = line, hit, delay == 0 and 5 or 2 - abs(delay) * 10, nil
				end
			end
		end
	end
	-- The best pair first. Each match may use a cast up, or tell whom it went to: the rest are weighed again
	local given = 0
	while n > 0 do
		local best
		for i = 1, n do
			local p = pairsOf[i]
			if not p.line.done and not p.hit.taken then
				if p.given ~= given then
					local live, fit = self:Name(PLAIN[p.line.kind] or p.line.kind, p.hit)
					p.beside = Beside(p.line, p.hit, live)
					p.live, p.fit, p.score, p.given = live, fit, fit + p.near + p.beside, given
				end
				-- (a hit nothing explains, while a better one may still come: later)
				-- (and one that isn't in its line's frame has to be of something you did, and a late one a missile)
				local fine, apart = true, p.hit.at - p.line.at
				if apart ~= 0 and (p.line.kind == "direct" or p.line.kind == "directMiss") then
					fine = p.live and (apart <= LATE or p.live.spell.speed > 0)
				elseif apart ~= 0 and TOGETHER[p.line.kind] and p.hit.at ~= p.line.hitch then
					fine = p.live and p.fit >= 6   -- (on its beat)
				end
				if fine and (p.live or p.beside == RIGHT_SIDE or not p.line.waiting or p.line.category == "heal") and (not best or p.score > best.score) then
					best = p
				end
			end
		end
		if not best then break end
		self:Give(best.line, best.hit, best.live, best.beside == RIGHT_SIDE or best.near == 5 and crowd[best.hit.at] <= 0)
		given = given + 1
	end
	for i = 1, n do
		local p = pairsOf[i]
		p.line, p.hit, p.live = nil, nil, nil
	end
end

local function Sweep(list, keep, dropped)
	local n = 0
	for i = 1, #list do
		local item = list[i]
		list[i] = nil
		if keep(item) then
			n = n + 1
			list[n] = item
		elseif dropped then
			dropped(item)
		end
	end
end

-- A line whose hit never came
local function Lost(line)
	if line.metered and not line.done then
		line.done = true
		E:Resolve(line)
	end
end

-- A hit nobody of yours made: E.Drop(hit), if there is one, hears of it
local function Dropped(hit)
	if not hit.taken and not hit.past and hit.kind == "damage" and hit.school == 1 then
		table.insert(E.strange, 1, hit.at)
		E.strange[4] = nil
	end
	if not hit.taken and not hit.past and E.Drop then E.Drop(hit) end
end

-- Nothing left to put together
function E:Idle() return not self.lines[1] and not self.hits[1] and not self.unmeasured[1] end

-- Called each frame, with that frame's time: what came before it is put together
function E:Update(now)
	self:Moment(now)
	if not self.lines[1] then
		if self.hits[1] then
			Sweep(self.hits, function(hit) return not hit.taken and now - hit.at < EARLY end, Dropped)
		end
		return
	end
	self:MatchFrame(now)
	local blow
	for _, line in ipairs(self.lines) do
		if line.blow and not line.done then
			blow = true
			self:MatchBlow(line, now)
		end
	end
	Sweep(self.lines, function(line)
		if line.blow then
			return now - line.at <= BLOW_MOST + 4 * BLOW_NEAR   -- (matched or not: Hit learns from it)
		end
		return not line.done and now - line.at <= line.late
	end, Lost)
	local since = now - LATE
	for _, line in ipairs(self.lines) do
		local prior = TOGETHER[line.kind] and line.prior or line.hitch
		if prior and not line.done and not line.blow and now - prior < 1 then since = min(since, prior - 0.001) end
	end
	Sweep(self.hits, function(hit)
		return not hit.taken and (hit.at > since or blow and hit.kind ~= "heal" and now - hit.at < HIT_KEEP)
	end, Dropped)
	if #self.live > 0 then Sweep(self.live, function(live) return now <= live.ends end) end
end
