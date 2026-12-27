local ADDON, ns = ...
local L, D, F, H = ns.L, ns.Display, ns.LogFilter, ns.Hidden
local UI = ns.DanpielUI

local page
local TABS = { "shown", "look", "areas" }
local COLUMN, GAP = 322, 16
local TOP, BOTTOM = 40, 522   -- where a tab's rows begin, and where the buttons under them are

-- A number typed by hand: within its limits, or as it was. of(): the table it is in
local function Number(of, key, least, most, whole, changed)
	return function() return of()[key] end, function(text)
		local n = tonumber((text:gsub(",", ".")))
		if not n then return end
		of()[key] = math.min(most, math.max(least, whole and math.floor(n + .5) or n))
		if changed then changed() end
	end
end

-- A row with one of several values: a click opens the list. list(): { { value, its name }, ... }
local function Pick(parent, title, list, get, set)
	local row = UI:Setting(parent, 34)
	row.label:SetText(title)
	function row.Refresh()
		local now = get()
		local name = tostring(now)
		for _, one in ipairs(list()) do if one[1] == now then name = one[2] end end
		row:Display(false, name)
	end
	local function Take(value)
		set(value)
		row.Refresh()
	end
	row:SetScript("OnShow", row.Refresh)
	row:SetScript("OnClick", function()
		row.Refresh()
		if InCombatLockdown() then return end
		local all = list()
		if MenuUtil and MenuUtil.CreateContextMenu then
			MenuUtil.CreateContextMenu(row, function(_, root)
				if #all > 20 and root.SetScrollMode then root:SetScrollMode(420) end
				for _, one in ipairs(all) do
					root:CreateRadio(one[2], function() return get() == one[1] end, function() Take(one[1]) end)
				end
			end)
			return
		end
		-- (no menus: the next one)
		local at = 0
		for i, one in ipairs(all) do if one[1] == get() then at = i end end
		Take(all[at % #all + 1][1])
	end)
	return row
end

-- Two columns of rows on a frame; rows.all are brought up to date by Refresh
local function Rows(parent, top)
	local rows = { side = 0, y = top, stripe = 0, all = {} }
	local function Put(row, wide)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", rows.side * (COLUMN + GAP), -rows.y)
		row:SetWidth(wide and 2 * COLUMN + GAP or COLUMN)
		return row
	end
	local function Row(row, refresh)
		rows.stripe = rows.stripe + 1
		Put(row):SetStripe(rows.stripe)
		rows.y = rows.y + 34
		rows.all[#rows.all + 1] = refresh
		return row
	end
	function rows.Column(side, y) rows.side, rows.y, rows.stripe = side, y, 0 end
	function rows.Section(text, wide)
		rows.stripe = 0
		Put(UI:Section(parent, text), wide)
		rows.y = rows.y + 34
	end
	function rows.Switch(title, of, key, changed)
		local function Get() return of()[key] end
		local row = UI:Switch(parent, title, Get, function(on)
			of()[key] = on
			if changed then changed() end
		end)
		return Row(row, function() row:Display(Get()) end)
	end
	function rows.Edit(title, of, key, least, most, whole, changed)
		local get, set = Number(of, key, least, most, whole, changed)
		local row = UI:Edit(parent, title, get, set, 70)
		return Row(row, function() row:Refresh() end)
	end
	function rows.Pick(title, list, of, key, changed)
		local row = Pick(parent, title, list, function() return of()[key] end, function(value)
			of()[key] = value
			if changed then changed() end
		end)
		return Row(row, row.Refresh)
	end
	function rows.Refresh()
		for _, refresh in ipairs(rows.all) do refresh() end
	end
	return rows
end

local function DB() return ns.db end
local function Fonts(first)
	return function()
		local list = { { "", first } }
		for _, name in ipairs(D:Fonts()) do list[#list + 1] = { name, name } end
		return list
	end
end
local function Outlines()
	return { { "", L["None"] }, { "OUTLINE", L["Thin"] }, { "THICKOUTLINE", L["Thick"] }, { "SHADOW", L["Shadow"] } }
end
local function Sides() return { { "LEFT", L["Left"] }, { "CENTER", L["Middle"] }, { "RIGHT", L["Right"] } } end
local AREA_NAMES = { outgoing = L["Right of you"], incoming = L["Left of you"], healing = L["Below you"], notices = L["Above you"] }
local function Areas()
	local list = {}
	for i, area in ipairs(D.AREAS) do list[i] = { area, AREA_NAMES[area] } end
	return list
end

-- What the ways to move look like: { x, y, width, alpha } of a few texts
local PREVIEWS = {
	scroll = { { 30, 2, 40, .7 }, { 30, 14, 34, .5 }, { 30, 26, 44, .3 }, { 30, 38, 36, .12 } },
	pop = { { 8, 20, 30, .3 }, { 52, 6, 38, .7 }, { 44, 34, 32, .5 }, { 16, 4, 20, .15 } },
	fountain = { { 6, 30, 22, .7 }, { 24, 10, 22, .55 }, { 48, 4, 22, .4 }, { 70, 16, 22, .25 }, { 80, 38, 22, .12 } },
	side = { { 4, 6, 34, .7 }, { 30, 18, 34, .45 }, { 56, 30, 34, .25 }, { 10, 42, 34, .6 } },
}
local function Preview(way)
	return function(canvas)
		for i, bar in ipairs(PREVIEWS[way]) do UI:PreviewBar(canvas, bar[1], bar[2], bar[3], 6, bar[4], i == 1) end
	end
end

local function MakeShown(frame)
	local rows = Rows(frame, TOP)
	rows.Section(L["What you do"])
	rows.Switch(L["Damage"], DB, "outDamage")
	rows.Switch(L["Damage over time"], DB, "ticks")
	rows.Switch(L["Healing"], DB, "outHeals")
	rows.Switch(L["Healing over time"], DB, "hots")
	rows.Section(L["What is done to you"])
	rows.Switch(L["Damage"], DB, "inDamage")
	rows.Switch(L["Healing"], DB, "inHeals")
	rows.Section(L["Notices"])
	rows.Switch(L["In and out of combat"], DB, "combat")
	rows.Switch(L["Combat as text only, without the swords"], DB, "combatText", function()
		-- (to see what it is like)
		D:Clear()
		ns.Notice("enter")
	end)
	rows.Switch(L["Your interrupts and dispels"], DB, "interrupts")
	rows.Switch(L["Your killing blows"], DB, "kills")
	rows.Column(1, TOP)
	rows.Section(L["Amounts"])
	rows.Edit(L["Add up hits and heals within, seconds (0: off)"], DB, "merge", 0, 10)
	rows.Edit(L["Add up ticks of damage within, seconds"], DB, "tickMerge", 0, 10)
	rows.Edit(L["Add up healing ticks within, seconds (0: off)"], DB, "hotMerge", 0, 15)
	rows.Edit(L["Hide heals below (this character)"], function() return ns.char end, "healLeast", 0, 100000, true)
	rows.Switch(L["Your damage by the game's meter"], DB, "exact", function()
		ns.Meter:Start(ns.db.enabled and ns.db.exact)
		page.Refresh()
	end)
	rows.Section(L["Addon"])
	rows.Switch(L["Show the numbers"], DB, "enabled", ns.Apply)
	rows.Switch(L["Hide the game's own numbers"], DB, "hideGame", ns.GameNumbers)
	-- (LibDBIcon's own key says the opposite)
	local button = setmetatable({}, { __index = function() return not ns.db.minimap.hide end,
		__newindex = function(_, _, on) ns.db.minimap.hide = not on end })
	rows.Switch(L["Button on the minimap"], function() return button end, "shown", ns.MinimapButton)
	return rows
end

local function MakeLook(frame)
	local rows = Rows(frame, TOP)
	local function Plain() ns.Sample("outgoing") end
	local function Crit() ns.Sample("outgoing", true) end
	rows.Section(L["Letters"])
	rows.Pick(L["Font"], Fonts(L["The game's"]), DB, "font", Plain)
	rows.Pick(L["Outline"], Outlines, DB, "outline", Plain)
	rows.Edit(L["Font size"], DB, "size", 8, 60, true, Plain)
	rows.Switch(L["Short numbers"], DB, "short")
	rows.Switch(L["Spell names"], DB, "names")
	rows.Switch(L["Colour by magic school"], DB, "schools")
	rows.Switch(L["Damage to you: the school's name"], DB, "schoolNames")
	rows.Section(L["Motion"])
	rows.Edit(L["Seconds on screen"], DB, "time", 1, 10)
	rows.Edit(L["Way across, pixels"], DB, "height", 60, 800, true, function() D:Placed() end)
	rows.Column(1, TOP)
	rows.Section(L["Critical hits"])
	rows.Pick(L["Font"], Fonts(L["As the others"]), DB, "critFont", Crit)
	rows.Pick(L["Outline"], Outlines, DB, "critOutline", Crit)
	rows.Edit(L["Size, % of the others"], DB, "critSize", 100, 300, true, Crit)
	rows.Switch(L["Stay in one place"], DB, "critHold", Crit)
	rows.Switch(L["Above the area, not beside it"], DB, "critAbove", Crit)
	rows.Section(L["Icons"])
	rows.Switch(L["Damage: spell icons"], DB, "damageIcons")
	rows.Switch(L["Healing: spell icons"], DB, "healIcons")
	rows.Switch(L["Cut off the icons' borders"], DB, "cropIcons")
	return rows
end

local function MakeAreas(frame)
	local rows = Rows(frame, TOP + 8)
	local area = "outgoing"
	local function Of() return ns.db[area] end
	local function Sample()
		D:Placed()
		ns.Sample(area)
	end
	local names, tabs = {}, nil
	for i, one in ipairs(Areas()) do names[i] = one end
	tabs = UI:Tabs(frame, names, function(key)
		area = key
		tabs:Select(key)
		rows.Refresh()
	end)
	tabs.frame:SetPoint("TOPLEFT", 0, -TOP)
	tabs:Select(area)
	local ways = {}
	local titles = { scroll = L["Column"], pop = L["Pop up"], fountain = L["Fountain"], side = L["Sideways"] }
	for i, way in ipairs(D.WAYS) do ways[i] = { value = way, title = titles[way], draw = Preview(way) } end
	local choice = UI:Choice(frame, L["Motion"], ways, function() return Of().style end, function(way)
		Of().style = way
		Sample()
	end)
	choice:SetPoint("TOPLEFT", 0, -TOP - 38)
	choice:SetWidth(2 * COLUMN + GAP)
	rows.all[1] = choice.Refresh
	local top = TOP + 38 + 104
	rows.Column(0, top)
	rows.Pick(L["Texts stand at the"], Sides, Of, "align", Sample)
	rows.Switch(L["Column: upwards"], Of, "up", Sample)
	rows.Switch(L["Column: bent outwards"], Of, "curved", Sample)
	rows.Switch(L["Icon after the number"], Of, "iconAfter")
	rows.Column(1, top)
	rows.Edit(L["Size, %"], Of, "size", 50, 200, true, Sample)
	rows.Edit(L["Opacity, %"], Of, "alpha", 10, 100, true, Sample)
	rows.Edit(L["From the middle of the screen: right"], Of, "x", -2000, 2000, true, Sample)
	rows.Edit(L["From the middle of the screen: up"], Of, "y", -1200, 1200, true, Sample)
	top = top + 4 * 34
	rows.Column(0, top)
	rows.Section(L["Where it shows"], true)
	local function To() return ns.db.to end
	local function Moved() D:Placed() end
	rows.Pick(L["Your damage"], Areas, To, "outDamage", Moved)
	rows.Pick(L["Your healing"], Areas, To, "outHeals", Moved)
	rows.Column(1, top + 34)
	rows.Pick(L["Damage to you"], Areas, To, "inDamage", Moved)
	rows.Pick(L["Healing on you"], Areas, To, "inHeals", Moved)
	D.Moved = rows.Refresh
	return rows
end

local function Make(host)
	page = { tabs = {} }
	local titles = { shown = L["What is shown"], look = L["Look"], areas = L["Areas"] }
	local make = { shown = MakeShown, look = MakeLook, areas = MakeAreas }
	local items = {}
	for i, key in ipairs(TABS) do items[i] = { key, titles[key] } end
	-- (a tab's rows are made when it is first opened)
	function page.Open(key)
		page.open = key
		page.bar:Select(key)
		for _, tab in pairs(page.tabs) do tab.frame:Hide() end
		local tab = page.tabs[key]
		if not tab then
			tab = { frame = CreateFrame("Frame", nil, host) }
			tab.frame:SetAllPoints()
			page.tabs[key] = tab
			tab.rows = make[key](tab.frame)
		end
		tab.frame:Show()
		tab.rows.Refresh()
	end
	page.bar = UI:Tabs(host, items, page.Open)
	page.bar.frame:SetPoint("TOPLEFT", 0, 0)

	page.move = UI:Button(host, "", 160, function() D:Move(not D:Moving()) end)
	page.move:SetPoint("TOPLEFT", 0, -BOTTOM)
	page.test = UI:Button(host, L["Test"], 160, function() ns.Test() end)
	page.test:SetPoint("TOPLEFT", 170, -BOTTOM)
	page.fix = UI:Button(host, "", 220, function()
		if ns.Other() then ns.OnlyThis() else ReloadUI() end
	end)
	page.fix:SetPoint("TOPRIGHT", host, "TOPLEFT", 2 * COLUMN + GAP, -BOTTOM)
	page.note = UI:Label(host, 12, UI.style.textDim[4])
	page.note:SetPoint("TOPLEFT", 2, -BOTTOM - 36)
	page.note:SetWidth(2 * COLUMN + GAP - 4)
	page.note:SetWordWrap(true)

	function page.Refresh()
		page.move:SetLabel(D:Moving() and L["Lock the areas"] or L["Unlock the areas"])
		local other, title = ns.Other()
		F:Read()
		local note, fix
		if other then
			note = L["%s is on too: every number shows twice."]:format(title)
			fix = L["Keep only dBattleText"]
		elseif not F.own then
			note = L["The Combat Log runs another filter, so your hits are told from others' only roughly. The addon's own filter comes in with a reload."]
			fix = L["Reload"]
		elseif H.checked and not (H.adds and H.way and H.subtracts) then
			note = L["This version of the game doesn't let hidden amounts be added up, limited or subtracted, so some of these settings do nothing. /dbt check says which."]
		elseif ns.Meter.on and ns.Meter.known then
			note = L["Your damage comes from the game's own damage meter, which counts you alone: nobody else's hits get in."]
		elseif ns.Meter.on then
			note = L["The addon is still learning how soon the game's damage meter follows your hits: hit something a few times. Until then, somebody else's hit at the same moment can pass for yours."]
		else
			note = L["In a crowd, somebody else's hit of the same kind at the same moment can pass for yours."]
		end
		page.note:SetText(note)
		page.fix:SetShown(fix ~= nil)
		page.fix:SetLabel(fix or "")
	end
end

local function Page(host)
	if not page then
		Make(host)
		D.Locked = page.Refresh
	end
	page.Open(page.open or "shown")
	page.Refresh()
end
UI:Register(ADDON, L["Battle text"], Page, { icon = "ability_warrior_savageblow" })

SLASH_DBATTLETEXT1 = "/dbt"
SLASH_DBATTLETEXT2 = "/dbattletext"
-- What /dbt <word> does, and the menu of the button on the minimap
ns.Commands = {
	settings = function() UI:Menu(ADDON) end,
	test = function() ns.Test() end,
	move = function() D:Move(not D:Moving()) end,
	lock = function() D:Move(false) end,
	record = function() ns.ToggleRecord() end,
	check = function() H:Check(function() ns.Say(H:Report() .. "; " .. ns.Meter:Report()) end) end,
}
SlashCmdList.DBATTLETEXT = function(text)
	local command = ns.Commands[(text or ""):lower():match("^%s*(%S*)")] or ns.Commands.settings
	command()
end
dBattleText_OnAddonCompartmentClick = function() ns.Commands.settings() end
