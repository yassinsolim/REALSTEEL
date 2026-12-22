-- Stands in for the parts of Roblox that FighterView and CameraRig touch, so tests/ViewSpec.luau can run without Studio.
-- run-view-specs.ps1 puts this file at the top of its bundle, after `load`, the function that gives a bundled module.
-- Only what the two modules read is here: the math of Vector3, and frames that know where they are and where they look.

local Vector3, CFrame, Color3
do
	local V3 = {}
	local function new(x, y, z)
		return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V3)
	end
	local methods = {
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
	V3.__mul = function(a, scale)
		return new(a.X * scale, a.Y * scale, a.Z * scale)
	end
	V3.__div = function(a, scale)
		return new(a.X / scale, a.Y / scale, a.Z / scale)
	end
	Vector3 = { new = new, zero = new(0, 0, 0), xAxis = new(1, 0, 0) }

	local CF = {}
	CF.__index = CF
	-- Turning a frame in place does not move it, and nothing here reads which way a turned frame looks.
	CF.__mul = function(a)
		return a
	end
	local function frame(position, look)
		return setmetatable({ Position = position, LookVector = look }, CF)
	end
	CFrame = {
		new = function(position)
			return frame(position, new(0, 0, -1))
		end,
		lookAt = function(at, target)
			return frame(at, (target - at).Unit)
		end,
		Angles = function()
			return frame(new(), new(0, 0, -1))
		end,
	}

	local function color(r, g, b)
		return { R = r, G = g, B = b }
	end
	Color3 = { new = color, fromRGB = color }
end

local Enum = { CameraType = { Custom = "Custom", Scriptable = "Scriptable" } }

local typeof = type

local function instance(children)
	return {
		WaitForChild = function(_, name)
			return children[name] or instance({})
		end,
		GetAttribute = function()
			return nil
		end,
	}
end

local game = {
	GetService = function()
		return instance({})
	end,
}

-- The robot itself is built from real meshes and joints; these checks only need to know where it is placed.
__modules.RobotFrames = function()
	return {
		get = function()
			return {}
		end,
	}
end
__modules.RobotRig = function()
	return {
		new = function()
			return {}
		end,
		place = function(robot, _, root)
			robot.placed = root
		end,
		setFlash = function() end,
	}
end
__modules.RobotAnimator = function()
	return {
		new = function()
			return {}
		end,
		update = function()
			return {}, 0
		end,
	}
end

local Stub = {
	load = load,
	Vector3 = Vector3,
	-- A fighter's model, as the server makes it.
	model = function()
		return instance({ Core = {}, HitViz = {} })
	end,
	camera = function(width, height)
		return {
			ViewportSize = { X = width, Y = height },
			CFrame = CFrame.lookAt(Vector3.new(0, 5, 12), Vector3.new(0, 3, 0)),
			FieldOfView = 70,
			CameraType = Enum.CameraType.Custom,
		}
	end,
}
