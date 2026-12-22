--!strict

-- Checks of where a fight is drawn from: the robots' drawn positions across a new round, and how far the fight camera
-- goes. scripts/run-view-specs.ps1 runs it outside Studio and hands it `stub`, which stands in for the few Roblox objects
-- the two modules touch (see scripts/view-stub.luau).

local FRAME = 1 / 60

type Pair = { x: number, z: number, angle: number, dist: number }

-- A moment of a match, and the pairs that can be seen in it when that is not every one.
type Moment = { name: string, phase: number, frame: number, reason: number?, fallen: number?, pairs: { Pair }? }

return function(stub: any): (number, { string })
	local passed = 0
	local failures: { string } = {}

	local function check(name: string, condition: boolean, detail: string?)
		if condition then
			passed += 1
		else
			table.insert(failures, if detail ~= nil then `{name}: {detail}` else name)
		end
	end

	local FightConfig = stub.load("FightConfig")
	local FightSim = stub.load("FightSim")
	local MatchFlow = stub.load("MatchFlow")
	local Phase, Reason = MatchFlow.Phase, MatchFlow.Reason

	-- The drawn positions ------------------------------------------------------------------------------------------------
	do
		local FighterView = stub.load("FighterView")

		local a = FightSim.newFighter(0, 0)
		local b = FightSim.newFighter(0, 0)
		local viewA, viewB
		local now = 0
		local function draw()
			now += FRAME
			FighterView.update(viewA, a, b, now, false, false)
			FighterView.update(viewB, b, a, now, true, false)
		end
		-- Two fighters drawn standing where a round left them.
		local function stand(ax: number, az: number, bx: number, bz: number)
			FightSim.reset(a, b)
			a.x, a.z, b.x, b.z = ax, az, bx, bz
			viewA = FighterView.new(stub.model(), { rig = {}, clips = {} })
			viewB = FighterView.new(stub.model(), { rig = {}, clips = {} })
			for _ = 1, 30 do
				draw()
			end
		end
		local function off(view: any, fighter: any): number
			return math.sqrt((view.drawX - fighter.x) ^ 2 + (view.drawZ - fighter.z) ^ 2)
		end
		-- Plays a round end out with the real match flow and draws the first frame of the round after it.
		local function nextRound(reason: number)
			local match = MatchFlow.new()
			MatchFlow.start(match, MatchFlow.Mode.Rounds)
			match.phase = Phase.RoundEnd
			match.reason = reason
			match.result = MatchFlow.Result.A
			match.winsA = 1
			while not MatchFlow.step(match, a, b) do
				draw()
			end
			FightSim.reset(a, b)
			draw()
			return match
		end
		local function onMarks(name: string)
			check(`{name}: the first robot is on its mark at once`, off(viewA, a) == 0, `{off(viewA, a)} studs off`)
			check(`{name}: the second robot is on its mark at once`, off(viewB, b) == 0, `{off(viewB, b)} studs off`)
		end

		stand(9, 6, 11, 8)
		b.hp = 0
		b.state = FightSim.State.KO
		local match = nextRound(Reason.KO)
		check("the round after a knockout has begun", match.phase == Phase.Intro and match.round == 2)
		onMarks("after a knockout")

		stand(-10, 5, -7, 7)
		nextRound(Reason.Time)
		onMarks("after a round that ran out of time")

		stand(4, -12, 1, -11)
		FightSim.reset(a, b)
		draw()
		onMarks("after a restart in the middle of a fight")

		-- A rollback correction anywhere else still glides, and dies out.
		stand(-5, 2, 1, 2)
		a.x += 1.5
		draw()
		local first = off(viewA, a)
		check("a correction is hidden at first", first > 0.7 and first < 1.5, `{first} studs`)
		for _ = 1, 40 do
			draw()
		end
		check("a correction dies out", off(viewA, a) < 0.01, `{off(viewA, a)} studs`)

		-- Taking back a knockout that was only predicted is a correction too.
		stand(-5, 2, 1, 2)
		a.hp = 0
		draw()
		a.hp = 40
		a.x += 1.5
		draw()
		check("taking back a predicted knockout glides", off(viewA, a) > 0.7, `{off(viewA, a)} studs`)

		-- Walking is drawn exactly, across a mark as well.
		stand(-3.2, 0, 3, 0)
		local worst = 0
		for _ = 1, 10 do
			a.x += 0.1
			draw()
			worst = math.max(worst, off(viewA, a))
		end
		check("walking over a mark is drawn exactly", worst == 0, `{worst} studs`)
	end

	-- The fight camera ---------------------------------------------------------------------------------------------------
	do
		local CameraRig = stub.load("CameraRig")
		local LIMIT = FightConfig.CameraMaxRadius
		local edge = FightConfig.RingRadius - FightConfig.BodyRadius

		-- Every way a pair can stand: around the ring, from the middle to the ropes, near and far apart.
		local pairsToTry: { Pair } = {}
		for _, dist in { 2.2, 6, 14, 26 } do
			for turn = 0, 330, 30 do
				for spot = 0, 330, 30 do
					for _, radius in { 0, 7, 13.9 } do
						local angle = math.rad(turn)
						local x = math.cos(math.rad(spot)) * radius
						local z = math.sin(math.rad(spot)) * radius
						local hx, hz = math.cos(angle) * dist / 2, math.sin(angle) * dist / 2
						local inside = math.max((x - hx) ^ 2 + (z - hz) ^ 2, (x + hx) ^ 2 + (z + hz) ^ 2)
						if inside <= edge * edge + 1e-6 then
							table.insert(pairsToTry, { x = x, z = z, angle = angle, dist = dist })
						end
					end
				end
			end
		end

		-- The camera, settled, for a pair at a moment of the match.
		local function settle(window: { number }, touch: boolean, pair: Pair, moment: any): any
			local camera = stub.camera(window[1], window[2])
			local rig = CameraRig.new(camera)
			local hx, hz = math.cos(pair.angle) * pair.dist / 2, math.sin(pair.angle) * pair.dist / 2
			for _ = 1, 3 do
				CameraRig.update(rig, {
					dt = 10,
					now = 0,
					meX = pair.x - hx,
					meZ = pair.z - hz,
					foeX = pair.x + hx,
					foeZ = pair.z + hz,
					touch = touch,
					phase = moment.phase,
					phaseFrame = moment.frame,
					reason = moment.reason or Reason.None,
					fallen = moment.fallen or 0,
					shake = 0,
					punch = 0,
				})
			end
			return camera
		end

		-- How far off the middle of the view a point is, as a share of half the view's width and height.
		local function onScreen(camera: any, x: number, y: number, z: number): (number, number)
			local at, look = camera.CFrame.Position, camera.CFrame.LookVector
			local dx, dy, dz = x - at.X, y - at.Y, z - at.Z
			local flat = math.sqrt(look.X * look.X + look.Z * look.Z)
			local rightX, rightZ = -look.Z / flat, look.X / flat
			local depth = dx * look.X + dy * look.Y + dz * look.Z
			local across = dx * rightX + dz * rightZ
			local up = dy * flat - (dx * look.X + dz * look.Z) / flat * look.Y
			local tall = math.tan(math.rad(camera.FieldOfView / 2)) * depth
			return across / (tall * camera.ViewportSize.X / camera.ViewportSize.Y), up / tall
		end

		local windows = {
			{ name = "a desktop window", size = { 1920, 1080 }, touch = false },
			{ name = "a phone", size = { 844, 390 }, touch = true },
			{ name = "a tablet", size = { 1024, 768 }, touch = true },
			{ name = "a square window", size = { 800, 800 }, touch = false },
			{ name = "a tall window", size = { 600, 1000 }, touch = false },
		}
		-- A round is announced with the robots on their marks; the rest can happen anywhere in the ring.
		local marks: Pair = { x = 0, z = 0, angle = 0, dist = FightConfig.StartHalfDistance * 2 }
		local moments: { Moment } = {
			{ name = "as the round is announced", phase = Phase.Intro, frame = 0, pairs = { marks } },
			{ name = "halfway through the opening sweep", phase = Phase.Intro, frame = 30, pairs = { marks } },
			{ name = "in the fight", phase = Phase.Fight, frame = 100 },
			{ name = "with the player down", phase = Phase.RoundEnd, frame = 40, reason = Reason.KO, fallen = 1 },
			{ name = "with the opponent down", phase = Phase.RoundEnd, frame = 40, reason = Reason.KO, fallen = 2 },
			{ name = "after a round ran out of time", phase = Phase.RoundEnd, frame = 60, reason = Reason.Time },
			{ name = "beside the result card", phase = Phase.MatchEnd, frame = 60, reason = Reason.KO },
		}
		for _, window in windows do
			for _, moment in moments do
				local farthest = 0
				for _, pair in moment.pairs or pairsToTry do
					local at = settle(window.size, window.touch, pair, moment).CFrame.Position
					farthest = math.max(farthest, math.sqrt(at.X * at.X + at.Z * at.Z))
				end
				check(
					`in {window.name}, {moment.name}, the camera stays inside the barricade`,
					farthest <= LIMIT + 0.01,
					`{string.format("%.1f", farthest)} studs from the middle, the limit is {LIMIT}`
				)
			end
		end

		-- Stopping it there may not cost the result card's view of the winner: the pair stands left of the card, whole.
		local result = moments[7]
		for index = 1, 2 do
			local window = windows[index]
			local left, right, low, high = 0, -1, 0, 0
			for _, pair in pairsToTry do
				if pair.dist <= 6 then
					local camera = settle(window.size, window.touch, pair, result)
					local across, down = onScreen(camera, pair.x, 0.6, pair.z)
					local _, up = onScreen(camera, pair.x, 10.1, pair.z)
					left, right = math.min(left, across), math.max(right, across)
					low, high = math.min(low, down), math.max(high, up)
				end
			end
			check(
				`in {window.name}, the pair stands left of the result card`,
				left > -0.55 and right < -0.35,
				`{string.format("%.2f to %.2f", left, right)} of half the view`
			)
			check(
				`in {window.name}, the winner is whole beside the result card`,
				low > -1 and high < 1,
				`{string.format("%.2f to %.2f", low, high)} of half the view`
			)
		end

		-- With room all around, nothing holds the camera back: the opening sweep is as wide as it was made.
		local wide = settle({ 1920, 1080 }, false, marks, moments[1]).CFrame.Position
		local wideDistance = math.sqrt(wide.X * wide.X + wide.Z * wide.Z)
		local close = settle({ 1920, 1080 }, false, marks, moments[3]).CFrame.Position
		local closeDistance = math.sqrt(close.X * close.X + close.Z * close.Z)
		check(
			"the opening sweep keeps its width",
			math.abs(wideDistance / closeDistance - 1.42) < 0.01,
			`{wideDistance}`
		)
	end

	return passed, failures
end
