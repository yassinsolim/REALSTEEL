--!strict

-- Checks for the line for the rings (src/server/Rings.luau) as the players meet it: what walking out of a 1v1 costs, who
-- a rematch needs, the LEAVE THE LINE button, and which ring a newcomer gets. The simulation is played by hand, through
-- the attributes it writes on each ring's match, so this runs only on the stand-in Roblox of scripts/run-specs.ps1, not in
-- Studio.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

return function(): (number, { string })
	local passed = 0
	local failures: { string } = {}

	local function check(name: string, condition: boolean, detail: any?)
		if condition then
			passed += 1
		else
			table.insert(failures, if detail ~= nil then `{name} ({detail})` else name)
		end
	end

	local load: (module: any) -> any = require :: any
	local shared = ReplicatedStorage:WaitForChild("Shared")
	local FoundryLayout: any = load(shared:WaitForChild("FoundryLayout"))
	local MatchFlow: any = load(shared:WaitForChild("MatchFlow"))
	local Rings: any = load(ServerScriptService:WaitForChild("Rings"))
	local Phase = MatchFlow.Phase
	local heartbeat = RunService.Heartbeat :: any

	-- Clear of the players the specs before this one left in the game.
	local lastId = 100
	local function newPlayer(): any
		lastId += 1
		local player = Instance.new("Player" :: any) :: any
		player.UserId = lastId
		player.DisplayName = `Player{lastId}`
		player.Parent = Players
		return player
	end

	-- The hall's rings with nobody in them, and what they report.
	local function newHall(): any
		local hall: any = { matches = {}, reports = {}, boards = Instance.new("Folder") }
		local worlds = {}
		for index, spec in FoundryLayout.Rings do
			local match = Instance.new("Part")
			hall.matches[index] = match
			worlds[index] = {
				index = index,
				spec = spec,
				match = match,
				cores = { Instance.new("Part"), Instance.new("Part") },
				models = { Instance.new("Model"), Instance.new("Model") },
			}
		end
		local garage = {
			codes = function(): (number, number)
				return 0, 0
			end,
		}
		hall.rings = Rings.new({ rings = worlds }, garage, hall.boards, function(mode, _, owners, winner)
			table.insert(hall.reports, { mode = mode, owners = owners, winner = winner })
		end)

		-- What the simulation does on its next step: every match asked to reset starts over.
		function hall.simulate()
			for _, match in hall.matches do
				local token = match:GetAttribute("ResetToken")
				if match:GetAttribute("AppliedReset") ~= token then
					match:SetAttribute("AppliedReset", token)
					hall.play(match, Phase.Intro, 0, MatchFlow.Result.None, 0, 0)
				end
			end
		end
		function hall.play(match: any, phase: number, phaseFrame: number, result: number, winsA: number, winsB: number)
			match:SetAttribute("Phase", phase)
			match:SetAttribute("PhaseFrame", phaseFrame)
			match:SetAttribute("Result", result)
			match:SetAttribute("WinsA", winsA)
			match:SetAttribute("WinsB", winsB)
		end
		function hall.pass(seconds: number)
			for _ = 1, math.ceil(seconds / 0.25) do
				task.wait(0.25)
				hall.simulate()
				heartbeat:Fire(0.25)
			end
		end
		function hall.board(index: number, name: string): any
			return hall.boards:FindFirstChild(FoundryLayout.Rings[index].name):GetAttribute(name)
		end
		hall.pass(0.25)
		return hall
	end

	-- Two players in the main ring, their 1v1 just begun.
	local function newVersus(): (any, any, any, any)
		local hall = newHall()
		local first, second = newPlayer(), newPlayer()
		hall.rings.pair(first, second)
		hall.pass(0.25)
		return hall, hall.matches[1], first, second
	end

	do
		local hall, match, first, second = newVersus()
		check("a pair is seated", hall.rings.seated(first) and hall.board(1, "Session") == "versus")
		hall.play(match, Phase.Fight, 599, MatchFlow.Result.None, 0, 0)
		hall.rings.request(first, "leave")
		check("walking out of a 1v1 at its start counts for nobody", #hall.reports == 0, #hall.reports)
		check("and ends it", not hall.rings.seated(second))

		hall.rings.pair(first, second)
		hall.pass(0.25)
		hall.play(match, Phase.Fight, 600, MatchFlow.Result.None, 0, 0)
		hall.rings.request(first, "leave")
		local report = hall.reports[1]
		check("ten seconds in, it loses it", #hall.reports == 1 and report.winner == 2 and report.owners[2] == second)

		hall.rings.pair(first, second)
		hall.pass(0.25)
		hall.play(match, Phase.Intro, 5, MatchFlow.Result.A, 1, 0)
		hall.rings.request(second, "leave")
		check("and so does walking out before the second round", #hall.reports == 2 and hall.reports[2].winner == 1)

		hall.rings.pair(first, second)
		hall.pass(0.25)
		hall.play(match, Phase.Fight, 30, MatchFlow.Result.None, 0, 0)
		first.Parent = nil
		hall.rings.remove(first)
		hall.pass(6)
		check("dropping out at the start counts for nobody", #hall.reports == 2, #hall.reports)
	end

	do
		local hall, match, first, second = newVersus()
		hall.play(match, Phase.MatchEnd, 0, MatchFlow.Result.A, 2, 0)
		hall.pass(0.25)
		check("a finished 1v1 is reported and offers a rematch", #hall.reports == 1 and hall.board(1, "RematchOpen"))
		local token = match:GetAttribute("ResetToken")
		hall.rings.request(second, "rematch")
		hall.rings.request(second, "rematch")
		check("one player can't restart a 1v1", match:GetAttribute("ResetToken") == token)
		check("the other is told who asks", hall.board(1, "RematchBy") == second.UserId, hall.board(1, "RematchBy"))
		hall.rings.request(first, "rematch")
		check("both can", match:GetAttribute("ResetToken") == token + 1)
		hall.pass(0.5)
		check("and the question is settled", hall.board(1, "RematchBy") == 0 and not hall.board(1, "RematchOpen"))

		hall.play(match, Phase.MatchEnd, 0, MatchFlow.Result.B, 0, 2)
		hall.pass(0.25)
		hall.rings.request(first, "rematch")
		check("the next rematch needs both again", match:GetAttribute("ResetToken") == token + 1)
		check("each match counts once", #hall.reports == 2, #hall.reports)
	end

	do
		local hall = newHall()
		local player = newPlayer()
		hall.rings.request(player, "bot", 2)
		hall.pass(0.25)
		local match = hall.matches[2]
		hall.play(match, Phase.MatchEnd, 0, MatchFlow.Result.A, 2, 0)
		hall.pass(0.25)
		local token = match:GetAttribute("ResetToken")
		hall.rings.request(player, "rematch")
		check("a rematch against a bot needs only its player", match:GetAttribute("ResetToken") == token + 1)
	end

	do
		local hall = newHall()
		local player = newPlayer()
		hall.rings.request(player, "versus")
		hall.rings.request(player, "unqueue")
		local rival = newPlayer()
		hall.rings.request(rival, "versus")
		check("LEAVE THE LINE leaves it", not hall.rings.seated(rival))
		hall.rings.request(player, "versus")
		check("and the line can be joined again", hall.rings.seated(player) and hall.rings.seated(rival))
		hall.rings.request(player, "unqueue")
		check("pressed as the ring comes free, it does not leave the ring", hall.rings.seated(player))
	end

	do
		-- Three bot matches, all over for longer than a ring is kept while someone waits.
		local hall = newHall()
		local seated = { newPlayer(), newPlayer(), newPlayer() }
		for _, player in seated do
			hall.rings.request(player, "bot", 1)
		end
		hall.pass(0.25)
		for _, match in hall.matches do
			hall.play(match, Phase.MatchEnd, 0, MatchFlow.Result.A, 2, 0)
		end
		hall.pass(10)
		local function count(): number
			local still = 0
			for _, player in seated do
				still += if hall.rings.seated(player) then 1 else 0
			end
			return still
		end
		check("with nobody waiting they all keep their rings", count() == 3, count())
		local newcomer = newPlayer()
		hall.rings.request(newcomer, "bot", 1)
		check("one newcomer ends one of them", hall.rings.seated(newcomer) and count() == 2, count())
	end

	do
		-- A pit whose match is over, and the other pit free.
		local hall = newHall()
		local player = newPlayer()
		hall.rings.request(player, "bot", 1)
		hall.pass(0.25)
		hall.play(hall.matches[2], Phase.MatchEnd, 0, MatchFlow.Result.A, 2, 0)
		hall.pass(10)
		local newcomer = newPlayer()
		hall.rings.request(newcomer, "bot", 1)
		check("a newcomer takes a free ring", hall.rings.seated(newcomer) and hall.rings.seated(player))
	end

	return passed, failures
end
