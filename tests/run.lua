-- The whole addon over a stand-in of the game: what it draws for the events the game sends.
--   lua5.1 tests/run.lua [folder of the addon] [where to put a record, for tools/read_log.py]
local DIR = arg and arg[1] or "."
local passed, failed = 0, 0
local function Check(ok, what, ...)
	if ok then passed = passed + 1 return end
	failed = failed + 1
	print("FAIL", what:format(...))
end

---------------------------------------------------------------------------
-- Values the game hides: they can be handed on, anything else is an error
---------------------------------------------------------------------------
local function No() error("a hidden value was looked into", 2) end
local Hidden = { __eq = No, __lt = No, __le = No, __add = No, __sub = No, __mul = No, __div = No, __concat = No,
	-- (a hidden number shows as hidden500, a hidden text as it is)
	__tostring = function(self) return (type(rawget(self, "n")) == "number" and "hidden" or "") .. rawget(self, "n") end }
local function Hide(n) return setmetatable({ n = n, hidden = true }, Hidden) end
local function IsHidden(v) return type(v) == "table" and rawget(v, "hidden") == true end
local function Raw(v) if IsHidden(v) then return rawget(v, "n") end return v end
-- What a function that takes hidden values answers: hidden as soon as one of its values is
local function Through(f)
	return function(...)
		local any, raw = false, {}
		for i = 1, select("#", ...) do
			local v = select(i, ...)
			any, raw[i] = any or IsHidden(v), Raw(v)
		end
		local result = f(unpack(raw, 1, select("#", ...)))
		if any and result ~= nil then return Hide(result) end
		return result
	end
end
-- Everything else refuses them
local function Open(what, ...)
	for i = 1, select("#", ...) do
		if IsHidden((select(i, ...))) then error("a hidden value given to " .. what, 3) end
	end
end
local function Format(format, ...)
	local parts, n, any = {}, select("#", ...), false
	for i = 1, n do
		local v = select(i, ...)
		any = any or IsHidden(v)
		parts[i] = v
	end
	local i = 0
	for kind in format:gsub("%%%%", ""):gmatch("%%[%-%d%.]*(%a)") do
		i = i + 1
		if IsHidden(parts[i]) then parts[i] = kind == "s" and tostring(parts[i]) or Raw(parts[i]) end
	end
	local text = string.format(format, unpack(parts, 1, n))
	return any and Hide(text) or text
end

---------------------------------------------------------------------------
-- The game
---------------------------------------------------------------------------
local now, game, timers
local function Widget(kind)
	local w = { kind = kind, scripts = {}, events = {}, shown = true, w = 100, h = 20 }
	local methods = {}
	function methods:SetScript(name, f) self.scripts[name] = f end
	function methods:GetScript(name) return self.scripts[name] end
	function methods:HookScript(name, f)
		local old = self.scripts[name]
		self.scripts[name] = function(...) if old then old(...) end f(...) end
	end
	function methods:RegisterEvent(e) self.events[e] = true end
	function methods:RegisterUnitEvent(e, ...) self.events[e] = { ... } end
	function methods:UnregisterAllEvents() self.events = {} end
	function methods:Show() self.shown = true if self.scripts.OnShow then self.scripts.OnShow(self) end end
	function methods:Hide() self.shown = false if self.scripts.OnHide then self.scripts.OnHide(self) end end
	function methods:SetShown(on) self.shown = on and true or false end
	function methods:IsShown() return self.shown end
	function methods:IsVisible() return self.shown end
	function methods:SetSize(a, b) self.w, self.h = a, b end
	function methods:SetWidth(a) self.w = a end
	function methods:SetHeight(a) self.h = a end
	function methods:GetWidth()
		if not self.ends then return self.w end
		if game.noGaps then return end
		local a, b = self.point[2]:GetRight(), self.ends[2]:GetRight()
		return (IsHidden(a) or IsHidden(b)) and Hide(Raw(b) - Raw(a)) or b - a
	end
	function methods:GetHeight() return self.h end
	function methods:GetCenter() return 500, 400 end
	function methods:GetEffectiveScale() return 1 end
	function methods:SetText(t) self.text = t end
	function methods:GetText() return self.text end
	-- (an icon by itself is as wide as the game draws it: its size times that of the letters, by 12)
	function methods:GetStringWidth()
		local size = type(self.text) == "string" and self.text:match("^|T[^:]*:(%d+):%d+|t$")
		return size and size * self.font / 12 or 50
	end
	function methods:SetFont(path, size) assert(path and size) self.font, self.path = size, path return true end
	function methods:SetFormattedText(format, ...)
		assert(self.font or self.kind ~= "FontString", "no font set")
		self.text = tostring(Raw(Format(format, ...)))
	end
	-- Bars: the end of the filled part, as it was laid out with the last frame
	function methods:SetMinMaxValues(a, b) self.least, self.most = a, b end
	function methods:SetValue(v) self.value = v end
	function methods:GetStatusBarTexture()
		self.fill = self.fill or Widget("Fill")
		self.fill.bar = self
		return self.fill
	end
	function methods:ClearAllPoints() self.point, self.ends = nil, nil end
	function methods:GetLeft()
		if self == game.G.UIParent then return 0 end
		local at, of, to, x = unpack(self.point or {})
		assert(at == "LEFT", "only what hangs by its left side is measured here")
		local from = 0
		if of then from = to == "RIGHT" and of:GetRight() or of:GetLeft() end
		if IsHidden(from) then return Hide(Raw(from) + x) end
		return from + (x or 0)
	end
	function methods:GetRight()
		if game.noBars then return end
		local bar = self.bar
		local from = bar:GetLeft()
		local long = bar.w * ((bar.laid and Raw(bar.laid) or 0) - bar.least) / (bar.most - bar.least)
		-- (at one scale it only measures whole pixels, at the other it is off by a hair)
		if game.pixels and game.pixels == bar.parent.scale then long = math.floor(long / 50) * 50 end
		-- (it lays out in numbers of seven digits: the longer a bar, the less exact its end)
		local right = Raw(from) + long + .002 + bar.w * (game.rough or 0)
		return (IsHidden(from) or IsHidden(bar.laid)) and Hide(right) or right
	end
	function methods:SetScale(s) self.scale = s end
	function methods:SetTextColor(r, g, b) self.color = { r, g, b } end
	function methods:SetPoint(...)
		Open("SetPoint", ...)
		if self.point and (...) == "RIGHT" and self.kind ~= "FontString" then self.ends = { ... } else self.point = { ... } end
	end
	function methods:SetAlpha(a) self.alpha = a end
	function methods:SetChecked(on) self.checked = on end
	function methods:CreateFontString() local f = Widget("FontString") game.strings[#game.strings + 1] = f return f end
	function methods:CreateTexture() return Widget("Texture") end
	function methods:GetFrameLevel() return 1 end
	function methods:GetName() return rawget(self, "name") or nil end
	return setmetatable(w, { __index = function(_, key)
		if methods[key] then return methods[key] end
		if type(key) == "string" and key:match("^%u") then return function(...) Open(key, ...) end end
	end })
end

local MINE, PET, FRIENDS, ENEMIES = 1, 2, 4, 8
local function Settings() return { lineColoring = true, lineHighlighting = true } end
local function Colors()
	return { unitColoring = { [MINE] = { r = .7, g = .7, b = .7 }, [PET] = { r = .7, g = .7, b = .7 },
		[FRIENDS] = { r = .34, g = .64, b = 1 }, [ENEMIES] = { r = .75, g = .05, b = .05 } }, eventColoring = {}, highlightedEvents = { PARTY_KILL = true } }
end

local function World(setup)
	now, timers = 100, {}
	game = { strings = {}, frames = {}, units = {}, cvars = {}, printed = {}, loaded = {}, disabled = {}, combat = false }
	for k, v in pairs(setup or {}) do game[k] = v end
	local G = {}
	G._G = G
	G.type = function(v) return type(Raw(v)) end
	G.string = setmetatable({ format = Format }, { __index = string })
	for _, name in ipairs({ "pairs", "ipairs", "tostring", "tonumber", "select", "unpack", "math", "table", "pcall",
		"assert", "error", "setmetatable", "getmetatable", "rawget", "rawset", "next", "wipe", "print", "loadfile", "bit" }) do
		G[name] = _G[name]
	end
	G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
	G.print = function(...) game.printed[#game.printed + 1] = table.concat({ ... }, " ") end
	G.GetLocale = function() return "enUS" end
	G.GetTime = function() return now end
	G.UIParent = Widget("Frame")
	G.Minimap, G.GameTooltip = Widget("Frame"), Widget("Frame")
	G.GetCursorPosition = function() return 400, 400 end
	-- (a menu: its entries by their text)
	G.MenuUtil = { CreateContextMenu = function(owner, make)
		local menu = {}
		make(owner, { CreateTitle = function() end, CreateDivider = function() end,
			CreateButton = function(_, text, run) menu[text] = run end,
			CreateRadio = function(_, text, is, run) menu[text], menu[text .. "?"] = run, is end,
			CreateCheckbox = function(_, text, is, run) menu[text], menu[text .. "?"] = run, is end })
		game.menu = menu
	end }
	if game.dbicon then
		G.LibStub = function(name)
			if name == "LibDataBroker-1.1" then return { NewDataObject = function(_, _, object) return object end } end
			return { Register = function(_, key, object, db) game.dbicon = { key = key, object = object, db = db } end,
				Show = function() game.dbicon.shown = true end, Hide = function() game.dbicon.shown = false end }
		end
	end
	G.CreateFrame = function(kind, name, parent) local f = Widget(kind) f.name, f.parent = name, parent game.frames[#game.frames + 1] = f return f end
	G.STANDARD_TEXT_FONT = "font"
	G.date = os.date
	G.GetInstanceInfo = function() return "Somewhere", "none", 0, "", 5, 0, false, 0 end
	G.dCombatTextLog = game.log
	G.InCombatLockdown = function() return game.combat end
	G.issecretvalue = IsHidden
	G.UnitClass = function() return "", game.class or "DRUID" end
	G.UnitGUID = function(t)
		if t == "player" then return game.guid or "Player-1" end
		local u = game.units[t]
		return u and (game.hideUnits and u.hostile and Hide(u.guid) or u.guid)
	end
	G.UnitName = function(t) local u = game.units[t] return u and (game.hideUnits and u.hostile and Hide(1) or u.name) end
	G.UnitExists = function(t) return game.units[t] ~= nil end
	G.UnitCanAttack = function(_, t) local u = game.units[t] return u and u.hostile or false end
	G.UnitIsUnit = function(a, b)
		if game.hideUnits then return Hide(0) end
		return game.units[a] ~= nil and game.units[a] == game.units[b]
	end
	G.IsInRaid = function() return false end
	G.GetNumGroupMembers = function() return 2 end
	G.GetInventoryItemLink = function(_, slot) return game.gear and game.gear[slot] end
	G.GetInventoryItemTexture = function(_, slot) return slot == 16 and 135 or nil end
	G.IsPlayerSpell = function(id) return game.known and game.known[id] or false end
	G.C_UnitAuras = { GetAuraDataByIndex = function(_, i) local id = game.buffs and game.buffs[i] return id and { spellId = id } end }
	G.C_Spell = { GetSpellTexture = function(id) return id end, GetSpellName = function(id) return "spell" .. id end }
	G.C_Texture = { GetAtlasInfo = function(name) return not game.noAtlas and { width = 1, name = name } or nil end }
	G.C_Item = { GetWeaponEnchantInfo = function(slot) return slot == 0 and game.oil and { { hasEnchant = true, enchantID = game.oil } } or {} end }
	G.C_Timer = { After = function(s, f) timers[#timers + 1] = { now + s, f } end, NewTicker = function() return { Cancel = function() end } end }
	G.C_CVar = { GetCVar = function(n) return game.cvars[n] end, SetCVar = function(n, v) game.cvars[n] = v end }
	G.C_AddOns = { IsAddOnLoaded = function(n) return game.loaded[n] or false end, GetAddOnMetadata = function(n) return "|cFFFFFFFF" .. n .. "|r" end,
		DisableAddOn = function(n) game.disabled[n] = true end }
	G.C_CombatLog = { SetFilteredEventsEnabled = function(on) game.lines = on end }
	G.C_StringUtil = { WrapString = Through(function(t, before, after) return t == "" and "" or before .. t .. after end),
		RoundToNearestString = Through(function(n) return ("%.0f"):format(n) end),
		TruncateWhenZero = function(n)
			assert(type(Raw(n)) == "number", "not a number")
			if math.floor(Raw(n)) == 0 then return IsHidden(n) and Hide("") or "" end
			return IsHidden(n) and Hide(tostring(n)) or tostring(math.floor(n))
		end }
	G.C_Intl = { ParseNumber = Through(function(text) return tonumber(text) end),
		CompareStrings = Through(function(a, b) return a < b and -1 or a > b and 1 or 0 end) }
	G.AbbreviateNumbers = function(n, options)
		if not options then return n end
		assert(not game.noDivide, "not these breakpoints")
		local rows, amount = options.breakpointData, Raw(n)
		-- (a short number still tells that it was hidden)
		local text = (IsHidden(n) and rows[1].abbreviation ~= "" and "hidden" or "")
		local row
		for i, one in ipairs(rows) do
			assert(one.breakpoint > 0 and (i == 1 or one.breakpoint < rows[i - 1].breakpoint), "breakpoints from the greatest down")
			if not row and amount >= one.breakpoint then row = one end
		end
		if row then
			text = text .. tostring(math.floor(amount / row.significandDivisor) / row.fractionDivisor):gsub("%.0+$", "") .. row.abbreviation
		else
			text = text .. tostring(amount)
		end
		return IsHidden(n) and Hide(text) or text
	end
	G.secretwrap = Hide
	-- The damage meter: your total of a session, hidden in a fight
	if game.meter then
		G.C_DamageMeter = {
			IsDamageMeterAvailable = function() return true end,
			GetAvailableCombatSessions = function() return { { sessionID = game.meter.session } } end,
			GetCombatSessionSourceFromID = function(session, kind, guid)
				Open("the meter", session, kind, guid)
				assert(kind == 0 and guid == "Player-1")
				game.meter.asked = (game.meter.asked or 0) + 1
				local total = session == game.meter.session and game.meter.total or 0
				return { totalAmount = game.combat and Hide(total) or total }
			end,
		}
	end
	G.BreakUpLargeNumbers = function(n) return n end
	G.ReloadUI = function() game.reloaded = true end
	G.UISpecialFrames = {}
	G.StaticPopupDialogs, G.SlashCmdList = {}, {}
	G.StaticPopup_Show = function(which, a) game.popup = { which, a } end
	G.YES, G.NO, G.DODGE, G.ABSORB = "Yes", "No", "Dodge", "Absorb"
	G.Enum = { NumberStyle = { Decimal = 0 }, CollationStrength = { Primary = 0 }, WeaponSlot = { MainHand = 0, OffHand = 1 }, DamageMeterType = { DamageDone = 0 }, CombatLogMessageOrder = { Newest = 0, Oldest = 1 } }
	G.ChatFrame2 = Widget("Frame")
	G.COMBATLOG_FILTER_MINE, G.COMBATLOG_FILTER_MY_PET = MINE, PET
	G.COMBATLOG_DEFAULT_SETTINGS, G.COMBATLOG_DEFAULT_COLORS = Settings(), Colors()
	G.dCombatTextDB = game.db
	G.Blizzard_CombatLog_Filters = game.filters or { currentFilter = 1, filters = { { name = "My actions", settings = Settings(), colors = Colors(),
		filters = { { eventList = { SPELL_DAMAGE = true, SPELL_HEAL = true, SWING_DAMAGE = true }, sourceFlags = { [MINE] = true } },
			{ eventList = {}, destFlags = { [MINE] = false } } } } } }
	game.G = G
	local ns = {}
	game.ns = ns
	for line in io.lines(DIR .. "/dCombatText.toc") do
		line = line:gsub("%s+$", "")
		if line ~= "" and not line:match("^#") then
			setfenv(assert(loadfile(DIR .. "/" .. line)), G)("dCombatText", ns)
		end
	end
	return ns, G
end

local function Fire(event, ...)
	for _, f in ipairs(game.frames) do
		local on = f.events[event]
		if on and (on == true or on[1] == (...) or on[2] == (...)) then f.scripts.OnEvent(f, event, ...) end
	end
end
-- Frames of 1/60 s
local function Wait(seconds)
	local till = now + seconds
	repeat
		now = now + 1 / 60
		for i = #timers, 1, -1 do
			if timers[i][1] <= now then table.remove(timers, i)[2]() end
		end
		for _, f in ipairs(game.frames) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f, 1 / 60) end end
		for _, f in ipairs(game.frames) do if f.kind == "StatusBar" then f.laid = f.value end end
	until now >= till
end
local function Login()
	Fire("ADDON_LOADED", "dCombatText")
	Fire("PLAYER_LOGIN")
	Fire("PLAYER_ENTERING_WORLD")
	Wait(.6)
end
-- Logs out and in again: what is saved stays, the log runs the filter that was saved
local function Relog(more)
	Fire("PLAYER_LOGOUT")
	local setup = { db = game.G.dCombatTextDB, log = game.G.dCombatTextLog, filters = game.G.Blizzard_CombatLog_Filters, cvars = game.cvars }
	for k, v in pairs(more or {}) do setup[k] = v end
	local ns, G = World(setup)
	return ns, G
end
local function Texts(area)
	local list = {}
	-- (as it is seen: of a link only its text)
	for i, text in ipairs(game.ns.Display.shown[area]) do list[i] = text.fs.text:gsub("|H.-|h(.*)|h", "%1") end
	return list
end
-- A line of the log, in the colour its event has in the filter in use
local function Line(event, order)
	local saved = game.G.Blizzard_CombatLog_Filters
	local filter = saved.filters[saved.currentFilter]
	local c = filter.settings.lineColorPriority == 3 and filter.colors.eventColoring[event] or filter.colors.unitColoring[MINE]
	Fire("COMBAT_LOG_MESSAGE", "|Ksealed|k", c.r, c.g, c.b, order or 0)
end
local function Combat(tokens, ...)
	for _, token in ipairs(tokens) do Fire("UNIT_COMBAT", token, ...) end
end

local ME = { guid = "Player-1", name = "Me" }
local FRIEND = { guid = "Player-2", name = "Friend" }
local BOAR, WOLF = { guid = "Creature-1", name = "Boar", hostile = true }, { guid = "Creature-2", name = "Wolf", hostile = true }
local function Units()
	game.units = { player = ME, party1 = FRIEND, nameplate1 = WOLF, nameplate4 = BOAR, target = BOAR, softenemy = BOAR }
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
	Fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
	Fire("PLAYER_TARGET_CHANGED")
end
local ALL = { "nameplate4", "target", "softenemy" }

---------------------------------------------------------------------------
-- The first login: the game's own filter
---------------------------------------------------------------------------
local ns, G = World()
Login()
Check(game.lines == true, "the log's lines are kept on")
Check(not ns.LogFilter.own, "the filter isn't ours yet")
Wait(5)
Check(game.printed[1] and game.printed[1]:find("/reload"), "a word about /reload")
Units()
Line("SPELL_DAMAGE")
Combat(ALL, "WOUND", "", Hide(500), 8)
Wait(.2)
Check(#Texts("outgoing") == 1 and Texts("outgoing")[1]:find("hidden500"), "with the game's filter too a hit of yours shows: %s", tostring(Texts("outgoing")[1]))
Fire("COMBAT_LOG_MESSAGE", "|Ksealed|k", .34, .64, 1, 0)
Combat(ALL, "WOUND", "", Hide(600), 8)
Combat(ALL, "WOUND", "", Hide(700), 1)
Wait(.5)
Check(#Texts("outgoing") == 1, "and nobody else's, though the log tells of it")

---------------------------------------------------------------------------
-- Our filter
---------------------------------------------------------------------------
ns, G = Relog()
local saved = G.Blizzard_CombatLog_Filters
Check(#saved.filters == 2 and saved.filters[2].name == "dCombatText" and saved.currentFilter == 2, "the filter is saved and in use")
Check(saved.filters[2].filters[1].eventList.DAMAGE_SHIELD == true and saved.filters[2].filters[1].sourceFlags[MINE], "it lets your events through")
do
	local colors = {}
	for event, c in pairs(saved.filters[2].colors.eventColoring) do
		if not event:find("_MISSED_") then
			local key = ("%.2f %.2f %.2f"):format(c.r, c.g, c.b)
			Check(not colors[key] or event:find("DISPEL") or event:find("STOLEN"), "%s and %s in one colour", event, tostring(colors[key]))
			colors[key] = event
		end
	end
end
Login()
Check(ns.LogFilter.own, "the log runs our filter")
-- The one 0.1.0 left, which was called dBattleText
G.Blizzard_CombatLog_Filters.filters[2].name = "dBattleText"
ns.LogFilter:Read()
Check(ns.LogFilter.own, "the filter under the addon's old name is ours")
ns, G = Relog()
saved = G.Blizzard_CombatLog_Filters
Check(#saved.filters == 2 and saved.filters[2].name == "dCombatText" and saved.currentFilter == 2, "and the new one takes its place")
Login()
Check(ns.LogFilter.own and ns.db.filterBefore ~= "dBattleText", "and isn't taken for the one you had before")
Units()
Wait(5)
Check(#game.printed == 0, "nothing more to say")

-- A Wrath: its number once, with its icon
local function Clear() ns.Display:Clear() end
Fire("UNIT_SPELLCAST_SENT", "player", "Boar", "cast1", 9912)
Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast1", 9912)
Wait(.4)
Line("SPELL_DAMAGE")
Combat(ALL, "WOUND", "CRITICAL", Hide(812), 8)
Wait(.2)
local out = Texts("outgoing")
Check(#out == 1, "one text for one hit, not %d", #out)
Check(out[1] and out[1]:find("|T9912:10:10") and out[1]:find("hidden812"), "Wrath's icon, no bigger for a crit: %s", tostring(out[1]))
Check(ns.Display.shown.outgoing[1].fs.font == 25, "its number is: %s", tostring(ns.Display.shown.outgoing[1].fs.font))
-- (what the game makes of an icon's size: never higher than a line, and for a crit as for any other)
local function Drawn(text) return tonumber(text.fs.text:match("|T[^:]*:(%d+)")) * text.fs.font / 12 end
Check(math.abs(Drawn(ns.Display.shown.outgoing[1]) - 20) < 1.1, "a crit's icon is drawn as big as the others: %s", Drawn(ns.Display.shown.outgoing[1]))
Clear()

-- Somebody else's hit: no line, no text
Combat(ALL, "WOUND", "", Hide(300), 1)
Wait(.3)
Check(#Texts("outgoing") == 0, "somebody else's hit is left out")

-- A raid on your target: none of it is yours, so none of it shows; what you do shows once for each thing you do
do
	local function Raid(seconds, mine)
		local n = 0
		for i = 1, seconds * 20 do
			Combat(ALL, i % 9 == 0 and "DODGE" or "WOUND", i % 4 == 0 and "CRITICAL" or "", Hide(9000 + i), ({ 1, 1, 4, 8, 16, 32 })[i % 6 + 1])
			if mine and i % 15 == 0 then
				Fire("UNIT_SPELLCAST_SENT", "player", "Boar", "raid" .. i, 9912)
				Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "raid" .. i, 9912)
			elseif mine and i % 15 == 7 then
				Line("SPELL_DAMAGE")
				Combat(ALL, "WOUND", "", Hide(i), 8)
				n = n + 1
			end
			Wait(.05)
		end
		return n
	end
	local count, add = 0, ns.Display.Add
	ns.Display.Add = function(...) count = count + 1 return add(...) end
	Raid(10)
	Wait(1)
	Check(count == 0, "a raid's hits on your target are left out, %d shown", count)
	local mine = Raid(10, true)
	Wait(1)
	Check(count == mine and mine > 10, "yours among them show, one for each: %d of %d", count, mine)
	ns.Display.Add = add
	Clear()
end

-- Two at once: the school says which is whose
Fire("UNIT_SPELLCAST_SENT", "player", "Boar", "cast2", 10181)
Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast2", 10181)
Wait(.5)
Combat(ALL, "WOUND", "", Hide(111), 4)
Combat({ "nameplate1" }, "WOUND", "", Hide(112), 16)
Combat(ALL, "WOUND", "", Hide(222), 16)
Line("SPELL_DAMAGE")
Wait(.3)
out = Texts("outgoing")
Check(#out == 1 and out[1]:find("hidden222"), "the frost hit on the target is Frostbolt's: %s", tostring(out[1]))
Clear()

-- Lines read back from the log's memory
Line("SPELL_DAMAGE", 1)
Combat(ALL, "WOUND", "", Hide(5), 8)
Wait(.3)
Check(#Texts("outgoing") == 0, "an old line is no line")

-- A dodge
Line("SPELL_MISSED_DODGE")
Combat(ALL, "DODGE", "", Hide(0), 1)
Wait(.3)
Check(Texts("outgoing")[1] and Texts("outgoing")[1]:find("Dodge"), "a dodge has its word")
Clear()

-- A blow: the number comes when the weapon lands
for i = 1, 8 do
	Fire("PLAYER_SWING", 2, 0)
	Line("SWING_DAMAGE")
	Wait(.45)
	Combat(ALL, "WOUND", "", Hide(40 + i), 1)
	Wait(1.5)
end
Check(#Texts("outgoing") >= 1 and Texts("outgoing")[1]:find("hidden48"), "a blow is found after its line")
Clear()
Fire("PLAYER_SWING", 2, 0)
Line("SWING_DAMAGE")
Wait(.2)
Combat(ALL, "WOUND", "", Hide(900), 1)
Wait(.25)
Combat(ALL, "WOUND", "", Hide(60), 1)
Wait(.3)
out = Texts("outgoing")
Check(#out == 1 and out[1]:find("hidden60"), "yours is the one that lands when yours do: %s", tostring(out[1]))
Clear()

-- Heals: yours on a friend, yours on you, somebody's on you
Fire("UNIT_SPELLCAST_SENT", "player", "Friend", "cast3", 9889)
Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast3", 9889)
Line("SPELL_HEAL")
Combat({ "party1", "targettarget" }, "HEAL", "", Hide(1500), 1)
Wait(.2)
out = Texts("outgoing")
Check(#out == 1 and out[1]:find("|T9889") and out[1]:find("+hidden1500", 1, true), "your heal: %s", tostring(out[1]))
Clear()
Fire("UNIT_SPELLCAST_SENT", "player", "Me", "cast4", 9889)
Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast4", 9889)
Line("SPELL_HEAL")
Combat({ "player" }, "HEAL", "", Hide(1400), 1)
Wait(.2)
Check(#Texts("outgoing") == 0 and #Texts("incoming") == 1 and Texts("incoming")[1]:find("|T9889"), "your heal on yourself once, with its icon")
Clear()
Combat({ "player" }, "HEAL", "", Hide(700), 1)
Wait(.2)
Check(#Texts("incoming") == 1 and Texts("incoming")[1]:find("+hidden700", 1, true) and not Texts("incoming")[1]:find("|T"), "somebody's heal on you, without")
Clear()
ns.db.hots = false
Line("SPELL_PERIODIC_HEAL")
Combat({ "party1" }, "HEAL", "", Hide(90), 1)
Wait(.2)
Check(#Texts("outgoing") == 0, "healing over time can be left out")
ns.db.hots = true

-- What is done to you
Combat({ "player" }, "WOUND", "", Hide(333), 1)
Combat({ "player" }, "DODGE", "", Hide(0), 1)
Combat({ "player" }, "WOUND", "ABSORB", Hide(0), 32)
local inc = Texts("incoming")
Check(#inc == 3 and inc[3]:find("-hidden333", 1, true) and inc[2]:find("Dodge") and inc[1] == "Absorb", "damage, a dodge, all of it absorbed: %s", table.concat(inc, " | "))
Clear()

-- Notices
Fire("PLAYER_REGEN_DISABLED")
Line("SPELL_INTERRUPT")
Line("PARTY_KILL")
Check(#Texts("notices") == 1 and ns.Display.banner.shown and ns.Display.banner.text.text == "In combat",
	"in combat with the swords, interrupted as a text; killing blows only when asked for")
Wait(2.5)
Check(#Texts("notices") == 0 and #Texts("incoming") == 0, "texts go")

-- They keep apart
Fire("PLAYER_REGEN_ENABLED")
Clear()
ns.db.merge = 0
for i = 1, 5 do Combat({ "player" }, "WOUND", "", Hide(i), 1) end
do
	local list, close = ns.Display.shown.incoming, false
	for i = 2, #list do if list[i].y - list[i - 1].y < 20 then close = true end end
	Check(#list == 5 and not close, "five at once don't cover each other")
end
for i = 1, 100 do Combat({ "player" }, "WOUND", "", Hide(i), 1) end
Check(#ns.Display.shown.incoming <= 40, "never more than an area holds")
Wait(4)
Check(#game.strings < 200, "the texts are used again")
ns.db.merge = .3

---------------------------------------------------------------------------
-- Hits of one spell add up, small heals stay away
---------------------------------------------------------------------------
Clear()
Check(ns.Hidden.adds and ns.Hidden.way, "both work on hidden amounts: %s", ns.Hidden:Report())
local E = ns.Engine
local function Hit(amount, more)
	local hit = { kind = "damage", action = "WOUND", flag = "", amount = Hide(amount), school = 8, unit = "a" }
	local kind, spell = "direct", 9912
	for k, v in pairs(more or {}) do
		if k == "as" then kind = v elseif k == "spell" then spell = v or nil else hit[k] = v end
	end
	E.Show(hit, kind, spell)
end
local function Heal(amount, more)
	more = more or {}
	more.kind, more.action, more.as, more.spell = "heal", "HEAL", more.as or "heal", more.spell or 9889
	Hit(amount, more)
end
local function Out() return table.concat(Texts("outgoing"), " | ") end
Hit(100)
Check(Out():find("hidden100"), "the first one shows at once")
Hit(200, { unit = "b" })
Hit(300, { unit = "c", flag = "CRITICAL" })
Wait(.1)
Check(#Texts("outgoing") == 1 and Out():find("hidden600") and Out():find("(3, crit 1)", 1, true), "three hits of one spell are one: %s", Out())
Wait(.1)
Hit(50)
Wait(.1)
Check(#Texts("outgoing") == 1 and Out():find("hidden650") and Out():find("(4, crit 1)", 1, true), "and one a moment later joins them: %s", Out())
Wait(.1)
Hit(70)
Wait(.1)
Check(#Texts("outgoing") == 2 and Texts("outgoing")[1]:find("hidden70"), "after the time it is a new line: %s", Out())
Clear()
Hit(10)
Hit(20, { as = "tick" })
Hit(30, { spell = 10181 })
Hit(40, { spell = false, as = "swing" })
Hit(50, { spell = false, as = "swing", unit = "b" })
Hit(0, { action = "RESIST" })
Hit(0, { action = "RESIST" })
Heal(60)
Wait(.1)
Check(#Texts("outgoing") == 7 and Texts("outgoing")[2]:find("RESIST |cFFB0B0B0(2)|r", 1, true), "ticks, other spells, blows on others and heals stay apart: %s", Out())
Clear()
Hit(100, { flag = "CRITICAL" })
Hit(200, { flag = "CRITICAL" })
Wait(.1)
Check(ns.Display.shown.outgoing[1].fs.font == 25 and Out():find("(2)", 1, true), "crits alone stay big: %s", Out())
Clear()
Hit(100, { flag = "CRITICAL" })
Hit(200)
Wait(.1)
Check(ns.Display.shown.outgoing[1].fs.font == 20 and Out():find("|T9912:12:12"), "a crit among others doesn't")
Clear()
for _, amount in ipairs({ 30, 40 }) do ns.Incoming("WOUND", "ABSORB", Hide(amount), 1) end
Wait(.1)
Check(Texts("incoming")[1] == "-hidden70 Absorb |cFFB0B0B0(2)|r", "a part of both absorbed: %s", tostring(Texts("incoming")[1]))
Clear()
-- (a long time to add up: the line waits at the top, and those that follow push it out)
ns.db.merge = 6
for i = 1, 11 do
	Hit(10)
	Wait(.5)
end
Check(#Texts("outgoing") == 1 and Out():find("hidden110"), "a line lives as long as it grows: %s", Out())
Check(ns.Display.shown.outgoing[1].y == ns.db.height, "and waits at the top")
Wait(1.5)
Check(#Texts("outgoing") == 0, "then it goes")
ns.db.merge = .3

-- Wild Growth: every tick of one cast is one number, on whomever
do
	local E, cast = ns.Engine, now
	local function Tick(amount, unit, at, spell)
		E.Show({ kind = "heal", action = "HEAL", amount = Hide(amount), unit = unit }, "hot", spell or 1238215, spell or 1238215, at or cast)
	end
	ns.char.healLeast = 900
	for second = 1, 7 do
		for i = 1, 5 do Tick(10 * second, i == 1 and "me" or "friend" .. i) end
		Wait(.1)
		Check(#Texts("outgoing") == 1 and #Texts("incoming") == 1, "second %d: one number: %s", second, Out())
		if second == 6 then Check(Out() == "", "under the limit as long as all of it is: %s", Out()) end
		Wait(.9)
	end
	Check(Out():find("hidden1120", 1, true) and Out():find("(28)", 1, true), "28 ticks on four friends: %s", Out())
	Check(ns.Display.shown.outgoing[1].fs.alpha == 1, "and clear to see till the end: %s", tostring(ns.Display.shown.outgoing[1].fs.alpha))
	Check(Texts("incoming")[1] == "", "on yourself it is below the limit")
	Wait(1.3)
	Check(#Texts("outgoing") == 0, "then it goes: %s", Out())
	ns.char.healLeast = 0
	Clear()
	Tick(100, "a")
	Tick(100, "a", cast + 7)
	Wait(.1)
	Check(#Texts("outgoing") == 2, "the next cast is another number")
	Clear()
	Tick(100, "a")
	Wait(.1)
	for i = 1, 14 do Hit(i, { spell = 100 + i }) end
	Wait(.4)
	Check(not Out():find("T1238215", 1, true), "pushed out by others")
	Tick(50, "b")
	Wait(.1)
	Check(Texts("outgoing")[1]:find("T1238215", 1, true) and Texts("outgoing")[1]:find("(%d)"), "it is back with its next tick: %s", Out())
	Clear()
	-- Ten Rejuvenations and as many Regrowths, each cast by itself: a number for each spell, a new one after 3 seconds
	local most = 0
	for step = 1, 60 do
		for i = 1, 10 do
			if (step + i) % 30 == 0 then
				Tick(10, "friend" .. i, cast + i, 9841)
				Tick(20, "friend" .. i, cast + i, 9858)
			end
		end
		Wait(.1)
		most = math.max(most, #Texts("outgoing"))
	end
	Check(most <= 4, "ten of each going: four numbers at most, not %d", most)
	Clear()
	Wait(3.1)
	for i = 1, 10 do
		Tick(10, "friend" .. i, cast + i, 9841)
		Wait(.2)
	end
	Check(#Texts("outgoing") == 1 and Out():find("hidden100", 1, true) and Out():find("(10)", 1, true), "one spell on ten: %s", Out())
	Wait(1.2)
	Tick(10, "friend1", cast + 1, 9841)
	Wait(.1)
	Check(#Texts("outgoing") == 2 and Texts("outgoing")[1]:find("hidden10$"), "after the time a new number: %s", Out())
	Clear()
	Wait(3.1)
	for i = 1, 4 do
		Clear()
		Tick(10, "a", cast, 9841)
		Wait(.1)
		Check(#Texts("outgoing") == 1 and Out():find("hidden10$"), "one alone: each of its ticks is a number, %d: %s", i, Out())
		Wait(i % 2 == 0 and 2.88 or 2.92)
	end
	Clear()
	ns.db.hotMerge = 0
	Tick(100, "a")
	Wait(1)
	Tick(100, "a")
	Wait(.1)
	Check(#Texts("outgoing") == 2, "and so do all when that is off: %s", Out())
	ns.db.hotMerge = 3
	Clear()
end

ns.char.healLeast = 200
Heal(199)
Wait(.1)
Check(#Texts("outgoing") == 1 and Out() == "", "a heal below the limit is an empty text, icon and all: %s", Out())
Clear()
Heal(200)
Check(Out() == "|T9889:12:12|t +hidden200", "one that reaches it shows: %s", Out())
Clear()
Heal(120, { as = "hot" })
Check(Out() == "", "a small tick doesn't show")
Heal(130, { as = "hot", unit = "b" })
Wait(.1)
Check(Out():find("+hidden250 |cFFB0B0B0(2)", 1, true), "what counts is the sum: %s", Out())
Clear()
Hit(5)
Check(Out():find("hidden5"), "damage has no limit")
Clear()
ns.char.healLeast = 0

ns.db.damageIcons = false
Hit(1)
Hit(2, { spell = false, as = "swing" })
Heal(3)
Check(Texts("outgoing")[1]:find("|T") and not Texts("outgoing")[2]:find("|T") and not Texts("outgoing")[3]:find("|T"), "icons for heals only: %s", Out())
ns.db.damageIcons, ns.db.healIcons = true, false
Clear()
Hit(1)
Heal(3)
Check(not Texts("outgoing")[1]:find("|T") and Texts("outgoing")[2]:find("|T"), "icons for damage only: %s", Out())
ns.db.healIcons = true
Clear()

---------------------------------------------------------------------------
-- An instance: who a unit is stays hidden
---------------------------------------------------------------------------
Clear()
game.hideUnits = true
Units()
for i = 1, 3 do
	Fire("UNIT_SPELLCAST_SENT", "player", Hide(1), "cast5" .. i, 9912)
	Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast5" .. i, 9912)
	Wait(.4)
	Line("SPELL_DAMAGE")
	Combat({ "nameplate1" }, "WOUND", "", Hide(1), 8)
	Combat(ALL, "WOUND", "", Hide(2), 8)
	Wait(.4)
end
out = Texts("outgoing")
Check(#out == 3 and out[1]:find("hidden2"), "the target's nameplate is learnt from the tokens: %s", table.concat(out, " "))
game.hideUnits = nil

---------------------------------------------------------------------------
-- In and out of combat
---------------------------------------------------------------------------
do
	local D = ns.Display
	D:Clear()
	G.UIParent.h = 1200
	ns.Notice("enter")
	local b = D.banner
	local top = ns.db.notices.y + ns.db.height * .45 / 2
	Check(b.shown and #Texts("notices") == 0 and b.point[5] > top, "the swords stand over the notices: %s", tostring(b.point[5]))
	local first, least, flash = b.swords.w, 1e9, 0
	for _ = 1, 60 do
		Wait(1 / 60)
		least, flash = math.min(least, b.swords.w), math.max(flash, b.flash.alpha)
	end
	Check(first > 2 * least and flash > .8 and b.flash.alpha < .01, "they come down with a flash: %s to %s, %s", first, least, flash)
	Check(b.words.alpha == 1 and b.words.scale == 1 and b.alpha == 1 and math.abs(b.swords.w - b.size) < 1, "and stand still")
	-- The fight is over before they are gone: the one takes the other's place
	ns.Notice("leave")
	Check(b.kind == "leave" and b.text.text == "Out of combat" and b.t == 0, "out of combat")
	local last = b.alpha
	Wait(1.4)
	Check(b.shown and b.alpha < last, "it fades")
	Wait(.5)
	Check(not b.shown, "and is gone")
	-- At the top of the screen they go under the notices
	local y = ns.db.notices.y
	ns.db.notices.y = 560
	ns.Notice("enter")
	Check(b.point[5] < 560, "under them where the screen ends: %s", b.point[5])
	ns.db.notices.y = y
	D:Clear()
	Check(not b.shown, "cleared with the rest")
	-- As text, by the switch or where the game hasn't got the pictures
	ns.db.combatText = true
	ns.Notice("enter")
	Check(#Texts("notices") == 1 and not b.shown, "as text only")
	ns.db.combatText = false
	D:Clear()
	ns.db.combat = false
	ns.Notice("enter")
	Check(#Texts("notices") == 0 and not b.shown, "or not at all")
	ns.db.combat = true
	ns, G = Relog({ noAtlas = true })
	Login()
	ns.Notice("leave")
	Check(#Texts("notices") == 1 and not ns.Display.banner, "without the pictures it is a text")
end

---------------------------------------------------------------------------
-- The order in which hits and lines come (from a record of the game)
---------------------------------------------------------------------------
do
	ns, G = Relog({ known = { [1260201] = true, [1328621] = true, [1225472] = true } })
	Login()
	Units()
	local E, db = ns.Engine, ns.db
	local was = { db.merge, db.tickMerge, db.hotMerge, ns.char.healLeast }
	db.merge, db.tickMerge, db.hotMerge, ns.char.healLeast = 0, 0, 0, 0
	local function Cast(spell, name)
		Fire("UNIT_SPELLCAST_SENT", "player", name or "Boar", "cast" .. spell, spell)
		Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast" .. spell, spell)
	end
	local function In() return table.concat(Texts("incoming"), " | ") end
	-- Drain Life: the line of its tick, the tick, the heal, the heal's line; each second
	local function Drain(seconds)
		Cast(689)
		for i = 1, seconds do
			Wait(1 - 1 / 60)
			Line("SPELL_PERIODIC_DAMAGE")
			Combat(ALL, "WOUND", "", Hide(10), 32)
			Combat({ "player" }, "HEAL", "", Hide(10), 1)
			Line("SPELL_HEAL")
			Wait(.05)
		end
	end
	ns.Display:Clear()
	Drain(1)
	Check(In():find("|T689:", 1, true) and In():find("+hidden10", 1, true), "Drain Life's heal is Drain Life's: %s", In())
	ns.char.healLeast, ns.db.hotMerge = 40, 3
	ns.Display:Clear()
	Wait(3)
	Drain(3)
	Check(#Texts("incoming") == 1 and In():find("|T689:", 1, true) and In():find("hidden30", 1, true), "below the limit too, and its ticks are one number: %s", In())
	-- (what goes off by itself has no such right)
	ns.Display:Clear()
	Wait(6)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(9), 32)
	Combat({ "player" }, "HEAL", "", Hide(11), 1)
	Line("SPELL_HEAL")
	Wait(.3)
	Check(In() == "", "another heal is still held to it: %s", In())
	Check(Out():find("|T1260201:", 1, true), "Touch of the Grave's hit is its own: %s", Out())
	Check(E:Drains(689) and not E:Drains(1260201) and not E:Drains(9858) and not E:Drains(9912), "what drains")
	-- What goes on for five ticks after a kill has its own name
	ns.char.healLeast, ns.db.hotMerge = 0, 0
	ns.Display:Clear()
	for i = 1, 3 do
		Combat({ "player" }, "HEAL", "", Hide(6), 1)
		Line("SPELL_PERIODIC_HEAL")
		Wait(2)
	end
	Check(In():find("|T1225472:", 1, true) and not In():find("|T1260201:", 1, true), "Thrill of Adventure: %s", In())
	-- Bloom comes with the last tick, on the same friend; somebody else heals them in the same frame
	ns.Display:Clear()
	Cast(9841, "Friend")
	for i = 1, 3 do Wait(1) end
	Combat({ "party1" }, "HEAL", "", Hide(901), 1)
	Combat({ "party1" }, "HEAL", "", Hide(301), 1)
	Line("SPELL_PERIODIC_HEAL")
	Combat({ "party1" }, "HEAL", "", Hide(77), 1)
	Line("SPELL_HEAL")
	Combat({ "party1" }, "HEAL", "", Hide(902), 1)
	Wait(.2)
	local all = Out()
	Check(#Texts("outgoing") == 2 and all:find("|T9841:%d+:%d+|t %+hidden301") and all:find("|T1328621:%d+:%d+|t %+hidden77"),
		"each line has the heal right before it: %s", all)
	-- Among strangers' hits a tick is the one before its line, what hits at once the one after
	ns.Display:Clear()
	Cast(6222)
	Wait(3)
	Combat(ALL, "WOUND", "", Hide(501), 32)
	Combat(ALL, "WOUND", "", Hide(41), 32)
	Line("SPELL_PERIODIC_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(502), 32)
	Wait(.2)
	Check(#Texts("outgoing") == 1 and Out():find("|T6222:%d+:%d+|t hidden41"), "the tick: %s", Out())
	ns.Display:Clear()
	Cast(707)
	Combat(ALL, "WOUND", "", Hide(503), 4)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(42), 4)
	Combat(ALL, "WOUND", "", Hide(504), 4)
	Wait(.2)
	Check(#Texts("outgoing") == 1 and Out():find("|T707:%d+:%d+|t hidden42"), "the hit at once: %s", Out())
	-- Life Tap's line is of what it takes from you: no stranger's hit goes with it
	ns.Display:Clear()
	Wait(4)
	Cast(1455)
	Line("SPELL_DAMAGE")
	Combat({ "player" }, "WOUND", "", Hide(60), 32)
	Combat(ALL, "WOUND", "", Hide(505), 32)
	Wait(.3)
	Check(#Texts("outgoing") == 0 and In():find("hidden60"), "Life Tap: %s", Out())
	-- What gives you back what it takes is known by the heal right after its hit: Touch of the Grave as a Shadow Bolt
	-- leaves, whose own hit lands a moment later
	ns.Display:Clear()
	Wait(4)
	Cast(705)
	Line("SPELL_DAMAGE")
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(9), 32)
	Combat({ "player" }, "HEAL", "", Hide(11), 1)
	Line("SPELL_HEAL")
	Wait(.2)
	Combat(ALL, "WOUND", "CRITICAL", Hide(80), 32)
	Wait(.5)
	Check(Out():find("|T1260201:%d+:%d+|t hidden9") and Out():find("|T705:%d+:%d+|t hidden80"), "the passive and the late missile: %s", Out())
	Check(In():find("%+hidden11 |T1260201:", 1), "and its heal: %s", In())
	-- The same on the beat of a heal over time that is on you
	ns.Display:Clear()
	Combat({ "player" }, "HEAL", "", Hide(6), 1)
	Line("SPELL_PERIODIC_HEAL")
	Wait(2 - 1 / 60)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(9), 32)
	Combat({ "player" }, "HEAL", "", Hide(12), 1)
	Line("SPELL_HEAL")
	Wait(.3)
	Check(In():find("%+hidden12 |T1260201:", 1), "a heal at once isn't one over time: %s", In())
	-- A curse that didn't take, and the pet's taunt
	ns.Display:Clear()
	Wait(3)
	Cast(6222)
	Line("SPELL_MISSED")
	Combat(ALL, "MISS", "", 0, 1)
	Wait(.3)
	Check(Out():find("|T6222:", 1, true), "its miss is its own: %s", Out())
	ns.Display:Clear()
	Wait(1)
	Fire("UNIT_SPELLCAST_SUCCEEDED", "pet", "cast3716", 3716)
	Line("SPELL_MISSED")
	Combat(ALL, "MISS", "", 0, 1)
	Wait(.3)
	Check(Out():find("|T3716:", 1, true), "the pet's too: %s", Out())
	-- The game stutters: the line comes a frame after its hit, a tenth of a second later
	ns.Display:Clear()
	Combat({ "player" }, "HEAL", "", Hide(7), 1)
	for _, f in ipairs(game.frames) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f, 1 / 60) end end
	now = now + .14
	Line("SPELL_PERIODIC_HEAL")
	Wait(.4)
	Check(In():find("hidden7", 1, true), "a hit from before a stutter: %s", In())
	-- A wand's shots land late; a tick beside one of them doesn't make it another wand
	ns.Display:Clear()
	E.shots = {}
	for i = 1, 4 do
		Line("RANGE_DAMAGE")
		Combat(ALL, "WOUND", "", Hide(20), 64)
		Wait(1.4)
	end
	Line("RANGE_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(4), 4)
	Line("SPELL_PERIODIC_DAMAGE")
	Wait(1.4)
	ns.Display:Clear()
	Line("RANGE_DAMAGE")
	Wait(.05)
	Combat(ALL, "WOUND", "", Hide(506), 4)
	Wait(.12)
	Combat(ALL, "WOUND", "", Hide(21), 64)
	Wait(.4)
	Check(#Texts("outgoing") == 1 and Out():find("hidden21", 1, true), "a late shot, of the wand's school: %s", Out())
	-- A demon strikes in two ways, half a second after its line or a good deal later
	for i = 1, 24 do
		Line("SWING_DAMAGE")
		Wait(i % 3 == 0 and .86 or .5)
		Combat(ALL, "WOUND", "", Hide(30), 1)
		Wait(2 - (i % 3 == 0 and .86 or .5))
	end
	local delays = E:BlowDelays(0) or {}
	Check(#delays == 2 and math.abs(delays[1] - .5) < .05 and math.abs(delays[2] - .86) < .05, "both are learnt: %s", table.concat(delays, " "))
	for _, late in ipairs({ .5, .86 }) do
		ns.Display:Clear()
		Line("SWING_DAMAGE")
		Wait(late)
		Combat(ALL, "WOUND", "", Hide(31), 1)
		Wait(.6)
		Check(#Texts("outgoing") == 1 and Out():find("hidden31", 1, true), "a blow after %s s: %s", late, Out())
	end
	-- Your pet is after another one than you are
	game.units.pet, game.units.pettarget = { guid = "Pet-1", name = "Pet" }, WOLF
	ns.Display:Clear()
	Wait(2)
	Line("SWING_DAMAGE")
	Wait(.5)
	Combat({ "nameplate1" }, "WOUND", "", Hide(32), 1)
	Wait(.6)
	Check(#Texts("outgoing") == 1 and Out():find("hidden32", 1, true), "your pet's blow on its own target: %s", Out())
	-- (a stranger strikes your target nearer to the usual moment)
	ns.Display:Clear()
	Wait(2)
	Line("SWING_DAMAGE")
	Wait(.5)
	Combat(ALL, "WOUND", "", Hide(507), 1)
	Wait(.03)
	Combat({ "nameplate1" }, "WOUND", "", Hide(33), 1)
	Wait(.6)
	Check(#Texts("outgoing") == 1 and Out():find("hidden33", 1, true), "and nobody else's: %s", Out())
	game.units.pet, game.units.pettarget = nil, nil
	-- Now and then a tick's line comes a frame after it. Off its beat it is somebody else's
	ns.Display:Clear()
	Cast(6222)
	Wait(3)
	Combat(ALL, "WOUND", "", Hide(43), 32)
	Line("SPELL_PERIODIC_DAMAGE")
	Wait(3 - 1 / 60)
	ns.Display:Clear()
	Combat(ALL, "WOUND", "", Hide(44), 32)
	Wait(1 / 120)
	Line("SPELL_PERIODIC_DAMAGE")
	Wait(.4)
	Check(#Texts("outgoing") == 1 and Out():find("hidden44", 1, true), "a tick's line one frame late: %s", Out())
	ns.Display:Clear()
	Wait(1)
	Combat(ALL, "WOUND", "", Hide(508), 32)
	Wait(1 / 120)
	Line("SPELL_PERIODIC_DAMAGE")
	Wait(.4)
	Check(#Texts("outgoing") == 0, "not a stranger's: %s", Out())
	-- The meter's total has to fit into the bars
	local M, subtracts, fights = ns.Meter, ns.Hidden.subtracts, G.InCombatLockdown
	ns.Hidden.subtracts, G.InCombatLockdown = true, function() return true end
	M.since = now - 60
	Check(M.Able(), "a minute into a fight the meter can be used")
	M.since = now - 700
	Check(not M.Able(), "after ten not")
	ns.Hidden.subtracts, G.InCombatLockdown = subtracts, fights
	db.merge, db.tickMerge, db.hotMerge, ns.char.healLeast = unpack(was)
	Clear()
end

---------------------------------------------------------------------------
-- A game that refuses one way or another
---------------------------------------------------------------------------
do
	local function Try(what, setup)
		ns, G = Relog(setup)
		Login()
		ns.char.healLeast = 200
		local E = ns.Engine
		for i = 1, 3 do
			E.Show({ kind = "damage", action = "WOUND", amount = Hide(i * 100), school = 8, unit = "a" }, "direct", 9912)
		end
		E.Show({ kind = "heal", action = "HEAL", amount = Hide(100), unit = "a" }, "heal", 9889)
		Wait(.1)
		local heal = table.remove(Texts("outgoing"), 1)
		local hits = Texts("outgoing")
		table.remove(hits, 1)
		ns.char.healLeast = 0
		ns.Display:Clear()
		return table.concat(hits, " "), heal, ns.Hidden
	end
	local hits, heal, H = Try("the second way to a limit", { noDivide = true })
	Check(heal == "" and H.way.name == "compare", "a limit by comparing: %s, %s", heal, H:Report())
	hits, heal, H = Try("pixels", { pixels = 1 })
	Check(hits:find("hidden600") and H.scale == .01, "bars at another scale: %s, %s", hits, H:Report())
	hits, heal, H = Try("rough bars", { rough = 1.7e-7 })
	Check(H.adds and H.subtracts, "bars as exact as the game's (841.69 for 841, four million long): %s", H:Report())
	hits, heal, H = Try("no bars", { noBars = true })
	Check(hits:find("hidden300.*hidden200.*hidden100") and not hits:find("(", 1, true), "no sums: every hit by itself: %s, %s", hits, H:Report())
	-- (it stops working in the middle of a fight)
	ns, G = Relog({})
	Login()
	game.noBars = true
	for i = 1, 3 do
		ns.Engine.Show({ kind = "damage", action = "WOUND", amount = Hide(i * 100), school = 8, unit = "a" }, "direct", 9912)
	end
	Wait(.1)
	hits = table.concat(Texts("outgoing"), " ")
	Check(hits:find("hidden300.*hidden200.*hidden100") and not ns.Hidden.adds, "no hit is lost when a sum fails: %s", hits)
end

---------------------------------------------------------------------------
-- The game's damage meter: your damage and nobody else's
---------------------------------------------------------------------------
do
	-- amount: what the meter has more for you, late: seconds after the hit (nil: at once)
	local function Meter(amount, late)
		local function Change()
			game.meter.total = game.meter.total + amount
			Fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, 0)
			Fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, game.meter.session)
		end
		if late then G.C_Timer.After(late, Change) else Change() end
	end
	local function Cast(spell)
		Fire("UNIT_SPELLCAST_SENT", "player", "Boar", "m" .. now, spell)
		Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "m" .. now, spell)
	end
	local function Begin(setup)
		setup.meter = setup.meter or { session = 7, total = 5000 }
		ns, G = Relog(setup)
		game.units = { player = ME }
		Login()
		Units()
		game.combat = true
	end
	local function Teach(late)
		for i = 1, 4 do
			Line("SPELL_DAMAGE")
			Combat(ALL, "WOUND", "", Hide(10), 8)
			Meter(10, late)
			Wait(1.4)
		end
		ns.Display:Clear()
	end

	Begin({})
	Check(ns.Hidden.subtracts, "differences of hidden amounts: %s", ns.Hidden:Report())
	Check(ns.Meter.on and not ns.Meter.known, "the meter is there, how fast it is isn't known yet: %s", ns.Meter:Report())
	Teach()
	Check(ns.Meter.known and ns.Meter.delay == 0, "it follows at once: %s", ns.Meter:Report())
	-- Yours is 321; somebody's looks the same and comes first
	Cast(9912)
	Combat(ALL, "WOUND", "", Hide(999), 8)
	Combat(ALL, "WOUND", "", Hide(888), 8)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(321), 8)
	Meter(321)
	Wait(.2)
	Check(#Texts("outgoing") == 1 and Out():find("|T9912", 1, true) and Out():find("hidden321"), "the number is the meter's, not a stranger's: %s", Out())
	ns.Display:Clear()
	-- Nothing of UNIT_COMBAT for it (the enemy has no nameplate)
	Cast(9912)
	Line("SPELL_DAMAGE")
	Meter(77)
	Wait(.5)
	Check(#Texts("outgoing") == 1 and Out():find("hidden77"), "a hit the game shows nowhere: %s", Out())
	ns.Display:Clear()
	-- Two of yours at once among others': one number for both
	Cast(9912)
	Line("SPELL_DAMAGE")
	Line("SPELL_PERIODIC_DAMAGE")
	for i = 1, 4 do Combat(ALL, "WOUND", "", Hide(1000 + i), 8) end
	Meter(300)
	Wait(.3)
	Check(#Texts("outgoing") == 1 and Out():find("hidden300") and Out():find("(2)", 1, true), "two that can't be told apart are one number: %s", Out())
	ns.Display:Clear()
	-- The same with ticks left out: the other one still shows
	ns.db.ticks = false
	Cast(9912)
	Line("SPELL_PERIODIC_DAMAGE")
	Line("SPELL_DAMAGE")
	for i = 1, 4 do Combat(ALL, "WOUND", "", Hide(1000 + i), 8) end
	Meter(310)
	Wait(.3)
	Check(#Texts("outgoing") == 1 and Out():find("hidden310"), "a tick left out takes no other hit along: %s", Out())
	ns.db.ticks = true
	ns.Display:Clear()
	-- Two of yours and nobody else's: each by itself
	Cast(9912)
	Line("SPELL_DAMAGE")
	Line("SPELL_PERIODIC_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(200), 8)
	Combat({ "nameplate1" }, "WOUND", "", Hide(50), 64)
	Meter(250)
	Wait(.3)
	Check(#Texts("outgoing") == 2 and Out():find("hidden200") and Out():find("hidden50"), "two that can only be yours: %s", Out())
	ns.Display:Clear()
	-- A blow with a spell set off by it, a stranger's blow beside yours
	for i = 1, 8 do
		Fire("PLAYER_SWING", 2, 0)
		Line("SWING_DAMAGE")
		Meter(40)
		Wait(.45)
		Combat(ALL, "WOUND", "", Hide(40), 1)
		Wait(1.5)
	end
	ns.Display:Clear()
	Fire("PLAYER_SWING", 2, 0)
	Line("SWING_DAMAGE")
	Meter(61)
	Wait(.44)
	Combat(ALL, "WOUND", "", Hide(700), 1)
	Wait(.02)
	Combat(ALL, "WOUND", "", Hide(61), 1)
	Wait(.4)
	Check(#Texts("outgoing") == 1 and Out():find("hidden61"), "a blow beside a stranger's: %s", Out())
	ns.Display:Clear()
	-- Others hit all the time: the meter changes, not for you
	local asked = game.meter.asked
	for i = 1, 30 do
		Combat(ALL, "WOUND", "", Hide(i), 8)
		Meter(0)
		Wait(.05)
	end
	Check(#Texts("outgoing") == 0 and game.meter.asked == asked, "others' hits show nothing and ask nothing")
	-- The next fight has a new session, that starts from nothing
	game.combat = false
	Wait(2)
	game.combat = true
	game.meter.session, game.meter.total = 8, 0
	Cast(9912)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(1), 8)
	Combat(ALL, "WOUND", "", Hide(2), 8)
	Meter(444)
	Wait(.2)
	Check(Out():find("hidden444"), "the first hit of the next fight: %s", Out())
	ns.Display:Clear()
	-- The meter stops: no number is lost
	Cast(9912)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(55), 8)
	Combat(ALL, "WOUND", "", Hide(56), 1)
	Wait(2)
	Check(#Texts("outgoing") <= 1, "one at most")
	ns.db.exact = false
	ns.Apply()
	Wait(.1)
	ns.Display:Clear()
	Cast(9912)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(57), 8)
	Wait(.3)
	Check(Out():find("hidden57"), "turned off, the engine's own number: %s", Out())
	ns.db.exact = true

	-- It stays known; and a meter that lags
	Begin({})
	Check(ns.Meter.known, "what it learnt is kept")
	ns.db.meter = {}
	ns.Apply()
	Teach(.4)
	Check(ns.Meter.known and math.abs(ns.Meter.delay - .4) < .03, "it follows after a while: %s", ns.Meter:Report())
	Cast(9912)
	Line("SPELL_DAMAGE")
	Meter(100, .4)
	Combat(ALL, "WOUND", "", Hide(1), 8)
	Combat(ALL, "WOUND", "", Hide(100), 8)
	Wait(.2)
	Cast(9912)
	Line("SPELL_DAMAGE")
	Meter(200, .4)
	Combat(ALL, "WOUND", "", Hide(2), 8)
	Combat(ALL, "WOUND", "", Hide(200), 8)
	ns.db.merge = 0
	Wait(.6)
	Check(#Texts("outgoing") == 2 and Texts("outgoing")[2]:find("hidden100") and Texts("outgoing")[1]:find("hidden200"), "each its own, a while later: %s", Out())
	ns.db.merge = .3
	ns.db.meter = {}

	-- No differences here: the engine's numbers
	Begin({ noGaps = true })
	Teach()
	Cast(9912)
	Line("SPELL_DAMAGE")
	Combat(ALL, "WOUND", "", Hide(58), 8)
	Meter(58)
	Wait(.3)
	Check(not ns.Hidden.subtracts and Out():find("hidden58"), "without differences: %s, %s", Out(), ns.Hidden:Report())
	ns.db.meter = {}
end

---------------------------------------------------------------------------
-- What works by itself
---------------------------------------------------------------------------
ns, G = Relog({ oil = 1783, known = {}, buffs = { 9910 } })
Login()
Units()
Line("DAMAGE_SHIELD")
Combat(ALL, "WOUND", "", Hide(22), 8)
Wait(.2)
Check(Texts("outgoing")[1] and Texts("outgoing")[1]:find("|T9910"), "Thorns by the buff on you")
Clear()
Line("SPELL_DAMAGE")
Combat(ALL, "WOUND", "", Hide(23), 1)
Wait(.3)
Check(Texts("outgoing")[1] and Texts("outgoing")[1]:find("|T8516"), "Windfury Totem by the enchant on the weapon: %s", tostring(Texts("outgoing")[1]))

---------------------------------------------------------------------------
-- The game's own numbers, turning it off
---------------------------------------------------------------------------
ns, G = Relog({ cvars = { floatingCombatTextCombatDamage_v2 = "1", CombatDamage = "0" } })
Login()
Check(game.cvars.floatingCombatTextCombatDamage_v2 == "0" and game.cvars.CombatDamage == "1", "the game's numbers hidden, its events on")
G.SlashCmdList.DCOMBATTEXT("")
Check(ns.DanpielUI.frame and ns.DanpielUI.frame:IsShown(), "/dct opens the settings")
for _, command in ipairs({ "test", "move", "move", "record", "record", "check" }) do G.SlashCmdList.DCOMBATTEXT(command) end
Wait(6)
do
	-- (every tab, every row of them)
	local n, opened = 0, 0
	for _, f in ipairs(game.frames) do
		if f.kind == "Button" and f.key and f.scripts.OnClick and ({ shown = 1, look = 1, areas = 1 })[f.key] then
			f.scripts.OnClick(f)
			opened = opened + 1
		end
	end
	Check(opened == 3, "three tabs: %d", opened)
	for _, area in ipairs({ "incoming", "healing", "notices", "outgoing" }) do
		for _, f in ipairs(game.frames) do if f.kind == "Button" and f.key == area then f.scripts.OnClick(f) end end
	end
	-- a row to pick from opens a menu
	local font
	for _, f in ipairs(game.frames) do
		if f.kind == "CheckButton" and f.label and f.label.text == "Font" and not font then font = f end
	end
	font.scripts.OnClick(font)
	Check(game.menu.Skurri and game.menu["The game's"], "the fonts are a menu")
	game.menu.Skurri()
	Check(ns.db.font == "Skurri" and font.value.text == "Skurri", "one is picked: %s", tostring(font.value.text))
	local sample = ns.Display.shown.outgoing[1]
	Check(sample and sample.fs.path:find("SKURRI"), "and a number shows it: %s", tostring(sample and sample.fs.path))
	game.menu["The game's"]()
	for _, f in ipairs(game.frames) do
		if f.kind == "Button" and f.value == "pop" then f.scripts.OnClick(f) end
	end
	Check(ns.db.outgoing.style == "pop", "a card picks how an area moves")
	ns.db.outgoing.style = "scroll"
	-- (every switch of the page, twice; those that open a menu do nothing by that)
	for _, f in ipairs(game.frames) do
		if f.kind == "CheckButton" and f.scripts.OnClick then
			n = n + 1
			f.scripts.OnClick(f)
			f.scripts.OnClick(f)
		end
	end
	Check(n >= 30, "the page has its switches: %d", n)
	for key, value in pairs(ns.DEFAULTS) do
		if type(value) == "boolean" then Check(ns.db[key] == value, "%s is as it was", key) end
	end
end
ns.db.enabled = false
ns.Apply()
Check(game.cvars.floatingCombatTextCombatDamage_v2 == "1", "turned off, the game's numbers are back")
Units()
Line("SPELL_DAMAGE")
Combat(ALL, "WOUND", "", Hide(1), 8)
Wait(.3)
Check(#Texts("outgoing") == 0, "turned off, nothing shows")
Fire("PLAYER_LOGOUT")
saved = G.Blizzard_CombatLog_Filters
Check(#saved.filters == 1 and saved.currentFilter == 1, "turned off, the log has its filter back")

---------------------------------------------------------------------------
-- Many healed at once, who they are hidden; and the record: the working copy keeps one by itself (Debug.lua),
-- the released one, which has no such file, from /dct record on
---------------------------------------------------------------------------
for _, filter in ipairs({ "another", "our own" }) do
	ns, G = Relog({ log = {} })
	Login()
	ns.db.enabled = true
	ns.Apply()
	Wait(.6)
	Check(ns.LogFilter.own == (filter == "our own"), "with %s filter", filter)
	game.units = { player = ME, party1 = FRIEND, party2 = { guid = "Player-3", name = "Third" }, partypet1 = { guid = "Pet-1", name = "Cat" } }
	G.UnitGUID = function(t) local u = game.units[t] return u and (t == "player" and u.guid or Hide(u.guid)) end
	G.UnitIsUnit = function() return Hide(0) end
	local working = ns.Record ~= nil
	if not working then G.SlashCmdList.DCOMBATTEXT("record") end
	Fire("UNIT_SPELLCAST_SENT", "player", "Friend", "wg", 1238215)
	Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "wg", 1238215)
	for _ = 1, 3 do
		Wait(1)
		for _, token in ipairs({ "party1", "partypet1", "player", "party2" }) do
			Line("SPELL_PERIODIC_HEAL")
			Fire("UNIT_COMBAT", token, "HEAL", "", Hide(100), 8)
		end
	end
	Wait(.1)
	Check(#Texts("outgoing") == 1 and Texts("outgoing")[1]:find("hidden900", 1, true), "each of them counts, %s filter: %s", filter, table.concat(Texts("outgoing"), " | "))
	Check(#Texts("incoming") == 1 and Texts("incoming")[1]:find("hidden300", 1, true), "and you, %s filter: %s", filter, tostring(Texts("incoming")[1]))
	Fire("UNIT_SPELLCAST_FAILED", "player", "x", 9841)
	Fire("UI_ERROR_MESSAGE", 1, Hide("Too far"))
	G.SlashCmdList.DCOMBATTEXT("record")
	Wait(.2)
	local log, kinds, bad = working and G.dCombatTextLog or ns.db.record, {}, nil
	for _, entry in ipairs(log) do
		if type(entry) ~= "string" or entry:find("Friend") or entry:find("hidden%d") then bad = entry end
		local kind = entry:sub(1, 1)
		kinds[kind] = (kinds[kind] or 0) + 1
	end
	Check(not bad, "no names, nothing hidden: %s", tostring(bad))
	Check(kinds.P >= 1 and kinds.C >= 1 and kinds.H >= 12 and kinds.S >= 12 and kinds.T >= 2, "all is on record")
	if working then
		Check(kinds.Z >= 2 and kinds.F == 2 and kinds.N == 1, "and what only the working copy keeps")
		Check(log.next == #log + 1, "one after the other")
		local before = #log
		ns, G = Relog()
		Login()
		Check(#G.dCombatTextLog > before, "and goes on after a /reload")
	else
		Check(ns.Record == nil, "/dct record stops it again")
	end
	if working and arg[2] then
		local f = assert(io.open(arg[2], "w"))
		f:write("\ndCombatTextLog = {\n")
		for i, entry in ipairs(G.dCombatTextLog) do f:write((("%q,\n"):format(entry):gsub("\t", "\\t"))) end
		f:write('["next"] = ', G.dCombatTextLog.next, ",\n}\n")
		f:close()
	end
end

---------------------------------------------------------------------------
-- How the areas move their texts
---------------------------------------------------------------------------
do
	ns, G = Relog({ db = {} })
	Login()
	local D, db = ns.Display, ns.db
	local WHITE = { 1, 1, 1 }
	local function X(text) return text.fs.point[4] end
	local function Y(text) return text.fs.point[5] end
	local function Add(area, crit) return D:Add(area, crit or false, WHITE, "%s", Hide(5)) end
	-- As the settings come: down, from the inner side of the box
	local one = Add("outgoing")
	Check(X(one) == 230 and Y(one) == 140 and one.fs.point[1] == "LEFT", "yours begin above, 230 to the right: %s %s", X(one), Y(one))
	Wait(1.5)
	Check(math.abs(Y(one) - 20) < 5 and one.fs.alpha == 1, "half way down after half the time: %s", Y(one))
	Wait(1.2)
	Check(one.fs.alpha < .6, "and fades: %s", one.fs.alpha)
	Wait(.4)
	Check(one.gone, "and is gone after 3 seconds")
	local other = Add("incoming")
	Check(X(other) == -230 and other.fs.point[1] == "RIGHT", "what is done to you to the left: %s", X(other))
	-- A crit stays beside them; the next ones above and below it
	Clear()
	local crits = {}
	for i = 1, 3 do crits[i] = Add("outgoing", true) end
	Check(X(crits[1]) == 216 and crits[1].fs.point[1] == "RIGHT" and Y(crits[1]) == 20, "a crit on your side of them: %s %s", X(crits[1]), Y(crits[1]))
	Wait(1)
	Check(Y(crits[1]) == 20 and Y(crits[2]) > 40 and Y(crits[3]) < 0, "stays there, each in its own place")
	Wait(.8)
	Check(crits[1].gone, "and goes")
	for i = 1, 30 do Add("outgoing", true) end
	Check(#D.shown.outgoing == 8, "as many as there is room for: %d", #D.shown.outgoing)
	Clear()
	-- One that turns out to be no crit goes with the others, unless it has stood there for a while
	local crit = Add("outgoing", true)
	Wait(.05)
	D:Change(crit, false, "%s", Hide(6))
	Check(crit.way == "scroll" and X(crit) == 230 and D.shown.outgoing[1] == crit and not D.shown.outgoing[2], "no crit after all: it joins the others")
	crit = Add("outgoing", true)
	Wait(.5)
	D:Change(crit, false, "%s", Hide(6))
	Check(crit.way == "held" and crit.size == 20, "too late: it stays")
	db.critAbove = true
	Check(Y(Add("outgoing", true)) > 140, "crits above the area")
	db.critHold = false
	Check(Add("outgoing", true).way == "scroll", "crits like all others")
	db.critHold, db.critAbove = true, false
	-- The other ways, on both sides and in the middle
	for _, area in ipairs(D.AREAS) do
		for _, way in ipairs(D.WAYS) do
			for _, align in ipairs({ "LEFT", "CENTER", "RIGHT" }) do
				Clear()
				db[area].style, db[area].align, db[area].curved, db[area].up = way, align, true, true
				local list = {}
				for i = 1, 6 do list[i] = Add(area, i == 6) Wait(.1) end
				local far = 0
				for _ = 1, 4 do
					Wait(.3)
					for _, text in ipairs(D.shown[area]) do
						far = math.max(far, math.abs(X(text) - db[area].x), math.abs(Y(text) - db[area].y))
						assert(X(text) == X(text) and text.fs.alpha >= 0 and text.fs.alpha <= 1)
					end
				end
				Check(far < 260, "%s %s %s stays near its area: %d", area, way, align, far)
				Wait(3)
				Check(#D.shown[area] == 0, "%s %s %s ends", area, way, align)
			end
		end
	end
	-- A number that grows goes on, whatever the way
	db.outgoing.style = "fountain"
	local text = Add("outgoing")
	text.hold = 2
	local p = 0
	for _ = 1, 10 do
		Wait(.5)
		D:Change(text, false, "%s", Hide(7))
		Check(not text.gone and text.p >= p, "it never goes back")
		p = text.p
	end
	Wait(2.1)
	Check(text.gone, "and ends")
	-- Size, opacity, letters
	ns, G = Relog({ db = { outgoing = { size = 150, alpha = 50 }, outline = "SHADOW", to = { outHeals = "healing" } } })
	Login()
	D, db = ns.Display, ns.db
	db.merge = 0
	ns.Engine.Show({ kind = "damage", action = "WOUND", flag = "", amount = Hide(12345), school = 8, unit = "a" }, "direct", 9912)
	Wait(1)
	text = D.shown.outgoing[1]
	for _, size in ipairs({ 8, 13, 20, 33, 60 }) do
		for _, crit in ipairs({ false, true }) do
			db.size = size
			local inline, factor = D:IconSize("|Tx:%d:%d|t", "incoming", crit, size)
			Check(math.abs(inline * factor - size) <= factor / 2 + .01 and inline * factor < size * 1.2, "letters of %d: the icon is %s", size, inline * factor)
		end
	end
	db.size = 20
	Check(text.fs.font == 30 and text.fs.alpha == .5 and text.fs.text == "|T9912:12:12|t hidden12.3k", "an area's own size: %s %s %s", text.fs.font, text.fs.alpha, text.fs.text)
	ns.Engine.Show({ kind = "heal", action = "HEAL", amount = Hide(500), unit = "b" }, "heal", 9889)
	Check(#D.shown.healing == 1 and #D.shown.outgoing == 1, "a kind goes where it is sent")
	db.to.outHeals = "nowhere"
	ns.Engine.Show({ kind = "heal", action = "HEAL", amount = Hide(500), unit = "b" }, "heal", 9889)
	Check(#D.shown.outgoing == 2, "or to its usual place")
	G.STRING_SCHOOL_SHADOW = "Shadow"
	ns.Incoming("WOUND", "", Hide(70), 32)
	Check(Texts("incoming")[1] == "-hidden70 Shadow", "the school of what hits you: %s", Texts("incoming")[1])
	db.schoolNames = false
	ns.Incoming("WOUND", "", Hide(70), 32)
	Check(Texts("incoming")[1] == "-hidden70", "or not")
	-- A crowded fight: no line touches another, as high as the game draws its icon
	Clear()
	db.to.outHeals, db.merge = "outgoing", .3
	db.outgoing.size, db.outgoing.alpha = 100, 100
	local tightest, seen = math.huge, 0
	for i = 1, 400 do
		if i % 5 == 0 then
			ns.Engine.Show({ kind = "damage", action = "WOUND", flag = i % 15 == 0 and "CRITICAL" or "", amount = Hide(100 + i), school = 8, unit = "a" },
				i % 2 == 0 and "direct" or "tick", ({ 9912, 9835, 10181, 10207 })[i % 4 + 1])
		end
		if i % 11 == 0 then
			ns.Engine.Show({ kind = "heal", action = "HEAL", flag = i % 33 == 0 and "CRITICAL" or "", amount = Hide(500), unit = "b" }, i % 2 == 0 and "heal" or "hot", 9858)
			ns.Incoming("WOUND", i % 22 == 0 and "CRITICAL" or "", Hide(90), 1)
		end
		Wait(1 / 60)
		for _, area in ipairs({ "outgoing", "incoming" }) do
			local list = D.shown[area]
			for n, one in ipairs(list) do
				for k = n + 1, #list do
					local two = list[k]
					if (one.way == "held") == (two.way == "held") then
						local function High(text)
							local icon = tonumber(text.fs.text:match("|T[^:]*:(%d+)")) or 0
							return math.max(text.fs.font, icon * text.fs.font / 12)
						end
						seen = seen + 1
						tightest = math.min(tightest, math.abs(Y(one) - Y(two)) - (High(one) + High(two)) / 2)
					end
				end
			end
		end
	end
	Check(seen > 1000 and tightest > 0, "no line over another: %s px between the closest of %d", tightest, seen)
	-- Ticks of damage within a second are one number
	Clear()
	db.merge = .3
	for i = 1, 4 do
		ns.Engine.Show({ kind = "damage", action = "WOUND", flag = "", amount = Hide(10), school = 8, unit = "u" .. i }, "tick", 9835)
		Wait(.25)
	end
	Check(#Texts("outgoing") == 1 and Texts("outgoing")[1]:find("hidden40", 1, true), "ticks add up for longer: %s", table.concat(Texts("outgoing"), " | "))
	D:Move(true)
	Check(D:Moving(), "the areas can be moved")
	D:Move(false)
	-- What the working copy's first settings had (Debug.lua brings them over; a released copy never had them)
	ns = Relog({ class = "WARLOCK", db = { addTicks = true, crit = 150, short = false, healLeast = 0 } })
	Login()
	if ns.Record then
		Check(ns.db.short and ns.db.addTicks == nil and ns.char.healLeast == 0, "the player's own values come in once; the limit isn't the warlock's")
		ns = Relog()
		Login()
		Check(ns.char.healLeast == 40 and ns.db.healLeast == nil, "it is the druid's: %s", tostring(ns.char.healLeast))
	else
		ns = Relog()
		Login()
	end
	ns.char.healLeast = 0
	ns = Relog()
	Login()
	Check(ns.char.healLeast == 0, "and only once")
	-- Each character has its own
	ns.char.healLeast = 70
	ns = Relog({ guid = "Player-7" })
	Login()
	Check(ns.char.healLeast == 0, "another character starts without a limit: %s", ns.char.healLeast)
	ns.char.healLeast = 5
	ns = Relog()
	Login()
	Check(ns.char.healLeast == 70, "and the first one keeps its own: %s", ns.char.healLeast)
end

---------------------------------------------------------------------------
-- No heal without an icon
---------------------------------------------------------------------------
do
	ns, G = Relog()
	Login()
	local third = { guid = "Player-3", name = "Third" }
	game.units = { player = ME, party1 = FRIEND, party2 = third }
	local function Cast(name, id)
		Fire("UNIT_SPELLCAST_SENT", "player", Hide(1), name, id)
		Fire("UNIT_SPELLCAST_SUCCEEDED", "player", name, id)
	end
	local function Tick(token)
		Line("SPELL_PERIODIC_HEAL")
		Fire("UNIT_COMBAT", token, "HEAL", "", Hide(100), 8)
		Wait(.05)
	end
	-- Rejuvenation on two, whom it goes to hidden; it lasts 15 s, though the tables say 12
	local start = now
	Cast("rejuv1", 9841)
	Wait(1)
	Cast("rejuv2", 9841)
	for i = 1, 5 do
		for n, token in ipairs({ "party1", "party2" }) do
			Wait(start + 3 * i + n - 1 - now)
			Clear()
			Tick(token)
			Check(Texts("outgoing")[1] and Texts("outgoing")[1]:find("T9841:", 1, true), "tick %d on %s has its icon: %s", i, token, tostring(Texts("outgoing")[1]))
		end
	end
	-- Somebody else's on you
	Clear()
	Fire("UNIT_COMBAT", "player", "HEAL", "", Hide(300), 1)
	Wait(.3)
	Check(Texts("incoming")[1] == "+hidden300 |A:roleicon-tiny-healer:12:12|a", "another's heal on you has the healer's cross: %s", tostring(Texts("incoming")[1]))
	Clear()
	game.noAtlas = true
	Fire("UNIT_COMBAT", "player", "HEAL", "", Hide(300), 1)
	Wait(.3)
	Check(Texts("incoming")[1] == "+hidden300", "none where the game hasn't got it: %s", tostring(Texts("incoming")[1]))
end

---------------------------------------------------------------------------
-- The button on the minimap
---------------------------------------------------------------------------
do
	ns, G = Relog()
	Login()
	ns.db.enabled = true
	ns.Apply()
	local button
	for _, f in ipairs(game.frames) do if f.name == "dCombatTextMinimapButton" then button = f end end
	Check(button and button.shown, "there is a button on the minimap")
	button.scripts.OnClick(button, "LeftButton")
	Check(ns.DanpielUI.frame and ns.DanpielUI.frame:IsShown(), "a click opens the settings")
	button.scripts.OnClick(button, "RightButton")
	for _, entry in ipairs({ "Settings", "Test", "Show the numbers", "Areas are locked", "Record a fight", "What works in this game" }) do
		Check(game.menu and game.menu[entry], "the menu has %s", entry)
	end
	game.menu["Show the numbers"]()
	Check(not ns.db.enabled and not game.menu["Show the numbers?"](), "the menu turns the numbers off")
	game.menu["Show the numbers"]()
	game.menu["Record a fight"]()
	Check(game.menu["Record a fight?"](), "and starts a recording")
	game.menu["Record a fight"]()
	Check(game.menu["Areas are locked?"](), "the areas are locked at first")
	game.menu["Areas are locked"]()
	Check(not game.menu["Areas are locked?"]() and ns.Display:Moving(), "the menu unlocks them")
	-- the button on each of the boxes, and the one in the settings
	local locks, own = {}, nil
	for _, f in ipairs(game.frames) do
		if f.kind == "Button" and f.label and f.label.text == "Lock the areas" then
			if f.parent.area then locks[#locks + 1] = f else own = f end
		end
	end
	Check(#locks == 4 and own, "a lock button on every area, and one in the settings: %d", #locks)
	locks[2].scripts.OnClick(locks[2])
	Check(not ns.Display:Moving() and not locks[1].parent.shown and own.label.text == "Unlock the areas", "one click locks all of them: %s", own.label.text)
	own.scripts.OnClick(own)
	Check(ns.Display:Moving() and locks[1].parent.shown and own.label.text == "Lock the areas", "the settings unlock them again")
	G.SlashCmdList.DCOMBATTEXT("lock")
	Check(not ns.Display:Moving(), "/dct lock too")
	game.menu["What works in this game"]()
	button.scripts.OnEnter(button)
	button.scripts.OnDragStart(button)
	Wait(.05)
	button.scripts.OnDragStop(button)
	Check(ns.db.minimap.minimapPos == 180 and not button.scripts.OnUpdate, "a drag moves it: %s", tostring(ns.db.minimap.minimapPos))
	ns.db.minimap.hide = true
	ns.MinimapButton()
	Check(not button.shown, "it can be hidden")
	ns.db.minimap.hide = false
	ns, G = Relog({ dbicon = {} })
	Login()
	Check(game.dbicon.key == "dCombatText" and game.dbicon.shown and game.dbicon.db == ns.db.minimap, "with LibDBIcon it is that one's button")
	game.dbicon.object.OnClick(G.Minimap, "RightButton")
	Check(game.menu and game.menu.Settings, "with the same menu")
end

---------------------------------------------------------------------------
-- Another one of its kind is on
---------------------------------------------------------------------------
ns, G = World({ loaded = { BattleTextForever = true } })
Login()
Wait(5)
Check(game.popup and game.popup[2] == "BattleTextForever", "it asks which to keep")
G.StaticPopupDialogs.DCOMBATTEXT_OTHER.OnAccept()
Check(game.disabled.BattleTextForever and game.reloaded, "yes: the other goes off, the interface reloads")

print(("RESULT passed=%d failed=%d"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
