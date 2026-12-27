-- What each hit looks like, the settings, and the game's own numbers.
local ADDON, ns = ...
local L, D, E, F, H, M = ns.L, ns.Display, ns.Engine, ns.LogFilter, ns.Hidden, ns.Meter

local DEFAULTS = {
	enabled = true,
	outDamage = true, outHeals = true, ticks = true, hots = true,
	inDamage = true, inHeals = true,
	combat = true, combatText = false, interrupts = true, kills = false,
	damageIcons = true, healIcons = true, cropIcons = false, names = false, schools = true, schoolNames = true, short = true,
	-- (seconds and amount: MSBT's own values)
	merge = .3, hotMerge = 3, tickMerge = 1,
	characters = {},   -- [GUID] = what each has of its own: CHARACTER
	meter = {}, exact = true,
	minimap = { hide = false, minimapPos = 235 },
	hideGame = true,
	-- (the letters: "" is the game's font; an outline is one of the game's font flags, or SHADOW)
	font = "", outline = "OUTLINE", size = 20,
	critFont = "", critOutline = "OUTLINE", critSize = 125, critHold = true, critAbove = false,
	time = 3, height = 240,
	-- Where each kind shows, and the look of each area (x and y: its middle from the screen's; size and alpha in %)
	to = { outDamage = "outgoing", outHeals = "outgoing", inDamage = "incoming", inHeals = "incoming" },
	outgoing = { x = 305, y = 20, style = "scroll", up = false, curved = false, align = "LEFT", iconAfter = false, size = 100, alpha = 100 },
	incoming = { x = -305, y = 20, style = "scroll", up = false, curved = false, align = "RIGHT", iconAfter = true, size = 100, alpha = 100 },
	healing = { x = 0, y = -190, style = "scroll", up = false, curved = false, align = "CENTER", iconAfter = false, size = 100, alpha = 100 },
	notices = { x = 0, y = 170, style = "scroll", up = false, curved = false, align = "CENTER", iconAfter = false, size = 100, alpha = 100 },
}
ns.DEFAULTS = DEFAULTS
-- (a limit that suits one of level 60 would hide every heal of one of level 20)
local CHARACTER = { healLeast = 0 }

local function Fill(db, defaults)
	for key, value in pairs(defaults) do
		if type(value) == "table" then
			if type(db[key]) ~= "table" then db[key] = {} end
			Fill(db[key], value)
		elseif type(db[key]) ~= type(value) then
			db[key] = value
		end
	end
end

---------------------------------------------------------------------------
-- How a hit looks
---------------------------------------------------------------------------
local WHITE, HEAL, HOT, HURT, GREY = { 1, .96, .86 }, { .36, 1, .46 }, { .55, .88, .55 }, { 1, .30, .26 }, { .78, .78, .78 }
local SCHOOLS = {
	{ 2, { 1, .88, .45 } }, { 4, { 1, .52, .20 } }, { 8, { .55, .90, .30 } }, { 16, { .50, .82, 1 } },
	{ 32, { .72, .54, 1 } }, { 64, { 1, .54, .96 } },
}
local function SchoolColor(school, plain)
	if ns.db.schools and type(school) == "number" then
		for _, entry in ipairs(SCHOOLS) do
			if math.floor(school / entry[1]) % 2 == 1 then return entry[2] end
		end
	end
	return plain
end
-- "Shadow", for a hit on you that is no plain blow; the game's own words
local SCHOOL_NAMES = { [2] = "HOLY", [4] = "FIRE", [8] = "NATURE", [16] = "FROST", [32] = "SHADOW", [64] = "ARCANE" }
local function SchoolName(hit)
	local name = ns.db.schoolNames and hit.action == "WOUND" and type(hit.school) == "number" and SCHOOL_NAMES[hit.school]
	local text = name and _G["STRING_SCHOOL_" .. name]
	return type(text) == "string" and text or nil
end

-- (the amount is hidden: only the game's own functions can make a text of it)
-- Short: 12.3k from ten thousand on, 1.2m from a million; what is less stays as it is
local SHORT = { breakpointData = {
	{ breakpoint = 1000000, abbreviation = "m", significandDivisor = 100000, fractionDivisor = 10, abbreviationIsGlobal = false },
	{ breakpoint = 10000, abbreviation = "k", significandDivisor = 100, fractionDivisor = 10, abbreviationIsGlobal = false },
} }
-- (tried on open numbers first: the whole number is better than a wrong one)
local shortens
local function Shortens()
	if shortens == nil then
		local ok, right = pcall(function()
			return AbbreviateNumbers(9999, SHORT) == "9999" and AbbreviateNumbers(12345, SHORT):find("^12.3k$") ~= nil
		end)
		shortens = ok and right
	end
	return shortens
end
local function Number(amount)
	local ok, text
	if ns.db.short and Shortens() then
		ok, text = pcall(AbbreviateNumbers, amount, SHORT)
		if ok and type(text) == "string" then return text end
	end
	ok, text = pcall(BreakUpLargeNumbers, amount)
	if ok then return text end
	return amount
end

local PARTLY = { ABSORB = true, BLOCK = true, RESIST = true }
local function Word(action) return _G[action] or action end

-- What a line says of its amount: "+", "1234", or "-120 ", "Absorb", or "Dodge"
local function Amount(line)
	if not line.counted then return "", "", Word(line.action) end
	local util = C_StringUtil
	if PARTLY[line.flag] and util and util.TruncateWhenZero and util.WrapString then
		-- (nothing but the word when all of it was absorbed)
		local ok, text = pcall(function()
			return util.WrapString(util.TruncateWhenZero(line.total), line.sign, " ")
		end)
		if ok then return "", text, Word(line.flag) end
	end
	return line.sign, Number(line.total), ""
end

local textures, spellNames = {}, {}
local function Look(spell)
	if not spell then return nil end
	if textures[spell] == nil then
		textures[spell] = C_Spell.GetSpellTexture(spell) or false
		spellNames[spell] = C_Spell.GetSpellName(spell) or false
	end
	return textures[spell], spellNames[spell]
end
-- (a blow or a shot has the weapon's icon: slots 16 and 18)
local BLOWS = { swing = { 16, "Interface\\Icons\\INV_Sword_04" }, shot = { 18, "Interface\\Icons\\INV_Weapon_Bow_07" } }

local PROBE_ICON = "|TInterface\\Icons\\INV_Sword_04:%d:%d|t"   -- (any icon: to see how big the game draws one)
local ICON, CROPPED = "|T%s:%d:%d|t", "|T%s:%d:%d:0:0:64:64:5:59:5:59|t"
-- A heal of no known spell (somebody else's on you: the game doesn't tell of what): the healer's green cross
local HEALER, CROSS = "roleicon-tiny-healer", "|A:roleicon-tiny-healer:%d:%d|a"
local function HasCross()
	local ok, info = pcall(function() return C_Texture.GetAtlasInfo(HEALER) end)
	return ok and type(info) == "table"
end
local PARTS = "%s%s%s%s%s%s"

-- Draws a line, or draws it anew with what has been added
local function Write(line)
	local db = ns.db
	-- (a number that goes on growing is no crit: its count tells of them)
	local crit = line.crits > 0 and line.crits == line.hits and not line.grows
	-- (the icon is as big for a crit as for any hit: only the number grows)
	local size, icon = D:Size(line.area), db.cropIcons and CROPPED or ICON
	local inline = D:IconSize(PROBE_ICON, line.area, crit, size)
	local icons = ""
	for i = 1, math.min(#line.textures, 3) do
		local texture = line.textures[i]
		icons = icons .. (texture == HEALER and CROSS:format(inline, inline) or icon:format(texture, inline, inline))
	end
	local before = icons ~= "" and icons .. " " or ""
	local after, count = line.name and " " .. line.name or "", ""
	if db[line.area].iconAfter then
		before = line.name and line.name .. " " or ""
		after = icons ~= "" and " " .. icons or ""
	end
	if line.hits > 1 then
		count = " |cFFB0B0B0" .. (line.crits > 0 and not crit and L["(%d, crit %d)"] or "(%d)"):format(line.hits, line.crits) .. "|r"
	end
	if line.school then count = " " .. line.school .. count end
	local sign, amount, word = Amount(line)
	-- (a growing number that others have pushed out comes back with its next tick)
	if line.grows and line.text and line.text.gone then line.text = nil end
	if ns.Record then ns.Record("T", GetTime(), line.area, line.text and "change" or "new", line.what or "-", line.hits, line.crits) end
	local function Show(...)
		if line.text then return D:Change(line.text, crit, ...) end
		line.text = D:Add(line.area, crit, line.color, ...)
		line.text.hold = line.grows
	end
	-- (what you drain always shows: it is what the spell is for, and its ticks are small)
	local least = ns.char.healLeast
	if line.heal and least > 0 and not line.drained then
		-- An empty text, and then nothing around it either, for one below the limit. The digits a greater one
		-- gives go where no one sees them: into the address of a link
		local enough = H:AtLeast(line.total, least)
		if type(enough) == "string" then
			local all = string.format("|h" .. PARTS .. "|h", before, sign, amount, word, count, after)
			return Show("%s", C_StringUtil.WrapString(enough, "|Hdcombattext:", all))
		end
	end
	Show(PARTS, before, sign, amount, word, count, after)
end

-- Lines that hits of their kind can still join
local open = {}

-- The icons and names of what a hit is of: of several spells, if the damage meter had them together
local function Faces(hit, kind, spell)
	local icons, names = {}, {}
	for _, one in ipairs(hit.spells or { { kind = kind, spell = spell } }) do
		local texture, name = Look(one.spell)
		local blow = not texture and BLOWS[one.kind]
		if blow then texture = GetInventoryItemTexture("player", blow[1]) or blow[2] end
		if texture then icons[#icons + 1] = texture end
		if name then names[#names + 1] = name end
	end
	return icons, names[1] and table.concat(names, " + ", 1, math.min(#names, 3))
end

-- (to: outDamage, outHeals, inDamage or inHeals, whose area the settings tell)
local function Line(key, to, hit, kind, spell, color, sign, grows)
	local db = ns.db
	local area = D.shown[db.to[to]] and db.to[to] or DEFAULTS.to[to]
	local heal = hit.kind == "heal"
	local icons, name = Faces(hit, kind, spell)
	if heal and not icons[1] and HasCross() then icons[1] = HEALER end
	if heal and not db.healIcons or not heal and not db.damageIcons then icons = {} end
	local line = {
		at = GetTime(), to = to, area = area, color = color, sign = sign, heal = heal, action = hit.action, flag = hit.flag,
		counted = hit.action == "WOUND" or hit.action == "HEAL", total = hit.amount,
		textures = icons, name = db.names and name or nil,
		hits = hit.hits or 1, crits = hit.crits or hit.flag == "CRITICAL" and 1 or 0,
		what = spell or kind, grows = grows, drained = hit.drained, school = to == "inDamage" and SchoolName(hit) or nil,
	}
	if key then open[key] = line end
	Write(line)
	return line
end

local function Count(line, hit)
	line.hits = line.hits + (hit.hits or 1)
	line.crits = line.crits + (hit.crits or hit.flag == "CRITICAL" and 1 or 0)
	-- ("Absorb" stays only if it is true of them all)
	if line.flag ~= hit.flag then line.flag = nil end
end

-- One more hit for a line. false: it needs a line of its own
local function Join(line, hit, ...)
	if not line.counted then
		Count(line, hit)
		Write(line)
		return true
	end
	if not H:CanAdd(line.total, hit.amount) then return false end
	if not line.sum then
		line.waiting = {}
		line.sum = H:Sum(line.total, function(sum, ok)
			-- (the number and the count change together)
			local waiting = line.waiting
			line.waiting = {}
			if ok then line.total = sum.total end
			for _, one in ipairs(waiting) do
				if ok then Count(line, one.hit) else Line(nil, line.to, one.hit, unpack(one, 1, 4)) end
			end
			if ok then Write(line) end
		end)
	end
	-- (the hit's own table is used again for the next one)
	local copy = { kind = hit.kind, action = hit.action, flag = hit.flag, amount = hit.amount, school = hit.school, unit = hit.unit,
		hits = hit.hits, crits = hit.crits, spells = hit.spells }
	local waiting = line.waiting
	waiting[#waiting + 1] = { hit = copy, ... }
	if H:Add(line.sum, hit.amount) then return true end
	waiting[#waiting] = nil
	return false
end

-- Ticks of healing are numbers that grow, for with ten of them going each tick by itself would fill the screen:
--   of a heal on many (Wild Growth, Tranquility) one for each cast,
--   of any other one for each spell, on whomever, for so many seconds (hotMerge); then the next one begins.
-- How long it stays after a tick, how long it is added to, and what it is known by; nil: each tick for itself
local GROW_MOST = 15   -- (a totem's go on for minutes: a new number that often)
local function Grows(to, kind, spell, cast, at)
	local within = ns.db.hotMerge
	if kind ~= "hot" or within <= 0 then return end
	for _, part in ipairs(cast and at and E:Spell(cast) or {}) do
		if part.hot and part.area and part.period > 0 then
			return part.period + 1.1, GROW_MOST, table.concat({ to, "cast", cast, at }, ":")
		end
	end
	local _, name = Look(spell)
	-- (a bit less: what ticks each 3 seconds is in each number once, not now once and now twice)
	return 1.5, math.max(within - .2, within / 2), to .. ":spell:" .. (name or "")
end

local OVER = { tick = true, hot = true }
local growing = {}
local function Put(to, hit, kind, spell, color, sign, cast, at)
	local stays, grows, id = Grows(to, kind, spell, cast, at)
	if stays then
		local now = GetTime()
		for k, line in pairs(growing) do
			if now - line.at > line.till then growing[k] = nil end
		end
		if growing[id] and Join(growing[id], hit, kind, spell, color, sign) then return end
		local line = Line(nil, to, hit, kind, spell, color, sign, stays)
		line.till = grows
		growing[id] = line
		return
	end
	-- (ticks of damage may take longer: a spell on several, a fire on the ground)
	local within = kind == "tick" and math.max(ns.db.merge, ns.db.tickMerge) or ns.db.merge
	if within <= 0 then return Line(nil, to, hit, kind, spell, color, sign) end
	-- The same spell, on whomever; what has no name only on the same one
	local now = GetTime()
	local _, name = Look(spell)
	if hit.spells then _, name = Faces(hit, kind, spell) end
	local counted = hit.action == "WOUND" or hit.action == "HEAL"
	local key = table.concat({ to, hit.kind == "heal" and "heal" or "hit", counted and "" or hit.action, OVER[kind] and "over" or "",
		name or kind or "", name and "" or hit.unit or "", name and "" or tostring(hit.school) }, ":")
	for k, line in pairs(open) do
		if now - line.at > line.within or line.text.gone then open[k] = nil end
	end
	if open[key] and Join(open[key], hit, kind, spell, color, sign) then return end
	Line(key, to, hit, kind, spell, color, sign).within = within
end

local HEALS = { heal = true, hot = true }
-- One of yours
function E.Show(hit, kind, spell, cast, at)
	if ns.Record then ns.Record("S", GetTime(), kind, spell or 0, cast or 0, hit.unit) end
	local db = ns.db
	if hit.kind == "heal" then
		if kind ~= "hot" and HEALS[kind] == nil then kind = "heal" end
		if kind == "hot" and not db.hots then return end
		hit.drained = hit.unit == E.me and cast and E:Drains(cast) or nil
		local color = kind == "hot" and HOT or HEAL
		if hit.unit == E.me then
			-- (on yourself: once, among what is done to you)
			if db.inHeals then Put("inHeals", hit, kind, spell, color, "+", cast, at) end
		elseif db.outHeals then
			Put("outHeals", hit, kind, spell, color, "+", cast, at)
		end
		return
	end
	if not db.outDamage or kind == "tick" and not db.ticks then return end
	Put("outDamage", hit, kind, spell, hit.kind == "miss" and GREY or SchoolColor(hit.school, WHITE), "")
end

-- Somebody else's: only what lands on you is told
function E.Drop(hit)
	if ns.Record then ns.Record("X", hit.at, hit.kind, hit.unit) end
	if hit.kind == "heal" and hit.unit == E.me and ns.db.inHeals then Put("inHeals", hit, "heal", nil, HEAL, "+") end
end

local incoming = {}
function ns.Incoming(action, flag, amount, school)
	if not ns.db.inDamage then return end
	incoming.action, incoming.flag, incoming.amount, incoming.school = action, flag, amount, school
	local miss = action ~= "WOUND"
	Put("inDamage", incoming, nil, nil, miss and GREY or SchoolColor(school, HURT), miss and "" or "-")
	incoming.amount = nil
end

local NOTICES = {
	enter = { "combat", L["In combat"], { 1, .42, .34 } },
	leave = { "combat", L["Out of combat"], { .55, .92, .55 } },
	interrupt = { "interrupts", L["Interrupted"], { .45, .82, 1 } },
	dispel = { "interrupts", L["Dispelled"], { .66, .76, 1 } },
	kill = { "kills", L["Killing blow"], { 1, .82, .30 } },
}
function ns.Notice(what)
	local notice = NOTICES[what]
	if not ns.db[notice[1]] then return end
	if notice[1] == "combat" and not ns.db.combatText and D:Banner(what, notice[3], notice[2]) then return end
	D:Add("notices", false, notice[3], "%s", notice[2])
end

-- One number, to see a setting that has just been changed
function ns.Sample(area, crit) D:Add(area, crit or false, area == "incoming" and HURT or area == "healing" and HEAL or WHITE, "%s", "1234") end

-- What it all looks like, with made-up numbers
function ns.Test()
	-- (hidden like the real ones, so that it shows what a fight would)
	local hide = H.Wrap
	local spells = { { 9912, "direct", 8 }, { 9835, "tick", 64 }, { 10181, "direct", 16 }, { 10207, "direct", 4 }, { nil, "swing", 1 } }
	local n = 0
	local function Next()
		n = n + 1
		local s = spells[n % #spells + 1]
		local crit = n % 4 == 0 and "CRITICAL" or nil
		E.Show({ kind = "damage", action = "WOUND", flag = crit, amount = hide(math.random(120, 2400)), school = s[3], unit = "test" }, s[2], s[1])
		if n % 3 == 0 then
			E.Show({ kind = "heal", action = "HEAL", amount = hide(math.random(200, 1800)), unit = "test" }, "heal", 9858)
			ns.Incoming("WOUND", n % 6 == 0 and "ABSORB" or nil, hide(math.random(80, 900)), 1)
		elseif n % 5 == 0 then
			ns.Incoming("DODGE", nil, hide(0), 1)
		end
		-- (one spell on three at once: 600 in all; and two small heals)
		if n == 4 or n == 12 then
			for i = 1, 3 do
				E.Show({ kind = "damage", action = "WOUND", amount = hide(i * 100), school = 8, unit = "test" .. i }, "direct", 17402)
			end
		end
		if n == 7 or n == 14 then
			E.Show({ kind = "heal", action = "HEAL", amount = hide(n == 7 and 15 or 60), unit = "test" }, "hot", 9841)
		end
		if n == 2 then ns.Notice("enter") elseif n == 14 then ns.Notice("leave") elseif n == 8 then ns.Notice("interrupt") end
		if n < 16 then C_Timer.After(.3, Next) end
	end
	Next()
end

---------------------------------------------------------------------------
-- The game's own numbers
---------------------------------------------------------------------------
local GAME = { "enableFloatingCombatText", "floatingCombatTextCombatDamage_v2", "floatingCombatTextCombatHealing_v2",
	"floatingCombatTextCombatLogPeriodicSpells_v2", "floatingCombatTextPetMeleeDamage_v2",
	"floatingCombatTextPetSpellDamage_v2" }
-- (without these two the game tells of no hits at all)
local NEEDED = { "CombatDamage", "CombatHealing" }

function ns.GameNumbers()
	if InCombatLockdown() then
		ns.gameLater = true
		return
	end
	ns.gameLater = nil
	local db = ns.db
	db.game = db.game or {}
	local hide = db.enabled and db.hideGame
	for _, name in ipairs(GAME) do
		local ok, value = pcall(C_CVar.GetCVar, name)
		if ok and value then
			if hide and value ~= "0" then
				db.game[name] = value
				pcall(C_CVar.SetCVar, name, "0")
			elseif not hide and db.game[name] then
				pcall(C_CVar.SetCVar, name, db.game[name])
				db.game[name] = nil
			end
		end
	end
	for _, name in ipairs(db.enabled and NEEDED or {}) do
		local ok, value = pcall(C_CVar.GetCVar, name)
		if ok and value == "0" then pcall(C_CVar.SetCVar, name, "1") end
	end
end

---------------------------------------------------------------------------
-- Others that show the same numbers
---------------------------------------------------------------------------
local OTHERS = { "BattleTextForever", "ZSBT" }
function ns.Other()
	for _, name in ipairs(OTHERS) do
		if C_AddOns.IsAddOnLoaded(name) then return name, (C_AddOns.GetAddOnMetadata(name, "Title") or name):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
	end
end
function ns.OnlyThis()
	for _, name in ipairs(OTHERS) do
		if C_AddOns.IsAddOnLoaded(name) then C_AddOns.DisableAddOn(name) end
	end
	ReloadUI()
end

local function Say(text) print("|cFFFFFFFFd|r|cFFFF5CDDCombatText|r: " .. text) end
ns.Say = Say

-- Once: the other addon, and the log's filter that comes with the next login or /reload
local function FirstLook()
	local other, title = ns.Other()
	if other and ns.db.asked ~= other then
		ns.db.asked = other
		StaticPopupDialogs.DCOMBATTEXT_OTHER = {
			text = L["%s is on too, so every number would show twice. Turn it off and keep dCombatText? The interface reloads."],
			button1 = YES, button2 = NO, OnAccept = ns.OnlyThis,
			timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
		}
		StaticPopup_Show("DCOMBATTEXT_OTHER", title)
	elseif not F.own and not ns.db.told then
		ns.db.told = true
		Say(L["Type /reload once: the Combat Log then gets the filter that tells your hits from others'."])
	end
end

---------------------------------------------------------------------------
-- A recording, to check the engine against real fights: /dct record
---------------------------------------------------------------------------
local RECORD_MOST = 20000
local function Record(what, now, ...)
	local list = ns.db.record
	if #list >= RECORD_MOST then
		ns.Record = nil
		Say(L["The recording is full."])
		return
	end
	list[#list + 1] = table.concat({ what, ("%.3f"):format(now), ... }, "\t")
end
function ns.ToggleRecord()
	if ns.Record then
		ns.Record = nil
		Say(L["Recording stopped: it is saved as you log out."])
	else
		ns.db.record = {}
		ns.Record = Record
		Say(L["Recording what the game tells. /dct record stops it."])
	end
end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------
function ns.Apply()
	M:Start(ns.db.enabled and ns.db.exact)
	if ns.db.enabled then ns.Feed:Start() else ns.Feed:Stop() end
	if not ns.db.enabled then D:Clear() end
	ns.GameNumbers()
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:SetScript("OnEvent", function(_, event, name)
	if event == "ADDON_LOADED" then
		if name ~= ADDON then return end
		dCombatTextDB = type(dCombatTextDB) == "table" and dCombatTextDB or {}
		ns.db = dCombatTextDB
		Fill(ns.db, DEFAULTS)
	elseif event == "PLAYER_LOGIN" then
		local id = UnitGUID("player") or ""
		ns.char = ns.db.characters[id] or {}
		ns.db.characters[id] = ns.char
		Fill(ns.char, CHARACTER)
		F:Read()
		H:Check()
		-- (once more if the screen was still loading)
		C_Timer.After(8, function() if not (H.adds and H.way and H.subtracts) then H:Check() end end)
		ns.Apply()
		ns.MinimapButton()
		if ns.db.enabled then C_Timer.After(4, FirstLook) end
	elseif event == "PLAYER_LOGOUT" then
		F:Save(ns.db, ns.db.enabled)
	elseif ns.gameLater then
		ns.GameNumbers()
	end
end)
