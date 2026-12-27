-- Only in the working copy (the packager leaves this file out, see .pkgmeta and the .toc): by itself, all the time,
-- it keeps what you cast and when, what the game told, and what became of it on the screen. No amounts and no names:
-- the game hides the first, and the second are nobody's business. Saved as you log out or /reload;
-- tools/read_log.py tells it as a story.
--
--   P press: spell, unit or "-", how the target was told      F it failed, was broken off, or an error text
--   C cast: spell, unit                                       W a swing of yours
--   H hit: unit, action, crit, school, hostile; I on you      A the same hit under another token: token, action
--   L line of the log: its kind                               S yours: kind, spell, cast, unit
--   X somebody else's: kind, unit                             T text: area, new or change, spell, hits, crits
--   Z what the text looks like a moment later: area, seen, alpha, width, way gone, height
--   Y as a blow's line comes: your pet's target ("none": no pet), your own
--   M the damage meter changed    G the group, the place, the fight    V version and settings    N your mark
local ADDON, ns = ...
local MOST = 60000   -- the latest so many (some ten minutes of a raid, hours alone)
local secret = _G.issecretvalue or function() return false end

local log
local function Write(what, at, ...)
	if not log then return end
	local parts = { what, secret(at) and "?" or ("%.3f"):format(at) }
	for i = 1, select("#", ...) do
		local value = select(i, ...)
		-- (a hidden value mustn't get into what is saved)
		if secret(value) then parts[i + 2] = "?" else parts[i + 2] = tostring(value) end
	end
	log[log.next] = table.concat(parts, "\t")
	log.next = log.next % MOST + 1
end
ns.Record = Write

-- /dct record (and the menu's entry) sets a mark here: it is recorded anyway
function ns.ToggleRecord()
	Write("N", GetTime(), "mark")
	ns.Say("this copy records by itself. A mark is set; /reload saves the record.")
end

local function Settings()
	local db, list = ns.db, {}
	for key, value in pairs(db) do
		if type(value) ~= "table" then list[#list + 1] = key .. "=" .. tostring(value) end
	end
	list[#list + 1] = "healLeast(own)=" .. ns.char.healLeast
	table.sort(list)
	Write("V", GetTime(), "settings", table.concat(list, " "))
end

local function State()
	local F = ns.LogFilter
	Write("V", GetTime(), "filter", F.own and "own" or "other", F.name)
	Write("V", GetTime(), "works", ns.Hidden:Report(), ns.Meter:Report())
	Write("V", GetTime(), "widths", table.concat(ns.Hidden.widths or {}, ", "))
	local _, factor = ns.Display:IconSize("|TInterface\\Icons\\INV_Sword_04:%d:%d|t", "outgoing", false, 20)
	Write("V", GetTime(), "icons", ("%.3f"):format(factor), ns.Display:Size("outgoing"))
	Settings()
end

-- What is on the screen right after a text was written: whether it can be seen at all
local add, change = ns.Display.Add, ns.Display.Change
local function Seen(text)
	if text.checking then return end
	text.checking = true
	C_Timer.After(.1, function()
		text.checking = nil
		if text.gone then return Write("Z", GetTime(), text.area, "gone") end
		local fs = text.fs
		local function Ask(method)
			local ok, value = pcall(function() return fs[method](fs) end)
			if not ok then return "error" end
			return value
		end
		Write("Z", GetTime(), text.area, Ask("IsVisible"), Ask("GetAlpha"), Ask("GetStringWidth"), math.floor(text.y + .5), Ask("GetStringHeight"))
	end)
end
function ns.Display:Add(...)
	local text = add(self, ...)
	Seen(text)
	return text
end
function ns.Display:Change(text, ...)
	change(self, text, ...)
	if not text.gone then Seen(text) end
end

local function Place(what)
	local _, kind, _, _, _, _, _, map = GetInstanceInfo()
	Write("G", GetTime(), what, kind, map, IsInRaid() and "raid" or "party", GetNumGroupMembers(), InCombatLockdown() and "fight" or "peace")
end

-- Once, for the settings saved by this copy's first days (addTicks is from then): what the player had in
-- BattleText Forever. The look is in DEFAULTS as it is; only these were saved as something else.
local function Mine()
	local db = ns.db
	if db.addTicks ~= nil then
		db.addTicks, db.crit = nil, nil
		db.short, db.healLeast = true, 40
	end
	-- (the limit was one for all characters at first; it was meant for the druid)
	local _, class = UnitClass("player")
	if db.healLeast and class == "DRUID" then ns.char.healLeast, db.healLeast = db.healLeast, nil end
end

local frame = CreateFrame("Frame")
local handlers = {
	ADDON_LOADED = function(name)
		if name ~= ADDON then return end
		dCombatTextLog = type(dCombatTextLog) == "table" and dCombatTextLog or {}
		log = dCombatTextLog
		log.next = tonumber(log.next) or 1
		Write("V", GetTime(), "start", C_AddOns.GetAddOnMetadata(ADDON, "Version"), date and date("%Y-%m-%d %H:%M:%S"), GetLocale())
	end,
	PLAYER_LOGIN = function()
		Mine()
		C_Timer.After(12, State)
	end,
	PLAYER_LOGOUT = function() State() end,
	PLAYER_ENTERING_WORLD = function() Place("enter") end,
	GROUP_ROSTER_UPDATE = function() Place("group") end,
	PLAYER_REGEN_DISABLED = function()
		Place("fight")
		Settings()
	end,
	PLAYER_REGEN_ENABLED = function() Place("peace") end,
	UNIT_SPELLCAST_START = function(_, _, spell) Write("F", GetTime(), "started", spell) end,
	UNIT_SPELLCAST_CHANNEL_START = function(_, _, spell) Write("F", GetTime(), "channel", spell) end,
	UNIT_SPELLCAST_FAILED = function(_, _, spell) Write("F", GetTime(), "failed", spell) end,
	UNIT_SPELLCAST_INTERRUPTED = function(_, _, spell) Write("F", GetTime(), "interrupted", spell) end,
	UI_ERROR_MESSAGE = function(_, text) Write("F", GetTime(), "error", text) end,
}
frame:SetScript("OnEvent", function(_, event, ...) handlers[event](...) end)
for event in pairs(handlers) do
	if event:find("^UNIT_") then pcall(frame.RegisterUnitEvent, frame, event, "player")
	else pcall(frame.RegisterEvent, frame, event) end
end
