-- Checks for what the art looks like once it is built, which no simulation check sees: the lines painted on every ring's
-- canvas can be seen, the crests lean the way they are drawn to, and no robot sinks into the canvas in a key pose. Runs
-- without Studio through scripts/run-art-specs.ps1, which bundles the real modules with a small stand-in for Roblox
-- (scripts/art-stub.luau) and passes it the bundle's `load` and that stand-in.

-- A sole's block is a little bigger than the mesh in it, so its corners may dip this far below the floor.
local SOLE_ROOM = 0.2
-- How far a crown's point may end from the middle of its gem.
local GEM_ROOM = 0.07

return function(stub): (number, { string })
	local load, Vector3, CFrame, Instance = stub.load, stub.Vector3, stub.CFrame, stub.Instance
	local FightConfig = load("FightConfig")
	local FoundryLayout = load("FoundryLayout")
	local RobotSkeleton = load("RobotSkeleton")
	local passed = 0
	local failures: { string } = {}

	local function check(name: string, condition: boolean, detail: any?)
		if condition then
			passed += 1
		else
			table.insert(failures, if detail ~= nil then `{name} ({detail})` else name)
		end
	end

	-- The canvas, from straight above: what is painted at a point is the highest flat disc over it.
	do
		local Arena = load("Arena")

		local function discs(model)
			local list = {}
			for _, part in model:GetDescendants() do
				if part.Shape == "Cylinder" and math.abs(part.CFrame.RightVector.Y) > 0.999 then
					table.insert(list, {
						name = part.Name,
						center = part.CFrame.Position,
						radius = part.Size.Y / 2,
						top = part.CFrame.Position.Y + part.Size.X / 2,
					})
				end
			end
			return list
		end

		-- The name of the top disc at (x, z) that is no higher than a robot's ankle, and how far it is above the next.
		local function painted(list, x: number, z: number): (string, number)
			local name, top, under = "nothing", -math.huge, -math.huge
			for _, disc in list do
				local reach = math.sqrt((x - disc.center.X) ^ 2 + (z - disc.center.Z) ^ 2)
				if reach <= disc.radius and disc.top < FightConfig.GroundY + 0.3 then
					if disc.top > top then
						name, top, under = disc.name, disc.top, top
					elseif disc.top > under then
						under = disc.top
					end
				end
			end
			return name, top - under
		end

		for index, spec in FoundryLayout.Rings do
			local parent = Instance.new("Folder")
			local model = if spec.pit then Arena.buildPit(parent, spec) else Arena.build(parent)
			local list = discs(model)
			local center = spec.center
			for _, line in { { "CanvasCenter", 3.4 }, { "CanvasEdge", FightConfig.RingRadius - 0.6 } } do
				-- To the north, clear of the start marks on the east and west.
				local name, gap = painted(list, center.X, center.Z - line[2])
				check(`{spec.name}'s {line[1]} line can be seen`, name == line[1], name)
				check(`{spec.name}'s {line[1]} line does not flicker`, gap >= 0.01, gap)
			end
			for mark, side in { -1, 1 } do
				for _, inward in { 0, 1 } do
					local x = center.X + side * (FightConfig.StartHalfDistance - inward)
					local name, gap = painted(list, x, center.Z)
					check(`{spec.name}'s start mark {mark} can be seen`, name == "StartMark" .. mark, name)
					check(`{spec.name}'s start mark {mark} does not flicker`, gap >= 0.01, gap)
				end
			end
			check(`ring {index} is built around its center`, painted(list, center.X, center.Z) ~= "nothing")
		end
	end

	-- The crests. A robot faces -Z.
	do
		local RobotKits = load("RobotKits")

		local function upOf(piece)
			return CFrame.fromEulerAnglesYXZ(math.rad(piece.rot.X), math.rad(piece.rot.Y), math.rad(piece.rot.Z)).UpVector
		end

		local band, points, gems = nil, {}, {}
		for _, piece in RobotKits.CrestCrown do
			if piece.shape == "box" then
				table.insert(points, piece)
			elseif piece.shape == "ball" then
				table.insert(gems, piece)
			else
				band = band or piece
			end
		end
		check("the crown has five points and a gem for each", #points == 5 and #gems == 5, #points)
		for index, point in points do
			local out = point.center - band.center
			out = Vector3.new(out.X, 0, out.Z).Unit
			local lean = upOf(point):Dot(out)
			check(`crown point {index} leans out`, lean > 0.1, lean)
			local tip = point.center + upOf(point) * (point.size.Y / 2)
			local nearest = math.huge
			for _, gem in gems do
				nearest = math.min(nearest, (gem.center - tip).Magnitude)
			end
			check(`crown point {index} ends in its gem`, nearest < GEM_ROOM, nearest)
		end

		for index, blade in RobotKits.CrestMohawk do
			-- The dark strip the blades stand on lies flat.
			if blade.role ~= "Dark" then
				local lean = upOf(blade).Z
				check(`mohawk piece {index} is swept back`, lean > 0.1, lean)
			end
		end

		-- Every crest reaches down into every frame's head, however low that head is.
		for frameName, def in load("RobotRigs") do
			local headTop = -math.huge
			for _, part in def.parts do
				if part.joint == "Head" then
					headTop = math.max(headTop, part.center.Y + part.size.Y / 2)
				end
			end
			for crest, pieces in RobotKits do
				local root = math.huge
				for _, piece in pieces do
					root = math.min(root, piece.center.Y - math.abs(upOf(piece).Y) * piece.size.Y / 2)
				end
				check(`{crest} sits on {frameName}'s head`, root < headTop, root - headTop)
			end
		end
	end

	-- The key poses, on every frame: the feet stay out of the canvas. Clips between two keys may still dip a little.
	do
		local clipData = load("RobotClips")
		for frameName, def in load("RobotRigs") do
			local rig = RobotSkeleton.newRig(def)
			local lowest, where = math.huge, ""
			for clipName, clip in RobotSkeleton.compileClips(rig, clipData) do
				for _, key in clip.keys do
					local joints, parts = {}, {}
					RobotSkeleton.solve(rig, key.pose, CFrame.identity, false, joints, parts)
					for index, part in def.parts do
						if part.joint == "FootL" or part.joint == "FootR" then
							local frame, half = parts[index], part.size * 0.5
							local low = frame.Position.Y
								- math.abs(frame.RightVector.Y) * half.X
								- math.abs(frame.UpVector.Y) * half.Y
								- math.abs(frame.LookVector.Y) * half.Z
							if low < lowest then
								lowest, where = low, `{clipName} at {key.u}`
							end
						end
					end
				end
			end
			check(`{frameName}'s feet stay out of the canvas`, lowest > -SOLE_ROOM, `{lowest} in {where}`)
		end
	end

	return passed, failures
end
