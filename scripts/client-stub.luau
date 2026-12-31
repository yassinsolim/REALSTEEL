-- Just enough of Roblox for ClientSpec to run without Studio (see run-client-specs.ps1, which puts this at the top of its
-- bundle, after `__modules` and `load`). Instances are nodes with properties, children, attributes and events; GUI objects
-- also know where they are on the screen, UIScale included. Time only passes in Stub.advance. It checks no types and
-- knows no real assets, input or rendering: those are for luau-lsp and Studio.

local Stub = {}

-- Time ----------------------------------------------------------------------------------------------------------------

local __now = 0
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

local task = {
	wait = function(seconds)
		local started = __now
		__queue(seconds, coroutine.running())
		coroutine.yield()
		return __now - started
	end,
	spawn = function(work, ...)
		__resume(coroutine.create(work), ...)
	end,
	delay = function(seconds, work, ...)
		__queue(seconds, coroutine.create(work), ...)
	end,
}

local function time()
	return __now
end

-- Runs everything that is due within the next `seconds`, in order.
function Stub.advance(seconds)
	local target = __now + seconds
	while true do
		local nextIndex = nil
		for index, entry in __waiting do
			local best = if nextIndex ~= nil then __waiting[nextIndex] else nil
			if
				entry.at <= target
				and (best == nil or entry.at < best.at or (entry.at == best.at and entry.order < best.order))
			then
				nextIndex = index
			end
		end
		if nextIndex == nil then
			break
		end
		local entry = table.remove(__waiting, nextIndex)
		__now = math.max(__now, entry.at)
		__resume(entry.thread, table.unpack(entry.arguments, 1, entry.arguments.n))
	end
	__now = target
end

-- Values --------------------------------------------------------------------------------------------------------------

local Vector2 = {}
do
	local meta = {}
	function Vector2.new(x, y)
		return setmetatable({ X = x or 0, Y = y or 0 }, meta)
	end
	meta.__index = function(self, key)
		local length = math.sqrt(self.X * self.X + self.Y * self.Y)
		if key == "Magnitude" then
			return length
		elseif key == "Unit" then
			return Vector2.new(self.X / length, self.Y / length)
		end
		error(`Vector2 has no {key} (client-stub)`)
	end
	meta.__add = function(a, b)
		return Vector2.new(a.X + b.X, a.Y + b.Y)
	end
	meta.__sub = function(a, b)
		return Vector2.new(a.X - b.X, a.Y - b.Y)
	end
	meta.__div = function(a, b)
		return Vector2.new(a.X / b, a.Y / b)
	end
	meta.__eq = function(a, b)
		return a.X == b.X and a.Y == b.Y
	end
	Vector2.zero = Vector2.new(0, 0)
end

local Vector3 = {
	new = function(x, y, z)
		return { X = x or 0, Y = y or 0, Z = z or 0 }
	end,
}

local UDim = {
	new = function(scale, offset)
		return { Scale = scale or 0, Offset = offset or 0 }
	end,
}

local UDim2 = {}
function UDim2.new(scaleX, offsetX, scaleY, offsetY)
	return { X = UDim.new(scaleX, offsetX), Y = UDim.new(scaleY, offsetY) }
end
function UDim2.fromOffset(x, y)
	return UDim2.new(0, x, 0, y)
end
function UDim2.fromScale(x, y)
	return UDim2.new(x, 0, y, 0)
end

local Color3 = {
	new = function(r, g, b)
		return { R = r, G = g, B = b }
	end,
	fromRGB = function(r, g, b)
		return { R = r / 255, G = g / 255, B = b / 255 }
	end,
}

local TweenInfo = {
	new = function(seconds)
		return { Time = seconds or 1 }
	end,
}

local Random = {
	new = function(seed)
		math.randomseed(seed or 1)
		return {
			NextNumber = function(_, low, high)
				return (low or 0) + math.random() * ((high or 1) - (low or 0))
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

-- Instances -----------------------------------------------------------------------------------------------------------

local function __signal()
	local handlers = {}
	local signal = {}
	function signal.Connect(_, handler)
		local connection = {}
		function connection.Disconnect()
			handlers[connection] = nil
		end
		handlers[connection] = handler
		return connection
	end
	function signal.Once(self, handler)
		local connection
		connection = self:Connect(function(...)
			connection:Disconnect()
			handler(...)
		end)
		return connection
	end
	function signal.Fire(_, ...)
		for _, handler in table.clone(handlers) do
			task.spawn(handler, ...)
		end
	end
	return signal
end

local EVENTS = {
	Activated = true,
	Completed = true,
	InputBegan = true,
	InputChanged = true,
	InputEnded = true,
	Loaded = true,
	RenderStepped = true,
	WindowFocusReleased = true,
}
-- Properties that may be nil, which any other property that was never set is not: reading one is a mistake in the stub.
local EMPTY = { CurrentCamera = true, SelectedObject = true }

local function __defaults(class)
	if class == "Sound" then
		return { IsLoaded = false, IsPlaying = false, TimeLength = 0, TimePosition = 0, PlaybackSpeed = 1, Volume = 0.5 }
	elseif class == "UIScale" then
		return { Scale = 1 }
	end
	return { AnchorPoint = Vector2.zero, Position = UDim2.new(), Size = UDim2.new(), Visible = true }
end

local __nodes = {}
local __methods = {}
local __nodeMeta = {}

local function __node(class)
	local node = setmetatable({}, __nodeMeta)
	local values = __defaults(class)
	values.Name = class
	__nodes[node] = { class = class, values = values, children = {}, attributes = {}, events = {}, parent = nil }
	return node
end

local function __ownScale(node)
	for _, child in __nodes[node].children do
		if child.ClassName == "UIScale" then
			return child.Scale
		end
	end
	return 1
end

-- Where a GUI object is: its top left corner, its size, and the scale its offsets are multiplied by. A UIScale scales the
-- object it is in and everything inside it.
local function __place(node)
	local data = __nodes[node]
	if data.class == "ScreenGui" then
		return Vector2.zero, data.values.AbsoluteSize, 1
	end
	local corner, room, scale = __place(data.parent)
	local own = __ownScale(node)
	local values = data.values
	local size, position, anchor = values.Size, values.Position, values.AnchorPoint
	local width = (room.X * size.X.Scale + size.X.Offset * scale) * own
	local height = (room.Y * size.Y.Scale + size.Y.Offset * scale) * own
	return Vector2.new(
		corner.X + room.X * position.X.Scale + position.X.Offset * scale - width * anchor.X,
		corner.Y + room.Y * position.Y.Scale + position.Y.Offset * scale - height * anchor.Y
	),
		Vector2.new(width, height),
		scale * own
end

__nodeMeta.__index = function(node, key)
	local data = __nodes[node]
	if key == "Parent" then
		return data.parent
	elseif key == "ClassName" then
		return data.class
	elseif key == "AbsolutePosition" then
		return (__place(node))
	elseif key == "AbsoluteSize" then
		local _, size = __place(node)
		return size
	elseif data.values[key] ~= nil then
		return data.values[key]
	elseif __methods[key] ~= nil then
		return __methods[key]
	elseif EVENTS[key] then
		data.events[key] = data.events[key] or __signal()
		return data.events[key]
	elseif EMPTY[key] then
		return nil
	end
	error(`{data.class} "{data.values.Name}" has no {key} (client-stub)`)
end

__nodeMeta.__newindex = function(node, key, value)
	local data = __nodes[node]
	if key ~= "Parent" then
		data.values[key] = value
		local changed = data.events[`{key} changed`]
		if changed ~= nil then
			changed:Fire()
		end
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

function __methods.GetPropertyChangedSignal(node, key)
	local events = __nodes[node].events
	events[`{key} changed`] = events[`{key} changed`] or __signal()
	return events[`{key} changed`]
end
function __methods.FindFirstChild(node, name)
	for _, child in __nodes[node].children do
		if child.Name == name then
			return child
		end
	end
	return nil
end
function __methods.FindFirstChildOfClass(node, class)
	for _, child in __nodes[node].children do
		if child.ClassName == class then
			return child
		end
	end
	return nil
end
function __methods.WaitForChild(node, name)
	return node:FindFirstChild(name) or error(`{node.Name} has no child named {name} (client-stub)`)
end
function __methods.GetChildren(node)
	return table.clone(__nodes[node].children)
end
function __methods.GetDescendants(node)
	local list = {}
	for _, child in __nodes[node].children do
		table.insert(list, child)
		for _, below in child:GetDescendants() do
			table.insert(list, below)
		end
	end
	return list
end
function __methods.IsDescendantOf(node, ancestor)
	local above = node.Parent
	while above ~= nil and above ~= ancestor do
		above = above.Parent
	end
	return above ~= nil
end
function __methods.IsA(node, class)
	return __nodes[node].class == class
end
function __methods.GetAttribute(node, name)
	return __nodes[node].attributes[name]
end
function __methods.SetAttribute(node, name, value)
	__nodes[node].attributes[name] = value
end
function __methods.Clone(node)
	local data = __nodes[node]
	local copy = __node(data.class)
	__nodes[copy].values = table.clone(data.values)
	return copy
end
-- As in Roblox, a destroyed instance leaves the tree and its events reach nobody.
function __methods.Destroy(node)
	for _, child in node:GetChildren() do
		child:Destroy()
	end
	node.Parent = nil
	table.clear(__nodes[node].events)
end
function __methods.Play(sound)
	sound.IsPlaying = true
end

local Instance = { new = __node }

-- Services ------------------------------------------------------------------------------------------------------------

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
	local shared = __node("Folder")
	shared.Name = "Shared"
	shared.Parent = game:GetService("ReplicatedStorage")

	game:GetService("UserInputService").PreferredInput = Enum.PreferredInput.Touch
	game:GetService("Workspace").CurrentCamera = __node("Camera")
	game:GetService("ContentProvider").PreloadAsync = function() end
	game:GetService("Debris").AddItem = function(_, item, seconds)
		task.delay(seconds, function()
			item:Destroy()
		end)
	end

	-- A tween jumps to its goal when its time is up.
	game:GetService("TweenService").Create = function(_, target, info, goals)
		local tween = __node("Tween")
		local running = false
		tween.Play = function()
			running = true
			task.delay(info.Time, function()
				if running then
					running = false
					for key, value in goals do
						target[key] = value
					end
					tween.Completed:Fire()
				end
			end)
		end
		tween.Cancel = function()
			running = false
		end
		return tween
	end

	local run = game:GetService("RunService")
	run.IsResimulating = function()
		return false
	end
	run.BindToSimulation = function(_, step)
		Stub.step = step
		return { Disconnect = function() end }
	end
end

Stub.game = game
Stub.Enum = Enum
Stub.Instance = Instance
Stub.Vector2 = Vector2
Stub.Vector3 = Vector3
Stub.load = load

-- Gives the window this much room: a ScreenGui with the default insets is as tall as the window without Roblox's top bar.
local TOP_BAR = 58
function Stub.resize(gui, width, height)
	game:GetService("Workspace").CurrentCamera.ViewportSize = Vector2.new(width, height)
	gui.AbsoluteSize = Vector2.new(width, height - TOP_BAR)
end

-- The download of a sound finishes.
function Stub.finishLoading(sound, seconds)
	sound.TimeLength = seconds
	sound.IsLoaded = true
	sound.Loaded:Fire(sound.SoundId)
end
