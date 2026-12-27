-- How often the engine is right, on a real raid's events (tools/make_fixture.py): which hits are the
-- player's and which spell they were.
--   lua5.1 tests/accuracy.lua [-v] [-hidden] [-meter <every> <late> [-learn] [-exact <right>]] [-names <id,name file>]
--       [-order] [-least <shown> <mine> <right>] <fixture.tsv> ...
-- -v: what was named wrong or not at all. -hidden: whom a cast went to is never told (as in an instance)
-- -meter: with the game's damage meter, brought up to date every so many seconds (0: each frame), so late,
-- known to be so before the raid (-learn: not known). -exact: the percent of its numbers that has to be right
-- -order: hits and lines in the order the game tells them (a heal and a tick right before their lines, the rest right
-- after them). Without it no line stands beside its hit, for a log hasn't got that order
-- -least: percents it has to reach (hits of yours shown, of the shown ones yours, of those the right spell)
local ns = {}
assert(loadfile("Spells.lua"))("dBattleText", ns)
assert(loadfile("Engine.lua"))("dBattleText", ns)
assert(loadfile("Meter.lua"))("dBattleText", ns)
local E, M = ns.Engine, ns.Meter

local verbose, hidden, least, files = false, false, nil, {}
local every, late, learn, exact   -- of the meter
local ordered
local names = {}   -- [spell] = its name (from the truth beside the hits, and -names)
do
	local i = 1
	while arg[i] do
		local a = arg[i]
		if a == "-v" then verbose = true
		elseif a == "-hidden" then hidden = true
		elseif a == "-learn" then learn = true
		elseif a == "-order" then ordered = true
		elseif a == "-exact" then
			exact = tonumber(arg[i + 1])
			i = i + 1
		elseif a == "-meter" then
			every, late = tonumber(arg[i + 1]), tonumber(arg[i + 2])
			i = i + 2
		elseif a == "-least" then
			least = { tonumber(arg[i + 1]), tonumber(arg[i + 2]), tonumber(arg[i + 3]) }
			i = i + 3
		elseif a == "-names" then
			i = i + 1
			for line in io.lines(arg[i]) do
				local id, name = line:match('^(%d+),"?(.-)"?%s*$')
				if id then names[tonumber(id)] = name end
			end
		else files[#files + 1] = a end
		i = i + 1
	end
end
-- (the log has Bloom by its heal's number)
names[1328621] = "Цветение"
-- The passives a player has can't be told from a log: those whose name shows among their hits
local passives = E:Passives()
local function Split(line)
	local out = {}
	for field in (line .. "\t"):gmatch("([^\t]*)\t") do out[#out + 1] = field end
	return out
end

local total = {}
local wrong, unnamed, foreign, missed = {}, {}, {}, {}
local function Count(t, k, n) t[k] = (t[k] or 0) + (n or 1) end

-- Feed.lua's own sieve: damage to enemies, heals to friends
local function Wanted(e) return (e[7] == "1") == (e[4] ~= "HEAL") end

local function Run(path)
	local events = {}
	for line in io.lines(path) do
		local e = Split(line)
		e.t = tonumber(e[2])
		if every then e.t = math.floor(e.t * 60 + .5) / 60 end
		events[#events + 1] = e
		if e[1] == "H" then names[tonumber(e[9])] = e[10] end
	end
	-- Heals and ticks come in the very moment of their lines, as they do in the game (make_fixture.py lets some be late)
	local line, before = {}, { heal = true, hot = true, tick = true, tickMiss = true }
	for _, e in ipairs(events) do if e[1] == "L" then line[e[4]] = e end end
	for i, e in ipairs(events) do
		local mine = e[1] == "H" and line[e[12]]
		if mine and before[mine[3]] then e.t = mine.t end
		e.at = i
	end
	table.sort(events, function(a, b) return a.t < b.t or a.t == b.t and a.at < b.at end)
	if ordered then
		-- (each hit beside its line, wherever strangers' stand)
		local list = {}
		for _, e in ipairs(events) do
			local mine = e[1] == "H" and line[e[12]]
			if mine and mine.t == e.t then
				if before[mine[3]] then list[#list + 1], list[#list + 2] = e, mine
				else list[#list + 1], list[#list + 2] = mine, e end
				mine.placed = true
			elseif e[1] ~= "L" then
				list[#list + 1] = e
			else
				list[#list + 1] = { "later", e[2], line = e, t = e.t }
			end
		end
		events = {}
		for _, e in ipairs(list) do
			if not e.line then events[#events + 1] = e elseif not e.line.placed then events[#events + 1] = e.line end
		end
	end
	E:Reset()
	local enchants, buffs, known, items, did = {}, {}, {}, {}, {}
	for _, e in ipairs(events) do
		if e[1] == "H" and e[8] == "1" then did[e[10]] = true end
		if e[1] == "I" then
			for _, s in ipairs(E:ItemSpells(tonumber(e[3])) or {}) do items[#items + 1] = s end
			for id in e[4]:gmatch("%d+") do
				for _, s in ipairs(E:EnchantSpells(tonumber(id)) or {}) do enchants[#enchants + 1] = s end
			end
		elseif e[1] == "B" then buffs[#buffs + 1] = tonumber(e[3]) end
	end
	for _, id in ipairs(passives) do
		for _, part in ipairs(E:Spell(id)) do
			if part.passive and did[names[part.id or id] or ""] then known[#known + 1] = id break end
		end
	end
	-- (auras and totems of others: the log's list of buffs hasn't got them, the game has)
	for _, id in ipairs({ 10301, 9910 }) do if did[names[id]] then buffs[#buffs + 1] = id end end
	for _, id in ipairs({ 10610, 16389, 11337, 11354 }) do
		if did[names[id == 16389 and 16368 or id]] then enchants[#enchants + 1] = id end
	end
	E:Standing(-1, enchants, buffs, known, items)
	local own = 0
	local r = {}
	-- The meter: yours at any time, and when it changes for anybody
	local totals, line = {}, {}
	local function Total(at)
		local sum = 0
		for _, one in ipairs(totals) do
			if one.at > at + .0005 then break end
			sum = sum + one.amount
		end
		return sum
	end
	local changes, nextChange = {}, 1
	if every then
		local hits, due = {}, {}
		for _, e in ipairs(events) do if e[1] == "H" then hits[e[12]] = e end end
		local function Due(t)
			local at = every > 0 and math.ceil((t + late) / every - 1e-6) * every or t + late
			at = math.ceil(at * 60 - 1e-6) / 60
			if not due[at] then
				due[at] = true
				changes[#changes + 1] = at
			end
			return at
		end
		for _, e in ipairs(events) do
			if e[1] == "L" and e[3]:find("^[dst]") and not e[3]:find("Miss") then
				local hit = hits[e[4]]
				-- (your damage to yourself or a friend counts too, but has no hit here)
				local amount = hit and tonumber(hit[11]) or 0
				totals[#totals + 1] = { at = Due(e.t), amount = amount }
				e.amount = amount
			elseif e[1] == "H" and e[8] ~= "1" and e[4] == "WOUND" and e[7] == "1" then
				-- (a blow's number comes later than the meter: any time will do)
				Due(e.t)
			end
		end
		table.sort(totals, function(a, b) return a.at < b.at end)
		table.sort(changes)
		-- (what it learnt before the raid, unless it is to learn it here)
		local delays = {}
		for i = 0, learn and -1 or 14 do delays[#delays + 1] = late + every * i / 14 end
		M:Reset(delays)
		M.on, M.atOnce = true, nil
	end
	E.metered = nil
	local time
	M.Read = function() return Total(time) end
	M.Able = function() return true end
	E.Rest = function(step, known, rest)
		local amount = step.to - step.from
		for _, truth in ipairs(known) do amount = amount - tonumber(truth[11]) end
		E:ShowRest(rest, amount)
	end
	E.Show = function(hit, kind, spell)
		local truth = hit.amount
		if hit.kind == "damage" and every then
			-- Is the number that of the lines it stands for?
			local want, got = 0, type(truth) == "number" and truth or tonumber(truth[11])
			for _, one in ipairs(hit.lines or {}) do want = want + one.truth.amount end
			if not hit.lines then
				Count(r, truth[8] == "1" and "exact" or "false")
				Count(r, "single")
			else
				Count(r, math.abs(want - got) < .5 and "exact" or "false")
				Count(r, #hit.lines == 1 and "single" or "together")
				Count(r, "inGroups", #hit.lines > 1 and #hit.lines or 0)
			end
			if verbose and not (hit.lines and math.abs(want - got) < .5 or not hit.lines and truth[8] == "1") then
				Count(wrong, "AMOUNT " .. kind .. (hit.lines and " rest of " .. #hit.lines[1].step .. ", own " .. #hit.lines or " sure " .. truth[10]))
			end
			Count(r, "numbers")
			Count(r, "damage", got)
			Count(r, "covered", hit.lines and #hit.lines or 1)
			if type(truth) == "number" then return end
		end
		truth.shown = true
		Count(r, "shown")
		if truth[8] ~= "1" then
			Count(r, "foreign")
			if truth.aimed then Count(r, "aimedShown") end
			Count(foreign, kind .. " <- " .. truth[10])
			return
		end
		Count(r, "own")
		if kind == "swing" then Count(r, "blow") return end
		local said = spell and (names[spell] or ("#" .. spell))
		if not spell then
			Count(r, "unnamed")
			Count(unnamed, kind .. " " .. truth[9] .. " " .. truth[10] .. " school " .. truth[6])
		elseif said == truth[10] or tostring(spell) == truth[9]
			-- (a Judgement comes as the seal's own: Judgement of Command)
			or said ~= "" and truth[10]:sub(1, #said) == said then
			Count(r, "right")
		else
			Count(r, "wrong")
			Count(wrong, kind .. " " .. truth[10] .. " (" .. truth[9] .. ") said " .. said)
		end
	end
	local i, n = 1, #events
	local target
	for _, e in ipairs(events) do
		if e[1] == "T" then target = e[3] end
		if e[1] == "L" then Count(r, "lines") end
		if e[1] == "H" and e[8] ~= "1" and e[4] ~= "HEAL" and Wanted(e) then
			Count(r, "others")
			if e[3] == target then
				e.aimed = true
				Count(r, "aimed")
			end
		end
		if e[1] == "H" and e[8] == "1" and Wanted(e) then own = own + 1 end
	end
	local at = events[1].t
	while i <= n or at < (events[n].t + 2) do
		while events[i] and events[i].t <= at + (every and 1e-4 or 0) do
			local e = events[i]
			if e[1] == "C" then
				local unit = e[4] ~= "-" and not hidden and e[4] or nil
				E:Cast(e.t, tonumber(e[3]), unit)
			elseif e[1] == "T" then E:Target(e[3])
			elseif e[1] == "W" then E:Swing(e.t, tonumber(e[3]))
			elseif e[1] == "L" then
				local made = E:Line(e.t, e[3])
				if not ordered then E.order = E.order + 9 end
				if every and e.amount then
					M:Line(e.t)
					Count(r, "myHits")
					Count(r, "myDamage", e.amount)
					if made then made.truth = e end
				end
			elseif e[1] == "H" then
				if Wanted(e) then
					E:Hit(e.t, e[3], e[4], e[5] ~= "-" and e[5] or nil, e, tonumber(e[6]))
				else
					E:Past(e.t, e[4], tonumber(e[6]))
				end
				if not ordered then E.order = E.order + 9 end
			end
			i = i + 1
		end
		if every then
			while changes[nextChange] and changes[nextChange] <= at + 1e-4 do
				M:Changed(at, 1)
				nextChange = nextChange + 1
			end
			time = at
			M:Update(at, E)
		end
		at = every and math.floor(at * 60 + 1.5) / 60 or at + 1 / 60
		if events[i] and events[i].t > at and not every then at = events[i].t - 1 / 240 end
		E:Update(at)
	end
	r.all = own
	for _, e in ipairs(events) do
		if e[1] == "H" and e[8] == "1" and Wanted(e) and not e.shown then Count(missed, e[4] .. " " .. e[10]) end
	end
	return r
end

local function Percent(a, b) return b > 0 and ("%5.1f%%"):format(100 * a / b) or "    -" end
local function Report(label, r)
	local named = (r.right or 0) + (r.wrong or 0) + (r.unnamed or 0)
	print(("%-14s own %5d  shown %s  foreign %s  | right %s  wrong %s  unnamed %s"):format(label, r.all or 0,
		Percent(r.own or 0, r.all or 0), Percent(r.foreign or 0, r.shown or 0),
		Percent(r.right or 0, named), Percent(r.wrong or 0, named), Percent(r.unnamed or 0, named)))
end
for _, path in ipairs(files) do
	local r = Run(path)
	if verbose or #files < 30 then Report(path:match("([^/\\]+)%.tsv$"), r) end
	for k, v in pairs(r) do Count(total, k, v) end
end
Report("total", total)
if every then
	print(("meter every %.2f s, %.2f late: numbers right %s, your hits in them %s, your damage in them %s, hits in a joint number %s"):format(
		every, late, Percent(total.exact or 0, total.numbers or 0), Percent(total.covered or 0, total.myHits or 0),
		Percent(total.damage or 0, total.myDamage or 0), Percent(total.inGroups or 0, total.myHits or 0)))
	if exact and (total.exact or 0) < (total.numbers or 0) * exact / 100 then
		print("FAIL fewer numbers right than " .. exact .. "%")
		os.exit(1)
	end
end
print(("strangers' hits on enemies %d, on the player's target %d: of those shown %.1f%%"):format(total.others or 0, total.aimed or 0,
	100 * (total.aimedShown or 0) / math.max(1, total.aimed or 0)))
if (total.shown or 0) > (total.lines or 0) then
	print("FAIL more shown than the player did: " .. total.shown .. " for " .. (total.lines or 0) .. " lines")
	os.exit(1)
end
if verbose then
	for _, t in ipairs({ { "WRONG", wrong }, { "UNNAMED", unnamed }, { "FOREIGN", foreign }, { "NOT SHOWN", missed } }) do
		local list = {}
		for k, v in pairs(t[2]) do list[#list + 1] = { v, k } end
		table.sort(list, function(a, b) return a[1] > b[1] end)
		print("-- " .. t[1])
		for i = 1, math.min(#list, 45) do print(("%6d  %s"):format(list[i][1], list[i][2])) end
	end
end
if least then
	local named = (total.right or 0) + (total.wrong or 0) + (total.unnamed or 0)
	local got = { 100 * total.own / total.all, 100 - 100 * (total.foreign or 0) / total.shown, 100 * total.right / named }
	for i, want in ipairs(least) do
		if got[i] < want then
			print(("FAIL %.1f%% where %d%% is due"):format(got[i], want))
			os.exit(1)
		end
	end
end
