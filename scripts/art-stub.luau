-- Stands in for the parts of Roblox that the venue's builders and the robots' skeleton touch, so tests/ArtSpec.luau can
-- run without Studio. run-art-specs.ps1 puts this file at the top of its bundle, after `load`, the function that gives a
-- bundled module. Vectors and frames do the real math; instances only keep the properties they are given and their
-- children.

local Vector3, CFrame, Color3, Vector2
do
	local V3 = {}
	local function new(x, y, z)
		return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V3)
	end
	local methods = {
		Dot = function(a, b)
			return a.X * b.X + a.Y * b.Y + a.Z * b.Z
		end,
		Cross = function(a, b)
			return new(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
		end,
		Lerp = function(a, b, alpha)
			return a + (b - a) * alpha
		end,
	}
	V3.__index = function(self, key)
		if key == "Magnitude" then
			return math.sqrt(self.X * self.X + self.Y * self.Y + self.Z * self.Z)
		elseif key == "Unit" then
			return self / self.Magnitude
		end
		return methods[key]
	end
	V3.__add = function(a, b)
		return new(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
	end
	V3.__sub = function(a, b)
		return new(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end
	V3.__unm = function(a)
		return new(-a.X, -a.Y, -a.Z)
	end
	V3.__mul = function(a, b)
		if type(a) == "number" then
			return new(a * b.X, a * b.Y, a * b.Z)
		elseif type(b) == "number" then
			return new(a.X * b, a.Y * b, a.Z * b)
		end
		return new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
	end
	V3.__div = function(a, scale)
		return new(a.X / scale, a.Y / scale, a.Z / scale)
	end
	Vector3 = {
		new = new,
		zero = new(0, 0, 0),
		one = new(1, 1, 1),
		xAxis = new(1, 0, 0),
		yAxis = new(0, 1, 0),
		zAxis = new(0, 0, 1),
	}

	-- A frame is a position and the directions its right, up and back sides face.
	local CF = {}
	local function frame(position, right, up, back)
		return setmetatable({ Position = position, RightVector = right, UpVector = up, back = back }, CF)
	end
	local function turn(cframe, vector)
		return cframe.RightVector * vector.X + cframe.UpVector * vector.Y + cframe.back * vector.Z
	end
	CF.__index = function(self, key)
		if key == "LookVector" then
			return -rawget(self, "back")
		end
		return nil
	end
	CF.__mul = function(a, b)
		if getmetatable(b) == V3 then
			return a.Position + turn(a, b)
		end
		return frame(a.Position + turn(a, b.Position), turn(a, b.RightVector), turn(a, b.UpVector), turn(a, b.back))
	end
	local function at(position)
		return frame(position, Vector3.xAxis, Vector3.yAxis, Vector3.zAxis)
	end
	local function rotX(angle)
		local c, s = math.cos(angle), math.sin(angle)
		return frame(Vector3.zero, Vector3.xAxis, new(0, c, s), new(0, -s, c))
	end
	local function rotY(angle)
		local c, s = math.cos(angle), math.sin(angle)
		return frame(Vector3.zero, new(c, 0, -s), Vector3.yAxis, new(s, 0, c))
	end
	local function rotZ(angle)
		local c, s = math.cos(angle), math.sin(angle)
		return frame(Vector3.zero, new(c, s, 0), new(-s, c, 0), Vector3.zAxis)
	end
	CFrame = {
		identity = at(Vector3.zero),
		new = function(x, y, z)
			return at(if type(x) == "table" then x else new(x, y, z))
		end,
		Angles = function(x, y, z)
			return rotX(x) * rotY(y) * rotZ(z)
		end,
		fromEulerAnglesYXZ = function(x, y, z)
			return rotY(y) * rotX(x) * rotZ(z)
		end,
		lookAt = function(from, target)
			local back = (from - target).Unit
			local side = Vector3.yAxis:Cross(back)
			-- Straight up or down has no side of its own.
			local right = if side.Magnitude < 1e-6 then Vector3.xAxis else side.Unit
			return frame(from, right, back:Cross(right), back)
		end,
	}

	local function color(r, g, b)
		return { R = r, G = g, B = b }
	end
	Color3 = { new = color, fromRGB = color }
	Vector2 = {
		new = function(x, y)
			return { X = x or 0, Y = y or 0 }
		end,
	}
end

-- Only looks: nothing here reads a gradient or how a text is laid out. Random numbers only spread the lamps, so
-- the middle of the range does.
local function blank()
	return {}
end
local ColorSequence, NumberSequence, UDim2 = { new = blank }, { new = blank }, { fromScale = blank }
local Random = {
	new = function()
		return {
			NextNumber = function(_, low, high)
				return ((low or 0) + (high or 1)) / 2
			end,
		}
	end,
}

-- Enum.Material.Neon is the string "Neon", and so on.
local Enum = setmetatable({}, {
	__index = function()
		return setmetatable({}, {
			__index = function(_, name)
				return name
			end,
		})
	end,
})

local Instance = {}
do
	local methods = {
		GetDescendants = function(self)
			local list = {}
			local function visit(instance)
				for _, child in instance.children do
					table.insert(list, child)
					visit(child)
				end
			end
			visit(self)
			return list
		end,
		SetAttribute = function() end,
		PivotTo = function(self, pivot)
			for _, descendant in self:GetDescendants() do
				if descendant.CFrame ~= nil then
					descendant.CFrame = pivot * descendant.CFrame
				end
			end
		end,
	}
	function Instance.new(className)
		return setmetatable({ ClassName = className, children = {}, Transparency = 0, Shape = "Block" }, {
			__index = methods,
			__newindex = function(self, key, value)
				if key == "Parent" then
					table.insert(value.children, self)
				end
				rawset(self, key, value)
			end,
		})
	end
end

local game = {
	GetService = function()
		return { AddTag = function() end }
	end,
}
