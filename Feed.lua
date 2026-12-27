-- Brings the engine what the game tells: hits, the log's coloured lines, casts, swings, the target.
local _, ns = ...
local E, F, M = ns.Engine, ns.LogFilter, ns.Meter
local Feed = {}
ns.Feed = Feed

-- (values the game hides from addons: they can be drawn, not compared)
local secret = _G.issecretvalue or function() return false end
local function Readable(value)
	-- (asked first: even a comparison with nil is an error for a hidden value)
	if secret(value) then return nil end
	return value
end

local frame = CreateFrame("Frame")
Feed.frame = frame

---------------------------------------------------------------------------
-- Units: one key for each, whichever token an event names it by
---------------------------------------------------------------------------
local keys, families = {}, {}
local LASTING = { player = true, pet = true, party = true, raid = true, nameplate = true, target = true }
local count = 0

local function Family(token)
	local family = families[token]
	if not family then
		family = token:gsub("%d+", "")
		families[token] = family
	end
	return family
end

local function Guid(token) return Readable(UnitGUID(token)) end

local function UnitKey(token)
	local key = keys[token]
	if key then return key end
	local guid = Guid(token)
	if guid then
		key = guid == Guid("player") and E.me or guid
	else
		count = count + 1
		key = token .. ":" .. count
	end
	if LASTING[Family(token)] then keys[token] = key end
	return key
end

local function Forget(token)
	local key = keys[token]
	keys[token] = nil
	-- (a key that isn't the unit's own GUID is of no use once its token is gone)
	if key and key:find(":", 1, true) then E:UnitGone(key) end
end

-- The target is this unit, known by another key
local function TargetIs(key)
	local old = keys.target
	if not old or old == key then return end
	keys.target = key
	E:Rename(old, key)
	E:Target(key)
end

local function NewTarget()
	keys.target = nil
	if not UnitExists("target") then return E:Target(nil) end
	local key = UnitKey("target")
	E:Target(key)
	if Guid("target") then return end
	for token, plate in pairs(keys) do
		if Family(token) == "nameplate" then
			local ok, same = pcall(UnitIsUnit, "target", token)
			if ok and Readable(same) then return TargetIs(plate) end
		end
	end
end

---------------------------------------------------------------------------
-- Hits
---------------------------------------------------------------------------
local ACTIONS = { WOUND = true, HEAL = true, MISS = true, DODGE = true, PARRY = true, BLOCK = true, RESIST = true,
	IMMUNE = true, DEFLECT = true, ABSORB = true, EVADE = true, REFLECT = true }

-- One hit comes under each token its unit has (nameplate4, target, softenemy), one after the other in a frame
local last = { families = {} }
-- Tokens of these are never the same unit (a raid's are its party's too): five friends healed at once are five heals
local APART = { player = true, party = true, pet = true, partypet = true }
local function Again(now, token, action, flag, school)
	if last.at ~= now or last.action ~= action or last.flag ~= flag or last.school ~= school
		or last.families[Family(token)] then
		return false
	end
	local a, b = Guid(last.token), Guid(token)
	if a and b then
		if a ~= b then return false end
	else
		if APART[Family(last.token)] and APART[Family(token)] then return false end
		local ok, same = pcall(UnitIsUnit, last.token, token)
		if ok and Readable(same) == false then return false end
		if last.hostile ~= (UnitCanAttack("player", token) and true or false) then return false end
	end
	last.families[Family(token)] = true
	if token == "target" then TargetIs(last.key)
	elseif last.token == "target" then TargetIs(UnitKey(token)) end
	return true
end

local Wake

local function Hit(token, action, flag, amount, school)
	if not ACTIONS[action] then return end
	local now = GetTime()
	if Again(now, token, action, flag, school) then
		if ns.Record then ns.Record("A", now, token, action) end
		return
	end
	local hostile = token ~= "player" and UnitCanAttack("player", token) and true or false
	local key = UnitKey(token)
	last.at, last.token, last.key, last.action, last.flag, last.school = now, token, key, action, flag, school
	last.hostile = hostile
	wipe(last.families)
	last.families[Family(token)] = true
	if action == "HEAL" and hostile or action ~= "HEAL" and not hostile then
		if E:Past(now, action, school) then Wake() end
		if key ~= E.me then return end
		if ns.Record then ns.Record("I", now, action, flag or "-", school) end
		return ns.Incoming(action, flag, amount, school)
	end
	if ns.Record then ns.Record("H", now, key, action, flag or "-", school, hostile and 1 or 0) end
	E:Hit(now, key, action, flag, amount, school)
	Wake()
end

---------------------------------------------------------------------------
-- The log's lines
---------------------------------------------------------------------------
local OLD = Enum and Enum.CombatLogMessageOrder and Enum.CombatLogMessageOrder.Oldest or 1
local NOTICES = { interrupt = true, dispel = true, kill = true }

local function Line(_, r, g, b, order)
	if order == OLD or secret(r) then return end
	local kind = F:Kind(r, g, b)
	if not kind then return end
	Feed.lines = (Feed.lines or 0) + 1
	if NOTICES[kind] then return ns.Notice(kind) end
	local now = GetTime()
	if ns.Record then ns.Record("L", now, kind) end
	if kind == "swing" or kind == "swingMiss" then
		local has, unit = UnitExists("pet") and true or false, Guid("pettarget")
		E:Pet(has, unit)
		if ns.Record then ns.Record("Y", now, has and (unit or "-") or "none", keys.target or "-") end
	end
	local line = E:Line(now, kind)
	if line and line.category == "damage" then M:Line(now) end
	Wake()
end

---------------------------------------------------------------------------
-- Casts
---------------------------------------------------------------------------
local sent = {}   -- [cast] = the key of the unit it went to
local NAMED = { "player", "target", "mouseover", "focus", "pet" }

local function Named(name)
	for _, token in ipairs(NAMED) do
		if UnitExists(token) and Readable(UnitName(token)) == name then return UnitKey(token) end
	end
	local group = IsInRaid() and "raid" or "party"
	for i = 1, GetNumGroupMembers() do
		if UnitExists(group .. i) and Readable(UnitName(group .. i)) == name then return UnitKey(group .. i) end
	end
end

local function Harmful(spell)
	local known = E:Spell(spell)
	if not known then return true end
	for _, part in ipairs(known) do if part.heal or part.hot or part.shield then return false end end
	return true
end

local function Sent(_, target, cast, spell)
	if not Readable(cast) or not Readable(spell) then
		if ns.Record then ns.Record("P", GetTime(), spell, "hidden") end
		return
	end
	local name, key = Readable(target), nil
	if name and name ~= "" then
		key = Named(name) or Named(name:match("^[^-]+") or name)   -- (a player of another realm: Name-Realm)
	elseif Harmful(spell) and UnitExists("target") and UnitCanAttack("player", "target") then
		-- (whom it went to is hidden, or nobody was named: what hurts goes to the target)
		key = UnitKey("target")
	end
	sent[cast] = key
	if ns.Record then ns.Record("P", GetTime(), spell, key or "-", secret(target) and "hidden" or name and name ~= "" and "named" or "nobody") end
end

local function Succeeded(unit, cast, spell)
	if not Readable(spell) then return end
	local key
	if Readable(cast) then key, sent[cast] = sent[cast], nil end
	local now = GetTime()
	if ns.Record then ns.Record("C", now, spell, key or "-") end
	E:Cast(now, spell, unit ~= "pet" and key or nil)
end

---------------------------------------------------------------------------
-- What works by itself: read while you are out of a fight
---------------------------------------------------------------------------
local enchants, buffs, passives, items = {}, {}, {}, {}
local stale = {}

local function Add(list, spells)
	for _, spell in ipairs(spells or {}) do list[#list + 1] = spell end
end

local function ReadGear()
	wipe(enchants)
	wipe(items)
	local slots = Enum and Enum.WeaponSlot
	if C_Item and C_Item.GetWeaponEnchantInfo and slots then
		for _, slot in pairs(slots) do
			local ok, list = pcall(C_Item.GetWeaponEnchantInfo, slot)
			for _, info in ipairs(ok and type(list) == "table" and list or {}) do
				if info.hasEnchant and Readable(info.enchantID) then Add(enchants, E:EnchantSpells(info.enchantID)) end
			end
		end
	end
	for slot = 1, 19 do
		local link = Readable(GetInventoryItemLink("player", slot))
		local item, enchant = tostring(link):match("item:(%d+):(%d*)")
		if item then
			Add(items, E:ItemSpells(tonumber(item)))
			Add(enchants, E:EnchantSpells(tonumber(enchant) or 0))
		end
	end
end

local function ReadPassives()
	wipe(passives)
	local known = _G.IsPlayerSpell or C_SpellBook and C_SpellBook.IsSpellKnown
	for _, id in ipairs(known and E:Passives() or {}) do
		if known(id) then passives[#passives + 1] = id end
	end
end

local function ReadBuffs()
	wipe(buffs)
	for i = 1, 60 do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
		if not ok or type(aura) ~= "table" then return end
		local id = Readable(aura.spellId)
		if id and E:Spell(id) then buffs[#buffs + 1] = id end
	end
end

local waiting
local function Look()
	waiting = nil
	if stale.gear then ReadGear() end
	-- (in a fight the buffs and what you know may be hidden: later)
	if InCombatLockdown() then
		if not stale.gear then return end
		stale.gear = nil
	else
		if stale.passives then ReadPassives() end
		if stale.buffs then ReadBuffs() end
		wipe(stale)
	end
	E:Standing(GetTime(), enchants, buffs, passives, items)
end
local function Stale(what)
	stale[what] = true
	if not waiting then
		waiting = true
		C_Timer.After(.5, Look)
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local handlers = {
	UNIT_COMBAT = Hit,
	COMBAT_LOG_MESSAGE = Line,
	UNIT_SPELLCAST_SENT = Sent,
	UNIT_SPELLCAST_SUCCEEDED = Succeeded,
	UNIT_SPELLCAST_CHANNEL_STOP = function(_, _, spell)
		if Readable(spell) then E:ChannelStop(GetTime(), spell) end
	end,
	PLAYER_SWING = function(_, hand)
		if hand == 2 then return end
		if ns.Record then ns.Record("W", GetTime(), hand) end
		E:Swing(GetTime(), hand)
	end,
	PLAYER_TARGET_CHANGED = NewTarget,
	DAMAGE_METER_COMBAT_SESSION_UPDATED = function(...)
		M:Event("DAMAGE_METER_COMBAT_SESSION_UPDATED", ...)
		if M.on and M:Mine(GetTime()) then Wake() end
	end,
	DAMAGE_METER_RESET = function() M:Event("DAMAGE_METER_RESET") end,
	NAME_PLATE_UNIT_ADDED = function(token)
		Forget(token)
		UnitKey(token)
	end,
	NAME_PLATE_UNIT_REMOVED = Forget,
	GROUP_ROSTER_UPDATE = function()
		for token in pairs(keys) do
			local family = Family(token)
			if family == "party" or family == "raid" then keys[token] = nil end
		end
	end,
	UNIT_PET = function() keys.pet = nil end,
	PLAYER_REGEN_DISABLED = function()
		F:KeepOn()
		M.since = GetTime()
		ns.Notice("enter")
	end,
	PLAYER_REGEN_ENABLED = function()
		wipe(sent)
		Stale("buffs")
		ns.Notice("leave")
	end,
	PLAYER_ENTERING_WORLD = function()
		wipe(keys)
		F:KeepOn()
		Stale("gear")
		Stale("passives")
		Stale("buffs")
	end,
	PLAYER_EQUIPMENT_CHANGED = function() Stale("gear") end,
	WEAPON_ENCHANT_CHANGED = function() Stale("gear") end,
	SPELLS_CHANGED = function() Stale("passives") end,
	UNIT_AURA = function() if not InCombatLockdown() then Stale("buffs") end end,
}
local OWN = { UNIT_SPELLCAST_SENT = true, UNIT_SPELLCAST_SUCCEEDED = true, UNIT_SPELLCAST_CHANNEL_STOP = true, UNIT_PET = true, UNIT_AURA = true }

frame:SetScript("OnEvent", function(_, event, ...) handlers[event](...) end)

-- Each frame, only while something waits to be put together
local awake
local function Update()
	local now = GetTime()
	M:Update(now, E)
	E:Update(now)
	if E:Idle() then
		awake = nil
		frame:SetScript("OnUpdate", nil)
	end
end
function Wake()
	if awake then return end
	awake = true
	frame:SetScript("OnUpdate", Update)
end

function Feed:Start()
	if self.on then return end
	self.on = true
	for event in pairs(handlers) do
		-- (an event this client hasn't got is left out)
		if event == "UNIT_SPELLCAST_SUCCEEDED" then
			pcall(frame.RegisterUnitEvent, frame, event, "player", "pet")
		elseif OWN[event] then
			pcall(frame.RegisterUnitEvent, frame, event, "player")
		else
			pcall(frame.RegisterEvent, frame, event)
		end
	end
	F:KeepOn()
	-- The game turns the lines off when the log's tab goes out of sight
	local log = _G.COMBATLOG or _G.ChatFrame2
	if log and log.HookScript and not self.hooked then
		self.hooked = true
		log:HookScript("OnHide", function() if Feed.on then F:KeepOn() end end)
	end
	if C_Timer.NewTicker then
		self.ticker = C_Timer.NewTicker(5, function() if InCombatLockdown() then F:KeepOn() end end)
	end
	Stale("gear")
	Stale("passives")
	Stale("buffs")
end

function Feed:Stop()
	if not self.on then return end
	self.on = false
	frame:UnregisterAllEvents()
	frame:SetScript("OnUpdate", nil)
	awake = nil
	if self.ticker then self.ticker:Cancel() end
	E:Reset()
end
