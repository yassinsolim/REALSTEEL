--!strict

-- Checks of the server's rewards (src/server/Rewards.luau) on real wallets: matches count toward contracts whenever the
-- player's wallet arrives, and a daily reward pays once. Rewards makes its own remote and never stops, so this runs only
-- on the stand-in Roblox of scripts/run-specs.ps1, not in Studio.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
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
	local Contracts: any = load(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Contracts"))
	local Wallet: any = load(ServerScriptService:WaitForChild("Wallet"))
	local Rewards: any = load(ServerScriptService:WaitForChild("Rewards"))

	-- A store whose reads take two seconds.
	local store: any = { data = {} }
	function store:GetAsync(key: string): any
		task.wait(2)
		return store.data[key]
	end
	function store:UpdateAsync(key: string, transform: (old: any) -> any): any
		local result = transform(store.data[key])
		if result ~= nil then
			store.data[key] = result
		end
		return result
	end
	local wallet = Wallet.new(function() end, {
		store = store,
		remote = Instance.new("RemoteEvent"),
		background = false,
		session = "spec",
	})
	local rewards = Rewards.new(wallet)
	local remote = ReplicatedStorage:WaitForChild("Rewards") :: any

	local function join(userId: number): any
		local player = Instance.new("Player" :: any) :: any
		player.UserId = userId
		player.Parent = Players
		wallet.add(player)
		rewards.add(player)
		return player
	end

	local function progress(player: any): number
		local state = wallet.view(player).state.contracts
		local sum = 0
		for _, count in if state ~= nil then state.progress else {} do
			sum += count
		end
		return sum
	end

	-- What one HARD win brings a player whose wallet is there already.
	local ready = join(1)
	task.wait(3)
	rewards.matchEnded("bot", 3, { ready }, 1)
	local coins = wallet.coins(ready)
	local set = Contracts.picks(1, wallet.view(ready).state.contracts.day)
	check("a win counts toward the day's contracts", progress(ready) > 0 and #set == Contracts.PerDay)

	-- The same player, playing before their wallet was read.
	wallet.remove(ready)
	rewards.remove(ready)
	ready.Parent = nil
	store.data = {}
	local other = Wallet.new(function() end, {
		store = store,
		remote = Instance.new("RemoteEvent"),
		background = false,
		session = "other",
	})
	remote:Destroy()
	wallet = other
	rewards = Rewards.new(wallet)
	remote = ReplicatedStorage:WaitForChild("Rewards") :: any
	local early = join(1)
	rewards.matchEnded("bot", 3, { early }, 1)
	check("nothing counts before the wallet is read", progress(early) == 0)
	task.wait(3)
	check(
		"a match that ended before the wallet was read still counts",
		progress(early) > 0 and wallet.coins(early) == coins,
		`{progress(early)}, {wallet.coins(early)} of {coins} coins`
	)
	local counted = progress(early)
	wallet.apply(early, { coins = 1 })
	check("and only once", progress(early) == counted)

	-- The daily reward.
	remote.OnServerEvent:Fire(early, "daily")
	local claimed = wallet.coins(early)
	check("the daily reward is paid", claimed > coins + 1, claimed)
	task.wait(1)
	remote.OnServerEvent:Fire(early, "daily")
	check("once a day", wallet.coins(early) == claimed, wallet.coins(early))

	return passed, failures
end
