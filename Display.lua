-- Draws the numbers. Four areas, each a box on the screen that moves its texts its own way:
--   scroll    one after the other from one end of the box to the other
--   pop       out of nowhere, somewhere in the box
--   fountain  thrown up and falling to the side
--   side      sliding away from the middle of the screen, in rows
-- and a critical hit by itself can stay still beside them ("held").
-- (The idea of these ways, of the crits that stay and of a look for each area is BattleText Forever's, by severd8;
-- the code is not.)
local _, ns = ...
local UI = ns.DanpielUI
local D = {}
ns.Display = D

local AREAS = { "outgoing", "incoming", "healing", "notices" }
D.AREAS = AREAS
D.WAYS = { "scroll", "pop", "fountain", "side" }
-- How wide a box is, and how much of the height and the time of the settings it has
local BOX = {
	outgoing = { wide = 150, high = 1, long = 1 }, incoming = { wide = 150, high = 1, long = 1 },
	healing = { wide = 220, high = .6, long = 1 }, notices = { wide = 220, high = .45, long = .7 },
}
local LINE = 1.2                     -- a line's height, in sizes of its letters
local MOST = 40                      -- texts in one area at most
local HOLD = 1.2                     -- a text that has just changed stays this long at least
local FADE_IN, FADE_OUT = .08, .25   -- parts of its time a text comes and goes in
local BEYOND = .15                   -- so much farther than the end goes what others push out, fading
local BOW = 60                       -- how far a curved way bends out
local HELD, HELD_FADE, HELD_GAP = 1.7, .4, 14   -- a crit that stays: how long, its last part, how far from the others
local SOON = .3                      -- one that turns out to be no crit joins the others, if it is no older

local host = CreateFrame("Frame", nil, UIParent)
host:SetAllPoints()
host:SetFrameStrata("HIGH")
host:EnableMouse(false)
D.host = host

local free = {}           -- FontStrings not in use
local shown = {}          -- of each area, the newest first
for _, area in ipairs(AREAS) do shown[area] = {} end
D.shown = shown

---------------------------------------------------------------------------
-- The boxes
---------------------------------------------------------------------------
local boxes = {}
-- An area's box as the settings have it now. away: which side is the outer one, 0 in the middle of the screen
local function Box(area)
	local all, db, part = ns.db, ns.db[area], BOX[area]
	local box = boxes[area] or {}
	boxes[area] = box
	box.db, box.wide, box.high = db, part.wide, math.floor(all.height * part.high + .5)
	box.time = part.long == 1 and all.time or math.max(1.5, all.time * part.long)
	box.away = db.x > 60 and 1 or db.x < -60 and -1 or 0
	-- (the side the texts stand at)
	box.edge = db.align == "LEFT" and -box.wide / 2 or db.align == "RIGHT" and box.wide / 2 or 0
	return box
end

---------------------------------------------------------------------------
-- Letters
---------------------------------------------------------------------------
-- The game's own fonts, where no other addon shares any (LibSharedMedia has these too)
local GAME_FONTS = {
	["Arial Narrow"] = { "Fonts\\ARIALN.TTF", "Fonts\\ARIALN.TTF" },
	["Friz Quadrata TT"] = { "Fonts\\FRIZQT__.TTF", "Fonts\\FRIZQT___CYR.TTF" },
	["Morpheus"] = { "Fonts\\MORPHEUS.TTF", "Fonts\\MORPHEUS_CYR.TTF" },
	["Skurri"] = { "Fonts\\SKURRI.TTF", "Fonts\\SKURRI_CYR.TTF" },
}
local LETTERS = ({ koKR = 0, zhCN = 0, zhTW = 0, ruRU = 2 })[GetLocale()] or 1
local function Shared()
	local stub = rawget(_G, "LibStub")
	local ok, media = pcall(function() return stub("LibSharedMedia-3.0", true) end)
	return ok and type(media) == "table" and media.Fetch and media or nil
end

-- The names to pick from ("" is the game's font for its language, and isn't among them)
function D:Fonts()
	local names, media = {}, Shared()
	local ok, list = pcall(function() return media:List("font") end)
	if ok and type(list) == "table" then
		for _, name in ipairs(list) do names[#names + 1] = name end
	elseif LETTERS > 0 then
		for name in pairs(GAME_FONTS) do names[#names + 1] = name end
	end
	table.sort(names)
	return names
end

local files = {}
local function File(name)
	if name == "" then return UI:FontPath() end
	if files[name] then return files[name] end
	local media = Shared()
	local ok, path = pcall(function() return media:Fetch("font", name, true) end)
	if not ok or type(path) ~= "string" then path = GAME_FONTS[name] and GAME_FONTS[name][LETTERS] end
	-- (not kept if there is none: the addon that shares it may still be loading)
	files[name] = path
	return path or UI:FontPath()
end

-- How big an area's text is
function D:Size(area, crit)
	local db = ns.db
	local size = db.size * db[area].size / 100
	if crit then size = size * db.critSize / 100 end
	return math.max(6, math.floor(size + .5))
end

local function Letters(fs, area, crit)
	local db = ns.db
	local size = D:Size(area, crit)
	local path = File(crit and db.critFont ~= "" and db.critFont or db.font)
	local outline = crit and db.critOutline or db.outline
	if fs.path ~= path or fs.size ~= size or fs.outline ~= outline then
		local flags = outline ~= "SHADOW" and outline or ""
		if not fs:SetFont(path, size, flags) then fs:SetFont(UI:FontPath(), size, flags) end
		fs:SetShadowColor(0, 0, 0, 1)
		local drop = outline == "SHADOW" and math.max(1, math.floor(size / 12 + .5)) or 0
		fs:SetShadowOffset(drop, -drop)
		fs.path, fs.size, fs.outline = path, size, outline
	end
	return size
end

-- An icon among the letters: the game multiplies the size asked for by that of the letters (a 20 among letters of
-- 20 is drawn some 33 high, and over the lines next to it). So what is asked for is what gives `want`: measured on an
-- icon by itself, else a twelfth of the letters' size for each unit.
local PROBE = 64
local probe
local factors = {}
function D:IconSize(markup, area, crit, want)
	local db = ns.db
	local size = self:Size(area, crit)
	local path = File(crit and db.critFont ~= "" and db.critFont or db.font)
	local key = markup:sub(1, 2) .. size .. path
	local factor = factors[key]
	if not factor then
		if not probe then
			probe = host:CreateFontString(nil, "OVERLAY")
			probe:SetWordWrap(false)
			probe:SetPoint("BOTTOMLEFT", host, "TOPRIGHT", 100, 100)
			probe:SetAlpha(0)
		end
		local ok, width = pcall(function()
			if not probe:SetFont(path, size, "") then probe:SetFont(UI:FontPath(), size, "") end
			probe:SetText(markup:format(PROBE, PROBE))
			return probe:GetStringWidth()
		end)
		if ok and type(width) == "number" and width > 0 then
			factor = width / PROBE
			factors[key] = factor
		else
			factor = size / 12
		end
	end
	return math.max(1, math.floor(want / factor + .5)), factor
end

---------------------------------------------------------------------------
-- The ways: how a text begins, and where it is (from the middle of the box; its x from the side the texts stand at)
---------------------------------------------------------------------------
local function Drop(list, i)
	local text = table.remove(list, i)
	text.gone = true
	text.fs:Hide()
	text.fs:SetText("")
	free[#free + 1] = text.fs
end

local begin, at = {}, {}

function begin.scroll(text, box, list)
	-- The ones before make room
	local floor = text.size * LINE
	for _, other in ipairs(list) do
		if other.way == "scroll" then
			if other.y >= floor then break end
			other.y = floor
			floor = floor + other.size * LINE
		end
	end
end
function at.scroll(text, box)
	local x = 0
	if box.db.curved and box.away ~= 0 then
		local half = 2 * math.min(1, text.y / box.high) - 1
		x = box.away * BOW * (1 - half * half)
	end
	local y = box.high / 2 - text.y
	return x, box.db.up and -y or y
end

function begin.pop(text, box, list)
	-- Of a few places the first one that is free, else the one farthest from the others
	local side = box.db.align == "LEFT" and 1 or box.db.align == "RIGHT" and -1 or 0
	local best
	for _ = 1, 8 do
		local x = side == 0 and (math.random() - .5) * box.wide * .6 or side * math.random() * box.wide * .35
		local y = (math.random() * .6 - .3) * box.high
		local room = 1
		for _, other in ipairs(list) do
			if other.way == "pop" then
				room = math.min(room, math.max(math.abs(other.top + 20 * other.p - y) / (text.size * LINE), math.abs(other.left - x) / (text.size * 4)))
			end
		end
		if not best or room > best then best, text.left, text.top = room, x, y end
		if room >= 1 then break end
	end
end
function at.pop(text) return text.left, text.top + 20 * text.p end

-- (from an area in the middle of the screen to both sides in turn)
local function Turn(box)
	box.turn = -(box.turn or -1)
	return box.away ~= 0 and box.away or box.turn
end
function begin.fountain(text, box)
	text.side, text.far = Turn(box), 60 + 55 * math.random()
end
function at.fountain(text, box)
	local p = text.p
	return text.side * text.far * p, box.high * (-.1 + 1.7 * p - 2.1 * p * p)
end

function begin.side(text, box, list)
	-- The first row that is free, else the one whose text has gone farthest
	local rows, busy = math.max(1, math.floor(box.high / (text.size * LINE))), {}
	for _, other in ipairs(list) do
		if other.way == "side" then busy[other.row] = math.min(busy[other.row] or 1, other.p) end
	end
	local best = 0
	for row = 0, rows - 1 do
		if not busy[row] then best = row break end
		if busy[row] > (busy[best] or 1) then best = row end
	end
	text.side, text.row = Turn(box), best
end
function at.side(text, box)
	return text.side * 140 * text.p, box.high / 2 - (text.row + .5) * text.size * LINE
end

function begin.held(text, box, list)
	local busy, oldest = {}, nil
	for i, other in ipairs(list) do
		if other.way == "held" then busy[other.row], oldest = true, i end
	end
	local row = 0
	while busy[row] do row = row + 1 end
	-- (as many as the box is high; one more takes the oldest one's place)
	if oldest and row >= math.max(1, math.floor(box.high / (text.size * LINE))) then
		row = list[oldest].row
		Drop(list, oldest)
	end
	text.row = row
	-- Beside the others, on the side of your character and growing towards it; above them where that side isn't free
	local align = box.db.align
	text.beside = not ns.db.critAbove and (align == "LEFT" and box.away == 1 or align == "RIGHT" and box.away == -1)
	if text.beside then text.point = align == "LEFT" and "RIGHT" or "LEFT" end
end
function at.held(text, box)
	local step = text.size * LINE
	if not text.beside then return 0, box.high / 2 + text.size * 1.2 + text.row * step end
	-- (from the middle: one up, one down, two up)
	local rows = math.ceil(text.row / 2)
	return -box.away * HELD_GAP, (text.row % 2 == 1 and rows or -rows) * step
end

---------------------------------------------------------------------------
-- Moving them
---------------------------------------------------------------------------
-- false: it is over
local function Draw(text, box, now)
	local left = text.ends - now
	local alpha = math.min(1, left / text.fade, (now - text.born) / text.rise)
	local beyond = (text.y / box.high - 1) / BEYOND
	if text.way == "scroll" and beyond > 0 then alpha = math.min(alpha, 1 - beyond) end
	if left <= 0 or beyond >= 1 then return false end
	local x, y = at[text.way](text, box)
	text.fs:SetPoint(text.point, host, "CENTER", box.db.x + box.edge + x, box.db.y + y)
	text.fs:SetAlpha(math.max(0, alpha) * box.db.alpha / 100)
	return true
end

local function Update(_, elapsed)
	local now, busy = GetTime(), false
	for _, area in ipairs(AREAS) do
		local list = shown[area]
		if list[1] then
			local box = Box(area)
			local step, floor = box.high / box.time * elapsed, 0
			for _, text in ipairs(list) do
				if text.way == "scroll" then
					-- (one that waits at the end is pushed out by those that follow)
					text.y = math.max(floor, math.min(text.y + step, math.max(text.y, box.high)))
					floor = text.y + text.size * LINE
				else
					-- (evenly to its end, and slower when that has been put off)
					local left = math.max(0, text.ends - now)
					text.p = text.p + (1 - text.p) * elapsed / (left + elapsed)
				end
			end
			for i = #list, 1, -1 do
				if not Draw(list[i], box, now) then Drop(list, i) end
			end
			busy = busy or list[1] ~= nil
		end
	end
	if not busy then
		D.running = false
		host:SetScript("OnUpdate", nil)
	end
end

-- Puts a text at its beginning, the newest of its area
local function Enter(text, now)
	local list, box = shown[text.area], Box(text.area)
	local way = text.crit and ns.db.critHold and "held" or box.db.style
	if not begin[way] then way = "scroll" end
	text.way, text.point, text.y, text.p, text.born = way, box.db.align, 0, 0, now
	local time = way == "held" and HELD or way == "pop" and math.max(1.2, box.time * .6) or box.time
	text.ends = now + time
	text.fade, text.rise = way == "held" and HELD_FADE or time * FADE_OUT, way == "held" and .001 or time * FADE_IN
	begin[way](text, box, list)
	table.insert(list, 1, text)
	text.fs:ClearAllPoints()
	text.fs:SetJustifyH(text.point)
	Draw(text, box, now)
end

-- A text in an area. The rest goes to SetFormattedText: hidden values may be among it.
-- (text.hold, if set: how long it stays after each change)
function D:Add(area, crit, color, format, ...)
	local list = shown[area]
	if #list >= MOST then Drop(list, #list) end
	local fs = table.remove(free)
	if not fs then
		fs = host:CreateFontString(nil, "OVERLAY")
		fs:SetWordWrap(false)
	end
	local text = { fs = fs, size = Letters(fs, area, crit), crit = crit, area = area }
	fs:SetTextColor(color[1], color[2], color[3])
	fs:SetFormattedText(format, ...)
	Enter(text, GetTime())
	fs:Show()
	if not self.running then
		self.running = true
		host:SetScript("OnUpdate", Update)
	end
	return text
end

-- Another content for a text that is still on its way (text.gone: it isn't)
function D:Change(text, crit, format, ...)
	if text.gone then return end
	local now = GetTime()
	if text.crit ~= crit then
		text.crit = crit
		text.size = Letters(text.fs, text.area, crit)
		if text.way == "held" and not crit and now - text.born <= SOON then
			local list = shown[text.area]
			for i, other in ipairs(list) do
				if other == text then table.remove(list, i) break end
			end
			Enter(text, now)
		end
	end
	text.fs:SetFormattedText(format, ...)
	text.ends = math.max(text.ends, now + (text.hold or HOLD))
end

---------------------------------------------------------------------------
-- In and out of combat: crossed swords over the notices
---------------------------------------------------------------------------
-- (the game's own pictures: the swords of its countdown, their white shape for the flash, a fine line)
local SWORDS, SHAPE, LINE_ART = "countdown-swords", "countdown-swords-glow", "plunderstorm-toast-swords-line"
local HIT = .16   -- when the swords have come down
local STAY, GO = { enter = 1.35, leave = 1.15 }, .5
local banner

local function Has(atlas)
	local ok, info = pcall(function() return C_Texture.GetAtlasInfo(atlas) end)
	return ok and type(info) == "table"
end

-- 0 before `from`, 1 after `to`, and slowing down in between
local function Ease(t, from, to)
	local p = math.max(0, math.min(1, (t - from) / (to - from)))
	return 1 - (1 - p) * (1 - p)
end

-- How it looks t seconds after its beginning: of the swords the scale, the opacity, and how far they are aside and up;
-- of the flash the scale and the opacity; of the words the scale, the opacity and how far up; the line's part
local moves = {}
function moves.enter(t)
	-- Down from above, a flash as they hit, a short shake
	local fall = math.min(1, t / HIT)
	local after = math.max(0, t - HIT)
	local spring = t < HIT and 0 or math.exp(-after * 11) * math.cos(after * 26)
	return 1 + 1.5 * (1 - fall * fall * fall) - .12 * spring, fall, 5 * spring * math.sin(after * 70), 0,
		1 + .55 * Ease(t, HIT, HIT + .45), t < HIT and 0 or .95 * (1 - Ease(t, HIT, HIT + .45)),
		1 + .5 * (1 - Ease(t, HIT, HIT + .16)), Ease(t, HIT, HIT + .12), 0,
		Ease(t, HIT, HIT + .35)
end
function moves.leave(t)
	-- There at once, lowered, a soft light
	return 1.08 - .14 * Ease(t, 0, .7), .85 * Ease(t, 0, .2), 0, .06 - .1 * Ease(t, .1, .9),
		1 + .2 * Ease(t, 0, .8), .4 * (1 - Ease(t, .05, .8)),
		1, Ease(t, .1, .35), -.12 * (1 - Ease(t, .1, .4)),
		1 - .55 * Ease(t, .1, 1)
end

local function DrawBanner(self, elapsed)
	self.t = self.t + elapsed
	local t, stay = self.t, STAY[self.kind]
	if t >= stay + GO then
		self:Hide()
		return
	end
	local size, gone = self.size, math.max(0, (t - stay) / GO)
	local scale, alpha, aside, up, flash, light, words, clear, above, line = moves[self.kind](t)
	self:SetAlpha((1 - gone) * ns.db.notices.alpha / 100)
	up = (up + .12 * gone) * size
	self.swords:SetSize(size * scale, size * scale)
	self.swords:SetPoint("CENTER", aside * size / 64, up)
	self.swords:SetAlpha(alpha)
	self.flash:SetSize(size * flash, size * flash)
	self.flash:SetPoint("CENTER", 0, up)
	self.flash:SetAlpha(light)
	-- (the words grow with their frame, and an offset with them)
	self.words:SetScale(words)
	self.words:SetPoint("TOP", self, "CENTER", 0, (-.5 * size + above * size) / words)
	self.words:SetAlpha(clear)
	self.line:SetWidth(math.max(1, size * 3.4 * line))
	self.line:SetAlpha(clear * .8)
end

-- Where it stands: on the notices' box, or under it where the screen ends
local function BannerPlace(size)
	local box = Box("notices")
	local half = (UIParent:GetHeight() or 768) / 2
	local over = box.db.y + box.high / 2 + size * 1.1
	if over + size * .5 > half then return box.db.x, box.db.y - box.high / 2 - size * .5 end
	return box.db.x, over
end

-- kind: enter or leave. false: this game hasn't got the pictures
function D:Banner(kind, color, text)
	if not banner then
		if not (Has(SWORDS) and Has(SHAPE)) then return false end
		banner = CreateFrame("Frame", nil, host)
		banner:SetSize(1, 1)
		banner.swords = banner:CreateTexture(nil, "ARTWORK")
		banner.swords:SetAtlas(SWORDS)
		banner.flash = banner:CreateTexture(nil, "OVERLAY")
		banner.flash:SetAtlas(SHAPE)
		banner.flash:SetBlendMode("ADD")
		banner.words = CreateFrame("Frame", nil, banner)
		banner.words:SetSize(1, 1)
		banner.text = banner.words:CreateFontString(nil, "OVERLAY")
		banner.text:SetWordWrap(false)
		banner.text:SetPoint("TOP")
		banner.line = banner.words:CreateTexture(nil, "ARTWORK")
		if Has(LINE_ART) then banner.line:SetAtlas(LINE_ART) else banner.line:SetColorTexture(1, 1, 1, .5) end
		banner.line:SetHeight(2)
		banner.line:SetPoint("TOP", banner.text, "BOTTOM", 0, -3)
		banner:SetScript("OnUpdate", DrawBanner)
		self.banner = banner
	end
	banner.kind, banner.t, banner.size = kind, 0, self:Size("notices") * 3.4
	Letters(banner.text, "notices", true)
	banner.text:SetText(text)
	banner.text:SetTextColor(color[1], color[2], color[3])
	banner.line:SetVertexColor(color[1], color[2], color[3])
	banner.flash:SetVertexColor(color[1], color[2], color[3])
	banner.swords:SetDesaturated(kind == "leave")
	local x, y = BannerPlace(banner.size)
	banner:ClearAllPoints()
	banner:SetPoint("CENTER", host, "CENTER", x, y)
	banner:Show()
	DrawBanner(banner, 0)
	return true
end

function D:Clear()
	for _, area in ipairs(AREAS) do
		for i = #shown[area], 1, -1 do Drop(shown[area], i) end
	end
	if banner then banner:Hide() end
end

---------------------------------------------------------------------------
-- Moving the areas
---------------------------------------------------------------------------
local movers

function D:Title(area)
	local L = ns.L
	return ({ outgoing = L["What you do"], incoming = L["What is done to you"], healing = L["Healing"], notices = L["Notices"] })[area]
end

-- Whether anything shows in an area
function D:Used(area)
	if area == "notices" then return true end
	for _, to in pairs(ns.db.to) do
		if to == area then return true end
	end
	return false
end

local function Place(mover)
	local box = Box(mover.area)
	mover:SetSize(box.wide, box.high)
	mover:ClearAllPoints()
	mover:SetPoint("CENTER", UIParent, "CENTER", box.db.x, box.db.y)
end

local function Mover(area)
	local mover = CreateFrame("Frame", nil, UIParent)
	mover.area = area
	mover:SetFrameStrata("DIALOG")
	UI:Box(mover, { .03, .02, .02, .55 }, UI.style.buttonBorderHover)
	mover.label = UI:Label(mover, 13)
	mover.label:SetPoint("TOP", 0, -8)
	mover.label:SetText(D:Title(area))
	-- (on every one of them, so that it is at hand wherever the last was put)
	mover.lock = UI:Button(mover, ns.L["Lock the areas"], BOX[area].wide - 16, function() D:Move(false) end)
	mover.lock:SetPoint("BOTTOM", 0, 8)
	mover:SetMovable(true)
	mover:SetClampedToScreen(true)
	mover:EnableMouse(true)
	mover:RegisterForDrag("LeftButton")
	mover:SetScript("OnDragStart", mover.StartMoving)
	mover:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local x, y = self:GetCenter()
		local ux, uy = UIParent:GetCenter()
		if x and ux then
			ns.db[area].x, ns.db[area].y = math.floor(x - ux + .5), math.floor(y - uy + .5)
		end
		Place(self)
		if D.Moved then D.Moved(area) end
	end)
	return mover
end

local moving = false
function D:Moving() return moving end

function D:Move(on)
	moving = on and true or false
	if on and not movers then
		movers = {}
		for i, area in ipairs(AREAS) do movers[i] = Mover(area) end
	end
	for _, mover in ipairs(movers or {}) do
		Place(mover)
		mover:SetShown(moving and self:Used(mover.area))
	end
	-- (the settings' own button says what it would do now)
	if self.Locked then self.Locked() end
end
-- (the settings have changed)
function D:Placed() if moving then self:Move(true) end end
