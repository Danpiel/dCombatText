-- Your own damage, from the game's damage meter.
--
-- The meter counts for each player, so what it adds for you is yours, whoever else is hitting your target. It has
-- no single hits, only your total of the fight, and that is hidden while you fight. But the difference of two
-- totals can be had (Hidden.lua). Your line in the Combat Log says that you hit; what the meter has then more than
-- before is what you hit for. If the meter got several of your hits at once, those whose number is certain show by
-- themselves, and the rest as one number with their count (Engine.lua: steps).
--
-- How soon the meter follows a hit isn't documented. It is learnt from hits that come after a quiet moment. In a
-- raid there are none, but there it shows too if the meter changes in the very frame of each hit of yours, and not
-- in every other frame. Until it is known, or if the meter is off, the numbers are the engine's.
local _, ns = ...
local M = {}
ns.Meter = M

local QUIET = 0.35      -- nothing for so long: the next change is of the next hit
local GIVE_UP = 1.5     -- a hit the meter hasn't followed by then never will be
local KEEP = 15         -- so many of the last delays are kept
local NEVER = 9         -- a delay that stands for "didn't follow"
local SOON = 0.036      -- two frames
local PROOF = 14        -- so many hits in a row followed at once, while other moments weren't

function M:Reset(delays)
	self.delays = delays or {}
	self.bases = {}   -- [session] = your total as of the last step
	self.changed, self.before, self.lastLine, self.asked = nil, -10, -10, nil
	self.last = -10
	self.recent, self.watched, self.followed, self.chance = {}, nil, 0, 0
	self:Learn()
end

-- What the delays say. known: the meter follows. usual: half of the delays are within it. delay: a hit that long
-- before a change is in it
function M:Learn(delay)
	local delays = self.delays
	if delay then
		delays[#delays + 1] = math.floor(delay * 1000 + .5) / 1000
		if #delays > KEEP then table.remove(delays, 1) end
	end
	local sorted, never = {}, 0
	for i, value in ipairs(delays) do
		sorted[i] = value
		if value >= NEVER then never = never + 1 end
	end
	table.sort(sorted)
	self.known = #sorted >= 3 and never <= #sorted * .3 or #sorted < 3 and self.atOnce or false
	self.usual = sorted[math.ceil(#sorted * .5)] or 0
	-- (always the same, or anything from next to nothing: then the meter changes now and then, with all until then)
	local early, late = sorted[math.ceil(#sorted * .2)] or 0, sorted[math.ceil((#sorted - never) * .8)] or 0
	self.delay = late - early > .06 and 0 or late
end

-- Did it change between these times?
function M:ChangedIn(from, to)
	for _, at in ipairs(self.recent) do if at >= from and at <= to then return true end end
	return false
end

-- In a crowd: does each hit of yours change it at once?
function M:Watch(now)
	local watched = self.watched
	if watched and now > watched + SOON then
		self.watched = nil
		if self:ChangedIn(watched - .001, watched + SOON) then
			self.followed = self.followed + 1
			-- (the same stretch of time where there was no hit of yours)
			if self:ChangedIn(watched - .15, watched - .15 + SOON) then self.chance = self.chance + 1 end
		else
			self.followed, self.chance = 0, 0
			if self.atOnce then
				self.atOnce = nil
				self:Learn()
			end
		end
		if not self.atOnce and self.followed >= PROOF then
			if self.chance <= self.followed * .7 then
				self.atOnce = true
				self:Learn()
			end
			self.followed, self.chance = 0, 0
		end
	end
end

-- You hit something
function M:Line(now)
	if not self.on then return end
	if #self.delays < 3 and not self.watched then self.watched = now end
	if now - self.lastLine > QUIET and not self.asked then
		if now - self.last < .001 then
			-- (the meter was first, in the same frame)
			if now - self.before > QUIET then self:Learn(0) end
		elseif now - self.last > QUIET then
			self.asked = now
		end
	end
	self.lastLine = now
end

-- Somebody's damage changed in the meter
function M:Changed(now, session)
	if now > self.last then
		self.before, self.last = self.last, now
		self.recent[#self.recent + 1] = now
	end
	self.changed, self.session = now, session
	if self.asked then
		self:Learn(now - self.asked > GIVE_UP and NEVER or now - self.asked)
		self.asked = nil
	end
	while self.recent[2] and self.recent[1] < (self.watched or now) - .4 do table.remove(self.recent, 1) end
end

-- Whether a change may still be of a hit of yours
function M:Mine(now) return now - self.lastLine < GIVE_UP end

-- Each frame, after its events. engine: whose lines are measured
function M:Update(now, engine)
	if not self.on then
		engine.metered = false
		return engine:GiveUp(now)
	end
	if self.asked and now - self.asked > GIVE_UP then
		self.asked = nil
		self:Learn(NEVER)
	end
	self:Watch(now)
	local metered = engine.metered
	engine.metered = self.known and self.Able()
	if self.changed and engine:Unmeasured() then
		-- (amounts are hidden: never `or`, never a comparison)
		local session = self.session
		local step = engine:Step(self.changed - self.delay + (self.delay > .02 and .01 or .001))
		if step then
			-- (a session not seen before starts from nothing)
			step.from, step.to = self.bases[session], self.Read(session)
			if type(step.from) == "nil" then step.from = 0 end
			self.bases[session] = step.to
			engine:Measured(step)
		end
	end
	-- (hits that weren't measured are in the total too: they aren't to come out with the next one)
	if engine:GiveUp(now - GIVE_UP) or self.changed and not metered and self:Mine(now) then
		if self.session then self.bases[self.session] = self.Read(self.session) end
	end
	self.changed = nil
end

---------------------------------------------------------------------------
-- The game's side
---------------------------------------------------------------------------
local meter = _G.C_DamageMeter
local DAMAGE = Enum and Enum.DamageMeterType and Enum.DamageMeterType.DamageDone
local secret = _G.issecretvalue or function() return false end

-- Only with a line for each hit of yours, and if differences can be had
-- (a total has to fit into Hidden.lua's bars, a million long: not after ten minutes of one fight)
local LONG_FIGHT = 600
function M.Able()
	return ns.LogFilter.own and ns.Hidden.subtracts and not (M.since and InCombatLockdown() and GetTime() - M.since > LONG_FIGHT)
end

-- What a step brought, less the hits that have shown already
function ns.Engine.Rest(step, known, rest)
	local function Show(amount) ns.Engine:ShowRest(rest, amount) end
	if type(step.to) == "nil" then return Show(nil) end
	ns.Hidden:Difference(step.to, step.from, known, Show)
end

-- Your total of a session; nil: none
function M.Read(session)
	local ok, source = pcall(meter.GetCombatSessionSourceFromID, session, DAMAGE, UnitGUID("player"))
	if ok and type(source) == "table" then return source.totalAmount end
	M.problem = tostring(source)
end

function M:Available()
	if not (meter and meter.GetCombatSessionSourceFromID and DAMAGE) then return false, "no meter" end
	local ok, on, why = pcall(meter.IsDamageMeterAvailable)
	if not ok or not on then return false, tostring(why or on) end
	local fine, value = pcall(C_CVar.GetCVar, "damageMeterEnabled")
	if fine and value == "0" then return false, "turned off in the game's settings" end
	return true
end

-- wanted: the setting
function M:Start(wanted)
	self:Reset(ns.db.meter)
	ns.db.meter = self.delays
	self.on = wanted and self:Available() or false
	if not self.on then return end
	-- Fights the meter has already: they go on from where they are
	local ok, sessions = pcall(meter.GetAvailableCombatSessions)
	for _, session in ipairs(ok and type(sessions) == "table" and sessions or {}) do
		self.bases[session.sessionID] = self.Read(session.sessionID)
	end
end

function M:Event(event, kind, session)
	if not self.on then return end
	if event == "DAMAGE_METER_RESET" then
		self.bases = {}
	elseif not secret(kind) and not secret(session) and kind == DAMAGE and session and session ~= 0 then
		if ns.Record then ns.Record("M", GetTime(), session) end
		self:Changed(GetTime(), session)
	end
end

-- For a bug report
function M:Report()
	local on, why = self:Available()
	if not on then return "meter: " .. why end
	if not self.on then return "meter: not used" end
	if not self.Able() then return "meter: not used, " .. (ns.LogFilter.own and "no differences" or "another filter in the log") end
	if self.atOnce then return "meter: used, at once" end
	if #self.delays < 3 then return ("meter: %d of 3 hits seen, hit something"):format(#self.delays) end
	return ("meter: %s, usually %.2f s after a hit, %.2f at least%s"):format(self.known and "used" or "doesn't follow", self.usual, self.delay,
		self.problem and " (" .. self.problem .. ")" or "")
end
