-- Just enough of Roblox for the specs of the server modules to run without Studio (see run-specs.ps1, which puts this at
-- the top of its bundle, after `__modules` and `load`). Instances are named nodes with children and attributes; time is
-- simulated, so a spec that waits seconds takes none and always runs the same way. It checks no types and knows no
-- properties: whether the modules use the real API correctly is for luau-lsp and Studio.

local __now = 0
local os = setmetatable({
	clock = function()
		return __now
	end,
}, { __index = os })

-- The scheduler: every waiting thread with the time it resumes at, resumed in that order (and in the order they were
-- queued at the same time). An error in any thread stops the run.
local __waiting = {}
local __queued = 0

local function __resume(thread, ...)
	local ok, err = coroutine.resume(thread, ...)
	if not ok then
		error(debug.traceback(thread, tostring(err)), 0)
	end
end

local function __queue(seconds, thread, ...)
	__queued += 1
	table.insert(
		__waiting,
		{ at = __now + math.max(seconds or 0, 0), order = __queued, thread = thread, arguments = table.pack(...) }
	)
end

local function __thread(work)
	return if type(work) == "thread" then work else coroutine.create(work)
end

local task = {
	wait = function(seconds)
		local started = __now
		__queue(seconds, coroutine.running())
		coroutine.yield()
		return __now - started
	end,
	spawn = function(work, ...)
		local thread = __thread(work)
		__resume(thread, ...)
		return thread
	end,
	defer = function(work, ...)
		local thread = __thread(work)
		__queue(0, thread, ...)
		return thread
	end,
	delay = function(seconds, work, ...)
		local thread = __thread(work)
		__queue(seconds, thread, ...)
		return thread
	end,
	cancel = function(thread)
		for index, entry in __waiting do
			if entry.thread == thread then
				table.remove(__waiting, index)
				break
			end
		end
		coroutine.close(thread)
	end,
}

-- Runs `work` to its end, with everything it starts, and returns what it returns. What is still waiting then is dropped.
local function __run(work)
	local results = nil
	__resume(coroutine.create(function()
		results = table.pack(work())
	end))
	while results == nil do
		local nextIndex = nil
		for index, entry in __waiting do
			local best = if nextIndex ~= nil then __waiting[nextIndex] else nil
			if best == nil or entry.at < best.at or (entry.at == best.at and entry.order < best.order) then
				nextIndex = index
			end
		end
		if nextIndex == nil then
			error("the spec waits for something that never happens")
		end
		local entry = table.remove(__waiting, nextIndex)
		__now = math.max(__now, entry.at)
		__resume(entry.thread, table.unpack(entry.arguments, 1, entry.arguments.n))
	end
	table.clear(__waiting)
	return table.unpack(results, 1, results.n)
end

local function __signal()
	local handlers = {}
	return {
		Connect = function(_, handler)
			local connection = { Connected = true }
			function connection:Disconnect()
				self.Connected = false
				handlers[connection] = nil
			end
			handlers[connection] = handler
			return connection
		end,
		Fire = function(_, ...)
			for _, handler in table.clone(handlers) do
				task.spawn(handler, ...)
			end
		end,
	}
end

local __nodes = {}
local __methods = {}
local __nodeMeta = {}

local function __node(class, name)
	local node = setmetatable({}, __nodeMeta)
	__nodes[node] = { class = class, values = { Name = name or class }, children = {}, attributes = {}, parent = nil }
	if class == "RemoteEvent" then
		__nodes[node].values.OnServerEvent = __signal()
		__nodes[node].values.FireClient = function() end
	end
	return node
end

__nodeMeta.__index = function(node, key)
	local data = __nodes[node]
	if key == "Parent" then
		return data.parent
	elseif key == "ClassName" then
		return data.class
	elseif data.values[key] ~= nil then
		return data.values[key]
	elseif __methods[key] ~= nil then
		return __methods[key]
	end
	return __methods.FindFirstChild(node, key)
end

__nodeMeta.__newindex = function(node, key, value)
	local data = __nodes[node]
	if key ~= "Parent" then
		data.values[key] = value
		return
	end
	if data.parent ~= nil then
		local siblings = __nodes[data.parent].children
		table.remove(siblings, table.find(siblings, node))
	end
	data.parent = value
	if value ~= nil then
		table.insert(__nodes[value].children, node)
	end
end

function __methods.FindFirstChild(node, name)
	for _, child in __nodes[node].children do
		if __nodes[child].values.Name == name then
			return child
		end
	end
	return nil
end
function __methods.WaitForChild(node, name)
	return __methods.FindFirstChild(node, name)
		or error(`{__nodes[node].values.Name} has no child named {name} (roblox-stub)`)
end
function __methods.GetChildren(node)
	return table.clone(__nodes[node].children)
end
function __methods.IsA(node, class)
	return __nodes[node].class == class
end
function __methods.GetAttribute(node, name)
	return __nodes[node].attributes[name]
end
function __methods.GetAttributes(node)
	return table.clone(__nodes[node].attributes)
end
function __methods.SetAttribute(node, name, value)
	__nodes[node].attributes[name] = value
end
function __methods.Clone(node)
	local data = __nodes[node]
	local copy = __node(data.class)
	__nodes[copy].values = table.clone(data.values)
	__nodes[copy].attributes = table.clone(data.attributes)
	for _, child in data.children do
		__methods.Clone(child).Parent = copy
	end
	return copy
end
function __methods.Destroy(node)
	node.Parent = nil
end

local Instance = {
	new = function(class, parent)
		local node = __node(class)
		node.Parent = parent
		return node
	end,
}

local Random = {
	new = function(seed)
		math.randomseed(seed or 1)
		return {
			NextNumber = function()
				return math.random()
			end,
			NextInteger = function(_, low, high)
				return math.random(low, high)
			end,
		}
	end,
}

-- Enum.Anything.Item is always the same table, so items compare as they should.
local Enum = setmetatable({}, {
	__index = function(enums, name)
		local items = setmetatable({}, {
			__index = function(self, item)
				local value = { Name = item }
				rawset(self, item, value)
				return value
			end,
		})
		rawset(enums, name, items)
		return items
	end,
})

local function warn() end

local __json = {}
local function __encode(value)
	if type(value) == "table" then
		local parts = {}
		if #value > 0 or next(value) == nil then
			for index, item in ipairs(value) do
				parts[index] = __encode(item)
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		for key, item in value do
			table.insert(parts, __encode(tostring(key)) .. ":" .. __encode(item))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	elseif type(value) == "string" then
		if utf8.len(value) == nil then
			error("Can't convert to JSON")
		end
		return string.format("%q", value)
	end
	return tostring(value)
end

local __services = {}
local game = {
	GetService = function(_, name)
		if __services[name] == nil then
			__services[name] = __node(name)
		end
		return __services[name]
	end,
}

do
	local http = game:GetService("HttpService")
	local made = 0
	http.GenerateGUID = function()
		made += 1
		return `guid-{made}`
	end
	http.JSONEncode = function(_, value)
		local text = __encode(value)
		__json[text] = value
		return text
	end
	-- Only text JSONEncode made can be read back.
	http.JSONDecode = function(_, text)
		return __json[text] or error("Can't parse JSON")
	end

	local run = game:GetService("RunService")
	run.Heartbeat = __signal()
	run.IsStudio = function()
		return false
	end

	local players = game:GetService("Players")
	players.PlayerAdded = __signal()
	players.PlayerRemoving = __signal()
	players.GetPlayers = players.GetChildren
	players.GetPlayerByUserId = function(_, id)
		for _, player in players:GetChildren() do
			if player.UserId == id then
				return player
			end
		end
		return nil
	end

	game:GetService("Workspace").GetServerTimeNow = function()
		return __now
	end

	local function modules(names, parent)
		for _, name in names do
			local module = __node("ModuleScript", name)
			module.Source = ""
			module.Parent = parent
		end
	end
	local shared = __node("Folder", "Shared")
	shared.Parent = game:GetService("ReplicatedStorage")
	modules(__sharedNames, shared)
	modules(__serverNames, game:GetService("ServerScriptService"))
end

-- A module script (or a copy of one) stands for the module of its name.
local function require(module)
	return load(module.Name)
end
