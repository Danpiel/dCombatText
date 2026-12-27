-- What can still be done with an amount the game hides. An addon may not read, add or compare it, but it may hand
-- it to some of the game's own functions, and what those give back is hidden in turn. That is enough for three things:
--   a limit   the amount divided by the limit, its fraction cut off, is 0 for whatever is below the limit,
--             and the game writes a 0 as an empty text
--   a sum     two bars end to end, each as long as its amount: the second one ends at the sum
--   a difference   two bars from the same start: what one is longer than the other
-- Nothing here learns an amount. Each way is first tried on open numbers (H:Check), and is only used if it is right.
local _, ns = ...
local H = {}
ns.Hidden = H

local secret = _G.issecretvalue or function() return false end
H.Is = secret

-- An open amount made hidden, to try things on (as it was, where the game doesn't let an addon do that)
function H.Wrap(amount)
	local ok, wrapped = pcall(function() return secretwrap(amount) end)
	if ok then return wrapped end
	return amount
end

---------------------------------------------------------------------------
-- A limit
---------------------------------------------------------------------------
local WAYS = {
	-- 1234 with a limit of 200: "6"
	{ name = "divide", run = function(amount, least)
		local options = H.options
		if not options or H.least ~= least then
			options = { breakpointData = { { breakpoint = 1e-9, abbreviation = "", significandDivisor = least,
				fractionDivisor = 1, abbreviationIsGlobal = false } } }
			H.options, H.least = options, least
		end
		return C_StringUtil.TruncateWhenZero(C_Intl.ParseNumber(AbbreviateNumbers(amount, options), Enum.NumberStyle.Decimal))
	end },
	-- -1, 0 or 1 behind "1E": a tenth, one or ten
	{ name = "compare", run = function(amount, least)
		local order = C_Intl.CompareStrings(string.format("%09d", amount), string.format("%09d", least), Enum.CollationStrength.Primary)
		return C_StringUtil.TruncateWhenZero(C_Intl.ParseNumber(string.format("1E%d", order), Enum.NumberStyle.Decimal))
	end },
}

-- An empty text if the amount is below the limit, else some digits. nil: it can't be told
function H:AtLeast(amount, least)
	if not secret(amount) then return amount >= least and "1" or "" end
	while self.way do
		local ok, text = pcall(self.way.run, amount, least)
		if ok and type(text) == "string" then return text end
		self.failed = tostring(text)
		self:NextWay()
	end
end

local TRIES = { { 199, 200, false }, { 200, 200, true }, { 201, 200, true }, { 0, 1, false }, { 1, 1, true }, { 39, 40, false },
	{ 12345, 40, true }, { 999, 1000, false }, { 250000, 7, true }, { 6, 7, false } }
local function Right(way)
	for _, try in ipairs(TRIES) do
		local ok, text = pcall(way.run, try[1], try[2])
		if not ok or type(text) ~= "string" or (text ~= "") ~= try[3] then
			H.failed = ("%s %d/%d: %s"):format(way.name, try[1], try[2], tostring(text))
			return false
		end
	end
	-- (and whether it takes a hidden one at all)
	local ok, text = pcall(way.run, H.Wrap(200), 200)
	if ok and type(text) == "string" then return true end
	H.failed = way.name .. ": " .. (ok and "no text" or tostring(text))
	return false
end
function H:NextWay()
	local n = (self.wayAt or 0) + 1
	while WAYS[n] and not Right(WAYS[n]) do n = n + 1 end
	self.wayAt, self.way = n, WAYS[n]
end

---------------------------------------------------------------------------
-- A sum
---------------------------------------------------------------------------
local LONG = 200000             -- the greatest amount a bar holds
local SCALES = { 1, .01, 10 }   -- of the bars: whichever the game measures exactly
local host, free, work = nil, {}, {}
-- The same for a bar of a fight's total, and the scales of those. The game lays bars out in numbers of seven digits:
-- one four times as long measured up to .7 wrong (841.69 for 841), at any scale
local WIDE = 1000000
local WIDE_SCALES = { 1, .01, .001 }
local wideHost
local clock = CreateFrame("Frame")   -- (its own: there may be a second host, but only one count of the frames)

local function Bar()
	local bar = table.remove(free)
	if not bar then
		bar = CreateFrame("StatusBar", nil, host)
		bar:SetSize(LONG, 1)
		bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
		-- (one longer than its amount: a bar of nothing might have no end to measure)
		bar:SetMinMaxValues(-1, LONG - 1)
		bar.fill = bar:GetStatusBarTexture()
	end
	return bar
end

local function Free(sum)
	for i = #sum.bars, 1, -1 do
		local bar = table.remove(sum.bars)
		bar:ClearAllPoints()
		free[#free + 1] = bar
	end
end

local function Lay(sum, amount)
	local bar, last = Bar(), sum.bars[#sum.bars]
	bar:ClearAllPoints()
	if last then
		bar:SetPoint("LEFT", last.fill, "RIGHT", -1, 0)
	else
		bar:SetPoint("LEFT", host, "LEFT", -1 - host:GetLeft(), 0)
	end
	bar:SetValue(amount)
	bar:Show()
	sum.bars[#sum.bars + 1] = bar
end

-- (a hidden measure is as good as whole; the game rounds it to be one)
local function Whole(measure)
	if not secret(measure) then return math.floor(measure + .5) end
	return C_Intl.ParseNumber(C_StringUtil.RoundToNearestString(measure), Enum.NumberStyle.Decimal)
end

local function Measure(sum)
	local ok, total = pcall(function() return Whole(sum.bars[#sum.bars].fill:GetRight()) end)
	-- (type is asked, never nil: comparing a hidden value is an error)
	if ok and type(total) == "number" then return total end
	H.failed = "sum: " .. (ok and "no measure" or tostring(total))
end

local Tick, FinishDifference
function Tick()
	H.frame = (H.frame or 0) + 1
	for i = #work, 1, -1 do
		local sum = work[i]
		-- (a whole frame later: by then the game has laid the bars out)
		if H.frame > sum.frame + 1 then
			table.remove(work, i)
			if sum.gap then
				FinishDifference(sum)
			else
				local total = Measure(sum)
				Free(sum)
				sum.busy = nil
				if type(total) == "number" then sum.total = total else H.adds = false end
				sum.done(sum, type(total) == "number")
			end
		end
	end
	if #work == 0 then clock:SetScript("OnUpdate", nil) end
end

local function Begin(sum, amount)
	if not sum.busy then
		sum.busy = true
		Lay(sum, sum.total)
		work[#work + 1] = sum
		clock:SetScript("OnUpdate", Tick)
	end
	Lay(sum, amount)
	sum.frame = H.frame or 0
end

-- done(sum, ok) is called when sum.total has everything that was added; not ok: it can't be added up
function H:Sum(amount, done) return { total = amount, done = done, bars = {} } end

-- Whether two amounts can become one
function H:CanAdd(a, b) return self.adds or not secret(a) and not secret(b) end

-- false: it can't be added
function H:Add(sum, amount)
	if not sum.busy and not secret(sum.total) and not secret(amount) then
		sum.total = sum.total + amount
		sum.done(sum, true)
		return true
	end
	if not self.adds then return false end
	local ok, problem = pcall(Begin, sum, amount)
	if ok then return true end
	self.failed, self.adds = "sum: " .. tostring(problem), false
	return false
end

-- The bars on open numbers, one scale after the other
local SUMS = { { 100, 200, 300 }, { 0, 0, 7 }, { 90000, 60001, 9 }, { 100, 200, wrapped = true } }
local function TrySums(n, done)
	local scale = SCALES[n]
	if not scale then return done(false) end
	local ok = pcall(function()
		wipe(free)
		host = CreateFrame("Frame", nil, UIParent)
		host:SetSize(1, 1)
		host:SetScale(scale)
		host:SetPoint("LEFT")
		host:SetAlpha(0)
		assert(host:GetLeft())
	end)
	if not ok then return done(false) end
	local left, right = #SUMS, true
	for _, try in ipairs(SUMS) do
		local want = 0
		for _, amount in ipairs(try) do want = want + amount end
		local wrap = try.wrapped and H.Wrap or function(amount) return amount end
		local sum = H:Sum(wrap(try[1]), function(sum, fine)
			-- (a hidden sum can't be checked, only that there is one)
			if fine and not secret(sum.total) and sum.total ~= want then
				fine, H.failed = false, ("sum at %s: %s, not %d"):format(scale, tostring(sum.total), want)
			end
			right = right and fine
			left = left - 1
			if left ~= 0 then return end
			if right then
				H.scale = scale
				done(true)
			else
				TrySums(n + 1, done)
			end
		end)
		if not pcall(function()
			for i = 2, #try do Begin(sum, wrap(try[i])) end
		end) then
			left = -1
			return done(false)
		end
	end
end

---------------------------------------------------------------------------
-- A difference
---------------------------------------------------------------------------
local wide, gaps = {}, {}

local function WideBar(amount)
	local bar = table.remove(wide)
	if not bar then
		bar = CreateFrame("StatusBar", nil, wideHost)
		bar:SetSize(WIDE, 1)
		bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
		bar:SetMinMaxValues(-1, WIDE - 1)
		bar.fill = bar:GetStatusBarTexture()
	end
	bar:ClearAllPoints()
	bar:SetValue(amount)
	bar:Show()
	return bar
end

-- done(amount): what `to` is more than `from` and all of `less` together. nil: it can't be told
function H:Difference(to, from, less, done, measured)
	local hidden = measured or secret(to) or secret(from)
	for _, amount in ipairs(less) do hidden = hidden or secret(amount) end
	if not hidden then
		for _, amount in ipairs(less) do from = from + amount end
		return done(to - from)
	end
	if not measured and not less[1] and not secret(from) and from == 0 then return done(to) end
	if not self.subtracts then return done(nil) end
	local job = { bars = {}, done = done, frame = H.frame or 0 }
	local ok, problem = pcall(function()
		local function Lay(amount, last)
			local bar = WideBar(amount)
			job.bars[#job.bars + 1] = bar
			if last then bar:SetPoint("LEFT", last.fill, "RIGHT", -1, 0) else bar:SetPoint("LEFT", wideHost, "LEFT", 0, 0) end
			return bar
		end
		local whole, last = Lay(to), Lay(from)
		for _, amount in ipairs(less) do last = Lay(amount, last) end
		local gap = table.remove(gaps) or CreateFrame("Frame", nil, wideHost)
		job.gap = gap
		gap:ClearAllPoints()
		gap:SetHeight(1)
		gap:SetPoint("LEFT", last.fill, "RIGHT", 0, 0)
		gap:SetPoint("RIGHT", whole.fill, "RIGHT", 0, 0)
		gap:Show()
	end)
	if not ok then
		self.failed, self.subtracts = "difference: " .. tostring(problem), false
		return done(nil)
	end
	work[#work + 1] = job
	clock:SetScript("OnUpdate", Tick)
end

function FinishDifference(job)
	local ok, amount = pcall(function()
		local width = job.gap:GetWidth()
		H.width = not secret(width) and width or nil
		return Whole(width)
	end)
	for i = #job.bars, 1, -1 do wide[#wide + 1] = table.remove(job.bars) end
	gaps[#gaps + 1] = job.gap
	if ok and type(amount) == "number" then return job.done(amount) end
	H.failed, H.subtracts = "difference: " .. (ok and "no measure" or tostring(amount)), false
	job.done(nil)
end

local DIFFERENCES = { { 841, 612345, { 1500, 37 } }, { 7, 0, { 1 } }, { 1, 899999, {} }, { 3100, 250, {} } }
local function TryDifferences(n, done)
	local scale = WIDE_SCALES[n]
	H.subtracts = scale ~= nil
	if not scale then return done() end
	wide, gaps = {}, {}
	if not pcall(function()
		wideHost = CreateFrame("Frame", nil, UIParent)
		wideHost:SetSize(1, 1)
		wideHost:SetScale(scale)
		wideHost:SetPoint("LEFT")
		wideHost:SetAlpha(0)
	end) then
		H.subtracts = false
		return done()
	end
	local left, right = 2 * #DIFFERENCES, true
	for _, try in ipairs(DIFFERENCES) do
		local to = try[1] + try[2]
		for _, amount in ipairs(try[3]) do to = to + amount end
		-- (open ones by the bars too, to see that it is right; then hidden ones, to see that it goes)
		for _, wrapped in ipairs({ false, true }) do
			local wrap = wrapped and H.Wrap or function(amount) return amount end
			local less = {}
			for i, amount in ipairs(try[3]) do less[i] = wrap(amount) end
			local function Got(amount)
				local fine = type(amount) == "number" and (secret(amount) or amount == try[1])
				if not secret(amount) then
					H.widths[#H.widths + 1] = ("%s: %s for %d"):format(scale, tostring(H.width), try[1])
				end
				if not fine and type(amount) == "number" then
					H.failed = ("difference at %s: %s, not %d"):format(scale, tostring(amount), try[1])
				end
				right = right and fine
				left = left - 1
				if left ~= 0 then return end
				if not right then return TryDifferences(n + 1, done) end
				H.wideScale = scale
				done()
			end
			H:Difference(wrap(to), wrap(try[2]), less, Got, true)
		end
	end
end

-- done(): once it is known what works
function H:Check(done)
	self.wayAt, self.failed, self.adds, self.subtracts, self.checked = nil, nil, false, false, false
	self.widths = {}   -- (what the tries of a difference measured, for the record: Debug.lua)
	self:NextWay()
	TrySums(1, function(ok)
		H.adds = ok
		TryDifferences(1, function()
			H.checked = true
			if done then done() end
		end)
	end)
end

-- For a bug report: what works here
function H:Report()
	return ("limit: %s, sums: %s, differences: %s%s"):format(self.way and self.way.name or "no",
		self.adds and "at scale " .. tostring(self.scale) or self.checked and "no" or "not tried yet",
		self.subtracts and "at scale " .. tostring(self.wideScale) or self.checked and "no" or "not tried yet",
		self.failed and " (" .. self.failed .. ")" or "")
end
