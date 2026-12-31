--!strict

-- Checks of the client modules that need a few of Roblox's own objects: how a fight reads the players' sticks, the touch
-- controls, the sounds and the reward screens. scripts/run-client-specs.ps1 runs it outside Studio and hands it `stub`,
-- which stands in for those objects (see scripts/client-stub.luau).

local PHONE = { 844, 390 }
local SMALL_PHONE = { 640, 360 }
local TABLET = { 1024, 768 }
local DESKTOP = { 1920, 1080 }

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

	local Enum, Vector2, Vector3 = stub.Enum, stub.Vector2, stub.Vector3
	local UserInputService = stub.game:GetService("UserInputService")

	local function newGui(window: { number }): any
		local gui = stub.Instance.new("ScreenGui")
		stub.resize(gui, window[1], window[2])
		return gui
	end

	local function find(root: any, name: string): any
		for _, item in root:GetDescendants() do
			if item.Name == name then
				return item
			end
		end
		error(`nothing is named {name}`)
	end

	-- The stick in a fight ----------------------------------------------------------------------------------------------
	do
		local FightSim = stub.load("FightSim")
		local Simulation = stub.load("Simulation")

		local stick = Vector2.zero
		local function action(read: () -> any): any
			return { GetState = read }
		end
		local actions: { [string]: any } = {
			move = action(function()
				return stick
			end),
		}
		for _, name in { "jab", "straight", "leftKick", "rightKick", "guard", "dash", "grab" } do
			actions[name] = action(function()
				return false
			end)
		end
		local cores = { stub.Instance.new("Part"), stub.Instance.new("Part") }
		local match = stub.Instance.new("Part")
		match:SetAttribute("TrainingMode", true)
		local ring = Simulation.addRing(cores, match)
		Simulation.setInputs(ring, 1, actions)
		Simulation.start()

		-- How far fighter 1 gets in half a second with the stick held at (x, y).
		local function walked(x: number, y: number): number
			local a, b = FightSim.newFighter(0, 0), FightSim.newFighter(0, 0)
			FightSim.reset(a, b)
			Simulation.writeState(cores[1], a)
			Simulation.writeState(cores[2], b)
			stick = Vector2.new(x, y)
			for _ = 1, 30 do
				stub.step(1 / 60)
			end
			local dx, dz = cores[1]:GetAttribute("PosX") - a.x, cores[1]:GetAttribute("PosZ") - a.z
			return math.sqrt(dx * dx + dz * dz)
		end

		walked(0, 0)
		check("a stick at rest stands still", walked(0, 0) == 0)
		for _, drift in { { 0.08, 0 }, { -0.12, 0.09 }, { 0, -0.19 } } do
			local distance = walked(drift[1], drift[2])
			check(`a stick resting at {drift[1]}, {drift[2]} stands still`, distance == 0, tostring(distance))
		end
		check("a stick past the dead zone walks", walked(0.25, 0) > 0)
		check("and more the further it is pushed", walked(1, 0) > walked(0.5, 0))
		check("a diagonal counts by its length", walked(0.18, 0.18) > 0)
		check("a stick that is not a number stands still", walked(0 / 0, 0) == 0 and walked(0, 0 / 0) == 0)
	end

	-- Touch controls ----------------------------------------------------------------------------------------------------
	do
		local TouchControls = stub.load("TouchControls")
		local states: { [string]: any } = {}
		local fired: { [string]: number } = {}
		local scripted: { [string]: any } = {}
		for _, name in
			{
				"move",
				"jab",
				"straight",
				"leftKick",
				"rightKick",
				"guard",
				"dash",
				"grab",
				"next",
				"reset",
				"toggle",
			}
		do
			fired[name] = 0
			scripted[name] = {
				Fire = function(_: any, value: any)
					states[name] = value
					fired[name] += 1
				end,
			}
		end
		local gui = newGui(PHONE)
		local controls = TouchControls.new(gui, scripted)
		controls.setVisible(true)
		controls.setModeVisible(true)

		local function touch(x: number, y: number): any
			return { UserInputType = Enum.UserInputType.Touch, Position = Vector3.new(x, y, 0) }
		end
		local stickArea, guard, leave = find(gui, "Stick"), find(gui, "Guard"), find(gui, "Toggle")
		local function pushStick(): any
			local finger = touch(100, 200)
			stickArea.InputBegan:Fire(finger)
			finger.Position = Vector3.new(160, 200, 0)
			UserInputService.InputChanged:Fire(finger)
			return finger
		end

		local finger = touch(700, 300)
		guard.InputBegan:Fire(finger)
		check("a touch holds a button", states.guard == true)
		UserInputService.InputEnded:Fire(touch(10, 10))
		check("another finger's end does not let go of it", states.guard == true)
		UserInputService.InputEnded:Fire(finger)
		check("its own does", states.guard == false)

		-- The window loses focus with fingers down, and the ends of those touches never come.
		local lostGuard, lostStick, lostLeave = touch(700, 300), pushStick(), touch(20, 100)
		guard.InputBegan:Fire(lostGuard)
		leave.InputBegan:Fire(lostLeave)
		check("everything is held", states.guard == true and states.move.X == 1 and states.toggle == true)
		UserInputService.WindowFocusReleased:Fire()
		check("losing focus lets go of a button", states.guard == false)
		check("of the stick", states.move == Vector2.zero)
		check("and of LEAVE", states.toggle == false)
		local again = touch(700, 300)
		guard.InputBegan:Fire(again)
		check("the button takes the next touch", states.guard == true)
		UserInputService.InputEnded:Fire(lostGuard)
		check("which the late end of the lost one does not cut short", states.guard == true)
		UserInputService.InputEnded:Fire(again)
		pushStick()
		check("the stick takes the next touch", states.move.X == 1)
		UserInputService.InputEnded:Fire(lostStick)
		check("which the late end of the lost one does not stop", states.move.X == 1)

		leave.InputBegan:Fire(touch(20, 100))
		check("LEAVE takes the next touch", states.toggle == true)
		controls.setModeVisible(false)
		check("hiding LEAVE lets go of it", states.toggle == false)
		controls.setModeVisible(true)
		leave.InputBegan:Fire(touch(20, 100))
		check("and it works once it is back", states.toggle == true)
		controls.setVisible(false)
		check("hiding the controls lets go of LEAVE", states.toggle == false)
		check("and of the stick", states.move == Vector2.zero)

		-- The main loop hides LEAVE on every frame.
		local before = fired.toggle
		controls.setModeVisible(false)
		controls.setModeVisible(false)
		check("nothing is sent for a button nobody holds", fired.toggle == before)
	end

	-- Sounds ------------------------------------------------------------------------------------------------------------
	do
		local Sfx = stub.load("Sfx")
		local sfx = Sfx.new()
		local function playing(): any
			for _, sound in sfx.folder:GetChildren() do
				if sound.IsPlaying then
					return sound
				end
			end
			return nil
		end
		local function start(name: string): any
			Sfx.play(sfx, name)
			local sound = playing()
			check(`{name} plays`, sound ~= nil)
			return sound
		end

		-- Pitch varies by up to 6 percent, so the times below leave that much room.
		local heavy = start("heavy")
		stub.advance(0.3)
		stub.finishLoading(heavy, 2)
		stub.advance(1.5)
		check("a sound that loads late plays to its end", playing() == heavy)
		stub.advance(1.5)
		check("and is cleaned up after it", playing() == nil)

		local bell = start("bell")
		local volume = bell.Volume
		stub.advance(1.5)
		stub.finishLoading(bell, 6)
		stub.advance(1.5)
		check("a cut sound that loads late keeps its whole length", playing() == bell and bell.Volume == volume)
		stub.advance(1.3)
		check("and is cleaned up after it", playing() == nil)

		start("heavy")
		stub.advance(1)
		check("a hit that never loads is dropped", playing() == nil)
		start("bell")
		stub.advance(3)
		check("and so is a cut sound", playing() == nil)

		for _, list in sfx.templates do
			for _, template in list do
				stub.finishLoading(template, 2)
			end
		end
		start("heavy")
		stub.advance(1.5)
		check("a loaded sound plays to its end", playing() ~= nil)
		stub.advance(1.5)
		check("and is cleaned up", playing() == nil)
		start("clank")
		stub.advance(1)
		check("a loaded cut sound is cut", playing() == nil)
	end

	-- Reward screens ----------------------------------------------------------------------------------------------------
	do
		local RewardScreens = stub.load("RewardScreens")

		local function newScreens(gui: any): any
			local screens = RewardScreens.new({
				gui = gui,
				send = function() end,
				equip = function() end,
				play = function() end,
				owned = function()
					return {}
				end,
			})
			screens.setState({ ready = true, packs = false, today = 0, coins = 5000 })
			return screens
		end
		-- Whether all of an object is on the screen, and where it is if not.
		local function onScreen(gui: any, item: any): (boolean, string)
			local corner, size, room = item.AbsolutePosition, item.AbsoluteSize, gui.AbsoluteSize
			local right, bottom = corner.X + size.X, corner.Y + size.Y
			return corner.X >= 0 and corner.Y >= 0 and right <= room.X and bottom <= room.Y,
				string.format(
					"%.0f, %.0f to %.0f, %.0f of %.0f x %.0f",
					corner.X,
					corner.Y,
					right,
					bottom,
					room.X,
					room.Y
				)
		end
		local function fits(name: string, gui: any, item: any)
			local whole, where = onScreen(gui, item)
			check(name, whole, where)
		end
		local opened = {
			case = "case.foundry",
			item = "glow.pulse",
			rarity = 4,
			name = "PULSE",
			kind = "CORE GLOW",
			duplicate = false,
			refund = 0,
			pity = false,
		}
		-- How far the card the reel stopped on (the one that steps forward) is from the marker, in card widths.
		local function missedBy(gui: any): number
			local strip = find(gui, "Strip")
			for _, item in strip:GetDescendants() do
				if item.ClassName == "UIScale" then
					local card = item.Parent
					local middle = card.AbsolutePosition.X + card.AbsoluteSize.X / 2
					return math.abs(middle - strip.AbsolutePosition.X - strip.AbsoluteSize.X / 2) / card.AbsoluteSize.X
				end
			end
			return math.huge
		end

		local windows: { [string]: { number } } =
			{ phone = PHONE, ["small phone"] = SMALL_PHONE, tablet = TABLET, desktop = DESKTOP }
		for name, window in windows do
			local gui = newGui(window)
			local screens = newScreens(gui)
			screens.open("rewards")
			fits(`the rewards fit a {name}`, gui, find(gui, "Rewards"))
			screens.open("cases")
			fits(`the case fits a {name}`, gui, find(gui, "Cases"))
			screens.reveal(opened)
			stub.advance(6)
			check(`the result is up on a {name}`, find(gui, "Result").Visible)
			for _, button in { "Equip", "OpenAnother", "Done" } do
				fits(`{button} can be pressed on a {name}`, gui, find(gui, button))
			end
			check(`the reel stops on what was drawn on a {name}`, missedBy(gui) < 0.5, tostring(missedBy(gui)))
			find(gui, "Done").Activated:Fire()
			screens.close(false)
			check(`and the way back to the hall is open on a {name}`, not screens.isOpen())
		end

		local gui = newGui(DESKTOP)
		local screens = newScreens(gui)
		screens.open("cases")
		stub.resize(gui, PHONE[1], PHONE[2])
		fits("a case that is open fits a window made smaller", gui, find(gui, "Cases"))
		stub.resize(gui, DESKTOP[1], DESKTOP[2])
		check("and is full size again in a bigger one", find(gui, "Cases").AbsoluteSize.X == 820)
		screens.reveal(opened)
		stub.advance(2)
		stub.resize(gui, PHONE[1], PHONE[2])
		stub.advance(4)
		check("a reel resized while it runs stops on what was drawn", missedBy(gui) < 0.5, tostring(missedBy(gui)))
		fits("with its buttons in the window", gui, find(gui, "Done"))
	end

	return passed, failures
end
