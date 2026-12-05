-- PathPack - UI: the capture engine. Deep-copies SavedVariables tables in a coroutine that runs a
-- few milliseconds per frame, so even ElvUI or WeakAuras-sized tables never freeze the game or
-- trip "script ran too long".
--
-- The copy:
--   - iterates raw (next / rawget), so AceDB defaults behind metatables aren't copied, and no
--     metamethod runs;
--   - keeps key types (string, number, boolean); keys of any other type are left out;
--   - keeps string, number, boolean and table values; functions, userdata, threads and
--     frame-like tables (a userdata at [0], or widget methods behind the metatable) are left out;
--   - is cycle-safe: a table met again inside itself is left out at that point. A table shared by
--     two branches is copied into both (that's how the SavedVariables file stores it anyway);
--   - snapshots each table's keys before copying it, so an addon changing its table between two
--     frames can't break the iteration;
--   - stops at MAX_DEPTH nested tables.
-- Everything left out is counted per global ("skipped").
--
-- Sizes are an estimate of the SavedVariables file text the copy produces (keys, values, quotes,
-- brackets and indentation), close enough to compare addons and spot huge profiles.
--
-- The coroutine pauses during combat and resumes after it.
--
--   ns.Capture.Run(tasks, onProgress(state), onDone(results | nil, err))
--     tasks   = { { global = "ElvDB", label = "ElvUI" }, ... }
--     results = { [i] = { copy = table | nil, bytes, skipped, missing = true | nil } }
--     state   = { index, count, label, global, entries, bytes, paused }
--   ns.Capture.IsRunning(), ns.Capture.Cancel(), ns.Capture.GetState()
local _, ns = ...
if not ns.ok then return end

local Capture = {}
ns.Capture = Capture

local FRAME_BUDGET_MS = 6   -- copy time per frame
local CHECK_EVERY = 64      -- entries between clock checks
local MAX_DEPTH = 64

local type, next, rawget, tostring, getmetatable = type, next, rawget, tostring, getmetatable
local yield = coroutine.yield
local clock = debugprofilestop or function() return (GetTime and GetTime() or 0) * 1000 end

local runner = CreateFrame("Frame")
runner:Hide()

local job -- { co, tasks, results, state, onProgress, onDone, budgetStart, counter }

---------------------------------------------------------------------------
-- Copy
---------------------------------------------------------------------------
local function maybeYield()
	job.counter = job.counter + 1
	if job.counter >= CHECK_EVERY then
		job.counter = 0
		if clock() - job.budgetStart > FRAME_BUDGET_MS then yield() end
	end
end

local function isFrameLike(t)
	if type(rawget(t, 0)) == "userdata" then return true end
	local mt = getmetatable(t)
	if type(mt) == "table" then
		local index = rawget(mt, "__index")
		if type(index) == "table" and type(rawget(index, "GetObjectType")) == "function" then return true end
	end
	return false
end

local function keyCost(k, depth)
	if type(k) == "string" then return depth + #k + 7 end -- tabs ["k"] = ,\n
	return depth + #tostring(k) + 7                          -- tabs [n] = ,\n
end

local function valueCost(v)
	local t = type(v)
	if t == "string" then return #v + 2 end
	if t == "number" then return #tostring(v) end
	return v and 4 or 5
end

local VALUE_TYPES = { string = true, number = true, boolean = true }

-- Returns copy, bytes (or nil, 0 when left out).
local function copyTable(src, depth, s)
	if s.onPath[src] or depth > MAX_DEPTH then
		s.skipped = s.skipped + 1
		return nil, 0
	end
	s.onPath[src] = true

	local keys, n = {}, 0
	for k in next, src do
		n = n + 1
		keys[n] = k
	end

	local out, bytes = {}, depth + 2 -- { ... }
	for i = 1, n do
		local k = keys[i]
		if VALUE_TYPES[type(k)] then
			local v = rawget(src, k)
			local vt = type(v)
			if vt == "table" then
				if isFrameLike(v) then
					s.skipped = s.skipped + 1
				else
					local c, b = copyTable(v, depth + 1, s)
					if c then
						out[k] = c
						bytes = bytes + keyCost(k, depth + 1) + b
					end
				end
			elseif VALUE_TYPES[vt] then
				out[k] = v
				bytes = bytes + keyCost(k, depth + 1) + valueCost(v)
			elseif v ~= nil then
				s.skipped = s.skipped + 1
			end
		else
			s.skipped = s.skipped + 1
		end
		job.state.entries = job.state.entries + 1
		maybeYield()
	end

	s.onPath[src] = nil
	return out, bytes
end

---------------------------------------------------------------------------
-- Job
---------------------------------------------------------------------------
local function body()
	local state = job.state
	for i, task in ipairs(job.tasks) do
		state.index, state.label, state.global = i, task.label, task.global
		local src = _G[task.global]
		if type(src) ~= "table" then
			job.results[i] = { missing = true, bytes = 0, skipped = 0 }
		else
			local s = { onPath = {}, skipped = 0 }
			local copy, bytes = copyTable(src, 0, s)
			bytes = bytes + #task.global + 3 -- "Name = "
			state.bytes = state.bytes + bytes
			job.results[i] = { copy = copy, bytes = bytes, skipped = s.skipped }
		end
		yield() -- one frame between globals keeps the progress line moving
	end
end

local function finish(results, err)
	local done = job
	job = nil
	runner:Hide()
	if done and done.onDone then ns.SafeCall(done.onDone, results, err) end
end

local function step()
	if not job then runner:Hide() return end
	local paused = InCombatLockdown and InCombatLockdown() or false
	if paused ~= job.state.paused then
		job.state.paused = paused
		if job.onProgress then ns.SafeCall(job.onProgress, job.state) end
	end
	if paused then return end

	job.budgetStart = clock()
	job.counter = 0
	local ok, err = coroutine.resume(job.co)
	if not ok then
		-- Report through the normal error handler (BugSack etc.), then end the job.
		local handler = geterrorhandler and geterrorhandler()
		if handler then pcall(handler, "PathPack - UI capture: " .. tostring(err)) end
		finish(nil, tostring(err))
		return
	end
	if coroutine.status(job.co) == "dead" then
		job.state.index = #job.tasks
		finish(job.results)
		return
	end
	if job.onProgress then ns.SafeCall(job.onProgress, job.state) end
end

runner:SetScript("OnUpdate", function() step() end)

-- Starts a capture. Returns false and a message when one is already running.
function Capture.Run(tasks, onProgress, onDone)
	if job then return false, "A capture is already running." end
	job = {
		tasks = tasks,
		results = {},
		state = { index = 0, count = #tasks, label = nil, global = nil, entries = 0, bytes = 0, paused = false },
		onProgress = onProgress,
		onDone = onDone,
		budgetStart = 0,
		counter = 0,
	}
	job.co = coroutine.create(body)
	runner:Show()
	if onProgress then ns.SafeCall(onProgress, job.state) end
	return true
end

function Capture.IsRunning()
	return job ~= nil
end

function Capture.GetState()
	return job and job.state or nil
end

-- Stops the running capture; onDone gets (nil, "cancelled").
function Capture.Cancel()
	if job then finish(nil, "cancelled") end
end
