-- The parts of Roblox that RobotLibrary touches, for run-library-specs.ps1: instances in a tree (a destroyed one's Parent
-- is locked, as in Roblox), a thread scheduler, and an AssetService whose models the spec sets. An error inside a spawned
-- thread ends only that thread, and waiting far longer than any load takes is an error, so a wait that never ends fails
-- the spec instead of hanging it.

local MAX_WAITS = 1000

local instanceMeta = {}
local methods = {}

local function propsOf(self)
	return rawget(self, "__props")
end

local function childrenOf(self)
	return rawget(self, "__children")
end

instanceMeta.__index = function(self, key)
	local method = methods[key]
	if method ~= nil then
		return method
	end
	local value = propsOf(self)[key]
	if value ~= nil then
		return value
	end
	for _, child in childrenOf(self) do
		if child.Name == key then
			return child
		end
	end
	return nil
end

instanceMeta.__newindex = function(self, key, value)
	local props = propsOf(self)
	if key ~= "Parent" then
		props[key] = value
		return
	end
	if rawget(self, "__destroyed") then
		error(`The Parent property of {props.Name} is locked`, 2)
	end
	local parent = props.Parent
	if parent ~= nil then
		table.remove(childrenOf(parent), table.find(childrenOf(parent), self))
	end
	props.Parent = value
	if value ~= nil then
		table.insert(childrenOf(value), self)
	end
end

local Instance = {}

function Instance.new(className)
	return setmetatable({
		__props = { ClassName = className, Name = className },
		__children = {},
		__attributes = {},
		__destroyed = false,
	}, instanceMeta)
end

function methods:IsA(className)
	return self.ClassName == className
end

function methods:GetChildren()
	return table.clone(childrenOf(self))
end

function methods:GetDescendants()
	local found = {}
	for _, child in childrenOf(self) do
		table.insert(found, child)
		for _, below in child:GetDescendants() do
			table.insert(found, below)
		end
	end
	return found
end

function methods:FindFirstChild(name)
	for _, child in childrenOf(self) do
		if child.Name == name then
			return child
		end
	end
	return nil
end

function methods:ClearAllChildren()
	for _, child in self:GetChildren() do
		child:Destroy()
	end
end

function methods:Destroy()
	self.Parent = nil
	rawset(self, "__destroyed", true)
	self:ClearAllChildren()
end

function methods:SetAttribute(name, value)
	rawget(self, "__attributes")[name] = value
end

function methods:GetAttribute(name)
	return rawget(self, "__attributes")[name]
end

local function typeof(value)
	return if getmetatable(value) == instanceMeta then "Instance" else type(value)
end

local waits = 0
local task = {}

function task.spawn(callback)
	coroutine.resume(coroutine.create(callback))
end

function task.wait()
	waits += 1
	if waits > MAX_WAITS then
		error("waited forever", 0)
	end
end

local ReplicatedStorage = Instance.new("ReplicatedStorage")

-- The spec sets what each asset ID loads: a function that returns the model.
local assets = {}
local AssetService = {}

function AssetService:LoadAssetAsync(id)
	return assets[id]()
end

local services = { AssetService = AssetService, ReplicatedStorage = ReplicatedStorage }
local game = {}

function game:GetService(name)
	return services[name]
end

local warnings = {}
local function warn(message)
	table.insert(warnings, message)
end

local function reset()
	waits = 0
	table.clear(assets)
	table.clear(warnings)
	ReplicatedStorage:ClearAllChildren()
end
