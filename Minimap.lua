-- The button on the minimap's edge: a click opens the settings, a right-click a menu, a drag moves it. Through
-- LibDBIcon when another addon brought it (minimap button bars gather its buttons), else one of its own.
-- Where it is and whether it shows: dBattleTextDB.minimap, with LibDBIcon's own keys.
local ADDON, ns = ...
local L, D = ns.L, ns.Display
local ICON = "Interface\\AddOns\\dBattleText\\Media\\icon"

local button   -- ours, when LibDBIcon isn't there
local icon     -- LibDBIcon, when it is

local function Menu(owner)
	local commands = ns.Commands
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return commands.settings() end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("dBattleText")
		root:CreateButton(L["Settings"], function() commands.settings() end)
		root:CreateButton(L["Test"], function() commands.test() end)
		root:CreateDivider()
		root:CreateCheckbox(L["Show the numbers"], function() return ns.db.enabled end, function()
			ns.db.enabled = not ns.db.enabled
			ns.Apply()
		end)
		root:CreateCheckbox(L["Areas are locked"], function() return not D:Moving() end, function() commands.move() end)
		root:CreateCheckbox(L["Record a fight"], function() return ns.Record ~= nil end, function() commands.record() end)
		root:CreateButton(L["What works in this game"], function() commands.check() end)
	end)
end

local function Click(self, mouse)
	if mouse == "RightButton" then Menu(self) else ns.Commands.settings() end
end

local function Tooltip(tooltip)
	tooltip:AddLine("dBattleText", 1, .82, 0)
	tooltip:AddLine(L["Click: settings"], .9, .9, .9)
	tooltip:AddLine(L["Right-click: menu"], .9, .9, .9)
	tooltip:AddLine(L["Drag: move it round the minimap"], .6, .6, .6)
end

-- Its place on the edge of a round minimap or a square one
local function Place()
	local angle = math.rad(ns.db.minimap.minimapPos)
	local x, y = math.cos(angle), math.sin(angle)
	if GetMinimapShape and GetMinimapShape() == "SQUARE" then
		local most = math.max(math.abs(x), math.abs(y))
		x, y = x / most, y / most
	end
	local radius = Minimap:GetWidth() / 2 + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", x * radius, y * radius)
end

local function Drag()
	local cx, cy = Minimap:GetCenter()
	local scale = Minimap:GetEffectiveScale()
	local x, y = GetCursorPosition()
	ns.db.minimap.minimapPos = math.deg(math.atan2(y / scale - cy, x / scale - cx)) % 360
	Place()
end

local function Create()
	button = CreateFrame("Button", "dBattleTextMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local back = button:CreateTexture(nil, "BACKGROUND")
	back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	back:SetSize(20, 20)
	back:SetPoint("TOPLEFT", 7, -5)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetTexture(ICON)
	button.icon:SetSize(18, 18)
	button.icon:SetPoint("TOPLEFT", 7, -6)
	button.icon:SetTexCoord(.07, .93, .07, .93)
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")
	button:SetScript("OnClick", Click)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		Tooltip(GameTooltip)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:SetScript("OnDragStart", function(self)
		GameTooltip:Hide()
		self:SetScript("OnUpdate", Drag)
	end)
	button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	Place()
end

-- Shown or not, as the settings say; made the first time
function ns.MinimapButton()
	local db = ns.db.minimap
	if not icon and not button then
		local stub = rawget(_G, "LibStub")
		local broker = stub and stub("LibDataBroker-1.1", true)
		local library = stub and stub("LibDBIcon-1.0", true)
		local launcher = broker and library and broker:NewDataObject(ADDON, { type = "launcher", text = "dBattleText", icon = ICON,
			OnClick = Click, OnTooltipShow = Tooltip })
		if launcher and pcall(library.Register, library, ADDON, launcher, db) then
			icon = library
		elseif _G.Minimap then
			Create()
		end
	end
	if icon then
		if db.hide then icon:Hide(ADDON) else icon:Show(ADDON) end
	elseif button then
		button:SetShown(not db.hide)
	end
end
