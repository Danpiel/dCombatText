-- The Combat Log's filter that tells what kind of event each line is by its colour.
--
-- An addon may read the colour of a combat log line (COMBAT_LOG_MESSAGE), not its text. The colours are those of
-- the log's filter, and the filters are a saved table of the game's own Combat Log: Blizzard_CombatLog_Filters.
-- As you log out, a filter of your own events with a colour for each kind goes into that table, and the game loads
-- it at the next login. Changing the table while you play would taint the log, so nothing else touches it.
local ADDON, ns = ...
local F = {}
ns.LogFilter = F

local KINDS = {
	SPELL_DAMAGE = "direct", SPELL_PERIODIC_DAMAGE = "tick", SWING_DAMAGE = "swing", RANGE_DAMAGE = "shot",
	DAMAGE_SHIELD = "shield", SPELL_HEAL = "heal", SPELL_PERIODIC_HEAL = "hot",
	SPELL_MISSED = "directMiss", SPELL_PERIODIC_MISSED = "tickMiss", SWING_MISSED = "swingMiss",
	RANGE_MISSED = "shotMiss", DAMAGE_SHIELD_MISSED = "shieldMiss",
	SPELL_INTERRUPT = "interrupt", SPELL_DISPEL = "dispel", SPELL_STOLEN = "dispel", PARTY_KILL = "kill",
}
-- (the log colours a miss by how it missed: SPELL_MISSED_DODGE)
local MISSES = { "ABSORB", "BLOCK", "DEFLECT", "DODGE", "EVADE", "IMMUNE", "MISS", "PARRY", "REFLECT", "RESIST" }
local COLORS = {
	direct = { 1, .82, .30 }, tick = { .90, .62, .36 }, swing = { .94, .94, .92 }, shot = { .86, .84, .70 },
	shield = { .80, .70, .50 }, heal = { .36, .94, .46 }, hot = { .48, .80, .50 },
	directMiss = { .66, .62, .50 }, tickMiss = { .60, .54, .46 }, swingMiss = { .62, .62, .62 },
	shotMiss = { .58, .57, .50 }, shieldMiss = { .55, .50, .42 },
	interrupt = { .40, .80, 1 }, dispel = { .62, .72, 1 }, kill = { 1, .40, .34 },
}
local HEALS = { heal = true, hot = true }
local NOT_HITS = { interrupt = true, dispel = true, kill = true }

local floor = math.floor
local function Key(r, g, b)
	return floor(r * 255 + .5) * 65536 + floor(g * 255 + .5) * 256 + floor(b * 255 + .5)
end

-- (0.1.0 was called dBattleText, and so was its filter: the colours are the same)
local function Ours(filter) return filter.name == ADDON or filter.name == "dBattleText" end

local function Saved()
	local saved = _G.Blizzard_CombatLog_Filters
	if type(saved) == "table" and type(saved.filters) == "table" then return saved end
end

local function Copy(value)
	if type(value) ~= "table" then return value end
	local copy = {}
	for k, v in pairs(value) do copy[k] = Copy(v) end
	return copy
end

---------------------------------------------------------------------------
-- Reading: which colour is which kind
---------------------------------------------------------------------------
local palette
local seen = {}   -- [colour of a line] = its kind, or false
F.own = false   -- the log runs our filter

-- Whose events a filter lets through: true if only yours (or your pet's)
local function OnlyMine(filter)
	local mine, pet = _G.COMBATLOG_FILTER_MINE, _G.COMBATLOG_FILTER_MY_PET
	local found
	for _, part in ipairs(filter.filters or {}) do
		local source, any = part.sourceFlags, false
		for flag, on in pairs(source or {}) do
			if on then
				any = true
				if flag ~= mine and flag ~= pet then return false end
			end
		end
		if any then found = true
		elseif not source then
			-- (what others do to you)
			for _, on in pairs(part.destFlags or {}) do if on then return false end end
		end
	end
	return found
end

local function Together(a, b)
	if a == b or not a then return b end
	if NOT_HITS[a] or NOT_HITS[b] then return NOT_HITS[a] and b or a end
	local miss = a:find("Miss") or b:find("Miss") or a == "any" or b == "any"
	local healA, healB = HEALS[a] or a == "healing", HEALS[b] or b == "healing"
	if miss or (healA and true) ~= (healB and true) then return "any" end
	return healA and "healing" or "damage"
end

-- Reads the filter the log has now. Another one than ours tells less: often only that something was yours
function F:Read()
	palette, self.own, self.name = {}, false, nil
	wipe(seen)
	local saved = Saved()
	local filter = saved and saved.filters[tonumber(saved.currentFilter) or 1]
	if type(filter) ~= "table" or type(filter.settings) ~= "table" or type(filter.colors) ~= "table" then return end
	self.name = filter.name
	self.own = Ours(filter)
	if not filter.settings.lineColoring then return end
	local byEvent = filter.settings.lineColorPriority == 3
	if byEvent and not OnlyMine(filter) then return end
	if not byEvent and filter.settings.lineColorPriority == 2 then return end
	local first = filter.filters and filter.filters[1]
	local events = first and first.eventList or {}
	local units = filter.colors.unitColoring or {}
	local mine = units[_G.COMBATLOG_FILTER_MINE or 0]
	for event, kind in pairs(KINDS) do
		local names = { event }
		if event:find("_MISSED$") then for _, how in ipairs(MISSES) do names[#names + 1] = event .. "_" .. how end end
		for _, name in ipairs(events[event] == true and names or {}) do
			local color = not byEvent and mine or (filter.colors.eventColoring or {})[name] or { r = .5, g = .5, b = .5 }
			if type(color) == "table" and color.r then
				local by = filter.settings.lineHighlighting and (filter.colors.highlightedEvents or {})[name] and 1.5 or 1
				local key = Key(math.min(color.r * by, 1), math.min(color.g * by, 1), math.min(color.b * by, 1))
				palette[key] = Together(palette[key], kind)
			end
		end
	end
	if not byEvent then
		-- (others' lines in the same colour as yours: then the colour says nothing)
		for flag, color in pairs(units) do
			if flag ~= _G.COMBATLOG_FILTER_MINE and flag ~= _G.COMBATLOG_FILTER_MY_PET and mine
				and type(color) == "table" and Key(color.r, color.g, color.b) == Key(mine.r, mine.g, mine.b) then
				palette = {}
				return
			end
		end
	end
end

-- (a colour may come back a shade off)
local function Find(key)
	if palette[key] then return palette[key] end
	local r, g, b = floor(key / 65536), floor(key / 256) % 256, key % 256
	for other, kind in pairs(palette) do
		if math.abs(floor(other / 65536) - r) <= 2 and math.abs(floor(other / 256) % 256 - g) <= 2
			and math.abs(other % 256 - b) <= 2 then
			return kind
		end
	end
end

-- The kind of the event a line in this colour is of, nil when the colour says nothing
local readAt = -10
function F:Kind(r, g, b)
	if not palette then self:Read() end
	local key = Key(r, g, b)
	if seen[key] == nil then seen[key] = Find(key) or false end
	if not seen[key] and GetTime() - readAt > 2 then
		-- (another filter may have been picked in the log's window)
		readAt = GetTime()
		self:Read()
		seen[key] = Find(key) or false
	end
	return seen[key] or nil
end

---------------------------------------------------------------------------
-- Writing, as you log out
---------------------------------------------------------------------------
local function Make(saved)
	local like = saved.filters[1] or {}
	local settings = Copy(_G.COMBATLOG_DEFAULT_SETTINGS or like.settings or {})
	settings.lineColoring, settings.lineColorPriority, settings.lineHighlighting = true, 3, false
	local colors = Copy(_G.COMBATLOG_DEFAULT_COLORS or like.colors or {})
	colors.eventColoring, colors.highlightedEvents = {}, {}
	local events = {}
	for event, kind in pairs(KINDS) do
		events[event] = true
		local c = COLORS[kind]
		colors.eventColoring[event] = { r = c[1], g = c[2], b = c[3], a = 1 }
		if event:find("_MISSED$") then
			for _, how in ipairs(MISSES) do
				colors.eventColoring[event .. "_" .. how] = { r = c[1], g = c[2], b = c[3], a = 1 }
			end
		end
	end
	local source = {}
	if _G.COMBATLOG_FILTER_MINE then source[_G.COMBATLOG_FILTER_MINE] = true end
	if _G.COMBATLOG_FILTER_MY_PET then source[_G.COMBATLOG_FILTER_MY_PET] = true end
	return {
		name = ADDON, hasQuickButton = true, quickButtonName = ADDON,
		quickButtonDisplay = { solo = true, party = true, raid = true },
		tooltip = ns.L["Your own hits and heals, a colour for each kind: dCombatText reads the colours."],
		settings = settings, colors = colors,
		filters = { { eventList = events, sourceFlags = source } },
	}
end

-- Our filter in the saved table and in use, or (on = false) out of it and the one before it in use again
function F:Save(db, on)
	local saved = Saved()
	if not saved or not (_G.COMBATLOG_FILTER_MINE or not on) then return end
	local current = tonumber(saved.currentFilter) or 1
	local now = saved.filters[current]
	if now and not Ours(now) then db.filterBefore = now.name end
	for i = #saved.filters, 1, -1 do
		if Ours(saved.filters[i]) then
			table.remove(saved.filters, i)
			if current > i then current = current - 1 end
		end
	end
	if on then
		saved.filters[#saved.filters + 1] = Make(saved)
		saved.currentFilter = #saved.filters
		return
	end
	if now and Ours(now) then
		current = 1
		for i, filter in ipairs(saved.filters) do if filter.name == db.filterBefore then current = i end end
	end
	saved.currentFilter = current
end

-- The game stops telling the lines while the Combat Log is out of sight
function F:KeepOn()
	local log = _G.C_CombatLog
	if log and log.SetFilteredEventsEnabled then pcall(log.SetFilteredEventsEnabled, true) end
end
