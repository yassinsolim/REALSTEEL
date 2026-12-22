--!strict

-- Checks of the server's wallets (src/server/Wallet.luau): coins paid for matches, items bought with coins, Robux
-- purchases granted once and only once, and saves that add up whatever else writes to the store. It runs against a
-- stand-in DataStore and stand-in players, so it needs no game: scripts/run-specs.ps1 runs it without Studio. From the
-- command bar in Edit mode:
--   require(game.ReplicatedStorage.Tests.WalletSpec:Clone())()
-- (clone it so an edit is not hidden by a cached result).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

-- A coin purchase is accepted at most this often per player (REQUEST_COOLDOWN in the module).
local COOLDOWN = 0.55

local function newPlayer(userId: number): any
	local attributes: { [string]: any } = {}
	local player: any = { UserId = userId, attributes = attributes }
	function player:SetAttribute(name: string, value: any)
		attributes[name] = value
	end
	function player:GetAttribute(name: string): any
		return attributes[name]
	end
	return player
end

local function copyOf(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, item in value do
		copy[key] = copyOf(item)
	end
	return copy
end

-- Anything with GetAsync and UpdateAsync, holding copies like a real store. `failReads` makes that many reads throw;
-- `failNext` makes that many writes throw before anything is written; `loseNextReply` lets the next write land and then
-- throws, like a reply that never arrived (`failAfter` more writes fail after it); `delay` makes a write slow.
local function newStore(): any
	local store: any = {
		data = {},
		reads = 0,
		writes = 0,
		failReads = 0,
		failNext = 0,
		loseNextReply = false,
		failAfter = 0,
		delay = 0,
	}
	function store:GetAsync(key: string): any
		store.reads += 1
		if store.failReads > 0 then
			store.failReads -= 1
			error("the store cannot be read")
		end
		return copyOf(store.data[key])
	end
	function store:UpdateAsync(key: string, transform: (old: any) -> any): any
		if store.delay > 0 then
			task.wait(store.delay)
		end
		if store.failNext > 0 then
			store.failNext -= 1
			error("the store is down")
		end
		local result = transform(copyOf(store.data[key]))
		if result ~= nil then
			store.writes += 1
			store.data[key] = copyOf(result)
		end
		if store.loseNextReply then
			store.loseNextReply = false
			store.failNext = store.failAfter
			error("the reply was lost")
		end
		return copyOf(if result ~= nil then result else store.data[key])
	end
	return store
end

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

	-- A fresh copy of the module and of what it needs, so nothing cached from an earlier run is used.
	local temp = Instance.new("Folder")
	temp.Name = "__WalletSpecTemp"
	ReplicatedStorage:WaitForChild("Shared"):Clone().Parent = temp
	local copy = ServerScriptService:WaitForChild("Wallet"):Clone() :: any
	copy.Source = string.gsub(copy.Source, "ReplicatedStorage%.Shared", "script.Parent.Shared")
	copy.Parent = temp
	temp.Parent = ServerStorage
	local wallets: { any } = {}
	local remotes: { RemoteEvent } = {}

	local load: (module: any) -> any = require :: any
	local Shop: any = load((temp :: any).Shared.Shop)
	local Wallet: any = load(copy)

	local monarch = Shop.item("body.monarch")
	local crown = Shop.item("crest.crown")
	-- MONARCH's product, for these checks.
	monarch.product = 4242

	local Granted = Enum.ProductPurchaseDecision.PurchaseGranted
	local NotYet = Enum.ProductPurchaseDecision.NotProcessedYet

	local function newWallet(store: any?, session: string?): (any, { any })
		local reported: { any } = {}
		local remote = Instance.new("RemoteEvent")
		table.insert(remotes, remote)
		local wallet = Wallet.new(function(player: any)
			table.insert(reported, player)
		end, {
			store = store,
			remote = remote,
			background = false,
			retryDelay = 0,
			reloadDelay = 0,
			session = session or "spec",
		})
		table.insert(wallets, wallet)
		return wallet, reported
	end

	local function receipt(userId: number, purchase: string, product: number?): { [string]: any }
		return { PlayerId = userId, PurchaseId = purchase, ProductId = product or monarch.product, CurrencySpent = 499 }
	end

	-- Whether the Owned attribute a player shows holds exactly these items (it is packed, see Shop.formatOwned).
	local function shows(player: any, ids: { string }): boolean
		local set: { [string]: boolean } = {}
		for _, id in ids do
			set[id] = true
		end
		return player:GetAttribute("Owned") == Shop.formatOwned(set)
	end

	local ok, err = pcall(function()
		-- Loading: what is stored is published, cleaned of what the shop does not sell.
		do
			local store = newStore()
			store.data.u1 = { v = 1, coins = 300, owned = { "crest.crown", "hat.party", 7 } :: { any } }
			local wallet, reported = newWallet(store)
			local player = newPlayer(1)
			wallet.add(player)
			task.wait(0.05)
			check(
				"a stored wallet is read and published (an item the game no longer has is not shown)",
				player:GetAttribute("Coins") == 300 and shows(player, { "crest.crown" }),
				`{player:GetAttribute("Coins")} {player:GetAttribute("Owned")}`
			)
			check(
				"an item the shop no longer sells is kept, and junk is dropped",
				wallet.owns(player, "hat.party") and not wallet.owns(player, "7")
			)
			check("and the read is reported, so the garage can follow", #reported == 1 and reported[1] == player)
			check(
				"what is owned is known",
				player:GetAttribute("WalletReady") == true
					and wallet.owns(player, "crest.crown")
					and not wallet.owns(player, "body.monarch")
			)

			local odd = newStore()
			odd.data.u2 = { coins = -50, owned = "crest.crown" }
			local other = newWallet(odd)
			local p2 = newPlayer(2)
			other.add(p2)
			task.wait(0.05)
			check(
				"a damaged wallet reads as an empty one",
				p2:GetAttribute("Coins") == 0 and p2:GetAttribute("Owned") == ""
			)
		end

		-- Matches pay coins, saved as additions.
		do
			local store = newStore()
			store.data.u5 = { v = 1, coins = 100, owned = {} }
			local wallet = newWallet(store)
			local winner, loser = newPlayer(5), newPlayer(6)
			wallet.add(winner)
			wallet.add(loser)
			task.wait(0.05)
			wallet.matchEnded("versus", 0, { winner, loser }, 1)
			check(
				"a 1v1 pays the winner more than the loser",
				wallet.coins(winner) == 100 + Shop.Rewards.versusWin and wallet.coins(loser) == Shop.Rewards.versusLoss
			)
			check("and the coins are published at once", winner:GetAttribute("Coins") == 100 + Shop.Rewards.versusWin)
			wallet.matchEnded("bot", 3, { winner }, 1)
			wallet.matchEnded("bot", 1, { nil, winner }, 1)
			check(
				"a bot match pays by level, and something for a loss",
				wallet.coins(winner) == 100 + Shop.Rewards.versusWin + Shop.Rewards.botWin[3] + Shop.Rewards.botLoss
			)
			local before = wallet.coins(winner)
			wallet.matchEnded("training", 1, { winner }, 1)
			check("practice pays nothing", wallet.coins(winner) == before)
			check("nothing is written for every match", store.writes == 0, store.writes)

			-- Another server writes to the same wallet meanwhile: both count.
			store.data.u5.coins += 1000
			wallet.saveAll()
			check(
				"a save adds to the stored coins rather than overwriting them",
				store.data.u5.coins == 1000 + before,
				store.data.u5.coins
			)
			check("and the wallet shows the stored total", wallet.coins(winner) == 1000 + before)
			local writes = store.writes
			wallet.saveAll()
			check("an unchanged wallet is not written again", store.writes == writes)

			-- A save whose reply was lost is tried again and not added twice.
			wallet.matchEnded("bot", 2, { winner }, 1)
			local expected = store.data.u5.coins + Shop.Rewards.botWin[2]
			store.loseNextReply = true
			wallet.saveAll()
			check(
				"a save that landed but whose reply was lost is not added twice",
				store.data.u5.coins == expected,
				`{store.data.u5.coins} vs {expected}`
			)
			check("and the wallet agrees", wallet.coins(winner) == expected)

			-- A store that is down keeps the coins for the next try.
			wallet.matchEnded("bot", 1, { winner }, 1)
			store.failNext = 1
			local landed = store.data.u5.coins
			wallet.saveAll()
			check(
				"a failed save loses nothing",
				store.data.u5.coins == landed + Shop.Rewards.botWin[1]
					and wallet.coins(winner) == landed + Shop.Rewards.botWin[1]
			)

			-- A player who leaves is paid for a match that ends just after, and saved.
			wallet.remove(loser)
			wallet.matchEnded("versus", 0, { winner, loser }, 2)
			wallet.saveAll()
			check(
				"a result just after leaving still pays and is saved",
				store.data.u6 ~= nil and store.data.u6.coins == Shop.Rewards.versusLoss + Shop.Rewards.versusWin,
				if store.data.u6 ~= nil then store.data.u6.coins else "nothing saved"
			)
		end

		-- Buying with coins.
		do
			local store = newStore()
			store.data.u8 = { v = 1, coins = 700, owned = {} }
			local wallet, reported = newWallet(store)
			local player = newPlayer(8)
			wallet.add(player)
			task.wait(0.05)
			local seen = #reported
			check("a Robux item cannot be bought with coins", not wallet.buy(player, "body.monarch"))
			check("nor something the shop does not sell", not wallet.buy(player, "hat.party"))
			check("a crest is bought with coins", wallet.buy(player, "crest.crown"))
			check(
				"its price is taken, it is owned, and that is published and reported",
				wallet.coins(player) == 700 - crown.coins
					and wallet.owns(player, "crest.crown")
					and shows(player, { "crest.crown" })
					and #reported == seen + 1
			)
			task.wait(0.05)
			check(
				"a purchase is written at once",
				store.data.u8.coins == 700 - crown.coins and table.find(store.data.u8.owned, "crest.crown") ~= nil
			)
			check("an owned item is not bought twice", not wallet.buy(player, "crest.crown"))
			check(
				"too few coins buy nothing",
				not wallet.buy(player, "crest.mohawk") and wallet.coins(player) == 700 - crown.coins
			)
			for _ = 1, 8 do
				wallet.matchEnded("bot", 3, { player }, 1)
			end
			check("with enough, it is bought", wallet.buy(player, "crest.mohawk"))
			check("coins never go below zero", wallet.coins(player) >= 0)

			-- The remote: only "buy", only strings, and one request in a while.
			local third = newPlayer(9)
			wallet.add(third)
			task.wait(0.05)
			for _ = 1, 30 do
				wallet.matchEnded("bot", 3, { third }, 1)
			end
			wallet.handle(third, "take", "crest.crown")
			wallet.handle(third, "buy", 5)
			check("other actions and items that are not names do nothing", not wallet.owns(third, "crest.crown"))
			wallet.handle(third, "buy", "crest.crown")
			wallet.handle(third, "buy", "crest.mohawk")
			check(
				"a second request straight after is ignored",
				wallet.owns(third, "crest.crown") and not wallet.owns(third, "crest.mohawk")
			)
			task.wait(COOLDOWN)
			wallet.handle(third, "buy", "crest.mohawk")
			check("a request after the wait is taken", wallet.owns(third, "crest.mohawk"))
			local stranger = newPlayer(77)
			wallet.handle(stranger, "buy", "crest.crown")
			check(
				"a player nobody added cannot buy",
				not wallet.owns(stranger, "crest.crown") and wallet.coins(stranger) == 0
			)
		end

		-- Robux purchases.
		do
			local store = newStore()
			local wallet, reported = newWallet(store)
			local player = newPlayer(11)
			wallet.add(player)
			task.wait(0.05)
			check(
				"a product the shop does not sell is left for later",
				wallet.processReceipt(receipt(11, "p1", 999)) == NotYet
			)
			local seen = #reported
			check("a purchase is granted", wallet.processReceipt(receipt(11, "p1")) == Granted)
			check(
				"it is saved with its purchase, owned, published and reported",
				store.data.u11 ~= nil
					and table.find(store.data.u11.owned, "body.monarch") ~= nil
					and table.find(store.data.u11.receipts, "p1") ~= nil
					and wallet.owns(player, "body.monarch")
					and shows(player, { "body.monarch" })
					and #reported == seen + 1
			)
			local writes = store.writes
			check("the same purchase again is granted", wallet.processReceipt(receipt(11, "p1")) == Granted)
			check(
				"without writing it twice",
				store.writes == writes and #store.data.u11.receipts == 1,
				`{store.writes - writes} {#store.data.u11.receipts}`
			)
			store.failNext = 1
			check("a purchase the store cannot take is tried later", wallet.processReceipt(receipt(11, "p2")) == NotYet)
			check("and only recorded once it lands", table.find(store.data.u11.receipts, "p2") == nil)
			store.loseNextReply = true
			check(
				"a purchase whose reply was lost is not granted yet",
				wallet.processReceipt(receipt(11, "p3")) == NotYet
			)
			check("but Roblox's retry is granted once", wallet.processReceipt(receipt(11, "p3")) == Granted)
			local count = 0
			for _, id in store.data.u11.receipts do
				if id == "p3" then
					count += 1
				end
			end
			check("and recorded once", count == 1, count)

			-- Coins saved after a purchase keep the purchase.
			wallet.matchEnded("versus", 0, { player }, 1)
			wallet.saveAll()
			check(
				"a later save of coins keeps the purchase and its receipts",
				table.find(store.data.u11.owned, "body.monarch") ~= nil
					and table.find(store.data.u11.receipts, "p1") ~= nil
					and store.data.u11.coins == Shop.Rewards.versusWin
			)

			-- A buyer who left before the receipt came in still gets it.
			check("a purchase for a player not here is granted", wallet.processReceipt(receipt(12, "q1")) == Granted)
			check(
				"and kept for them",
				store.data.u12 ~= nil and table.find(store.data.u12.owned, "body.monarch") ~= nil
			)
			local back = newPlayer(12)
			wallet.add(back)
			task.wait(0.05)
			check("they have it when they come back", wallet.owns(back, "body.monarch"))
		end

		-- A buyer whose receipt cannot be saved yet has the item for the session; Roblox's retry saves it, once.
		do
			local store = newStore()
			local wallet = newWallet(store)
			local buyer = newPlayer(13)
			wallet.add(buyer)
			task.wait(0.05)
			store.failNext = 1
			check("a receipt the store cannot take is tried later", wallet.processReceipt(receipt(13, "r1")) == NotYet)
			check(
				"but the buyer has the item for the session, so it is not offered again",
				wallet.owns(buyer, "body.monarch") and shows(buyer, { "body.monarch" })
			)
			check(
				"and Roblox's retry saves it",
				wallet.processReceipt(receipt(13, "r1")) == Granted
					and store.data.u13 ~= nil
					and table.find(store.data.u13.owned, "body.monarch") ~= nil
			)
		end

		-- Cases and the rewards' records: a change shows at once and is saved as an addition; a pack of cases bought with
		-- Robux is granted once, and counted once while this server's copy of the wallet catches up.
		do
			local Cases: any = load((temp :: any).Shared.Cases)
			local case = Cases.List[1]
			local single, five = case.packs[1], case.packs[2]
			local store = newStore()
			store.data.u14 = { v = 1, coins = 900, owned = {}, cases = { [case.id] = 2 } }
			local wallet, reported = newWallet(store)
			local player = newPlayer(14)
			local heard = 0
			wallet.watch(function(who: any)
				if who == player then
					heard += 1
				end
			end)
			wallet.add(player)
			task.wait(0.05)
			local view = wallet.view(player)
			check("stored cases are read", wallet.ready(player) and view ~= nil and view.cases[case.id] == 2)
			check("and whoever watches the wallet hears of it", heard > 0, heard)
			check("a player nobody added takes no change", not wallet.apply(newPlayer(98), { coins = 5 }))
			local seen = #reported
			check(
				"a change is applied at once",
				wallet.apply(player, {
					coins = -500,
					cases = { [case.id] = -1, ["case.nothing"] = 4 },
					owned = { "glow.toxic" },
					state = { pity = { [case.id] = 3 }, junk = 1 },
				})
			)
			view = wallet.view(player)
			check(
				"its coins, cases, item and record all show, and nothing unknown",
				view ~= nil
					and view.coins == 400
					and view.cases[case.id] == 1
					and view.cases["case.nothing"] == nil
					and view.owned["glow.toxic"] == true
					and view.state.pity ~= nil
					and view.state.pity[case.id] == 3
					and view.state.junk == nil
					and wallet.owns(player, "glow.toxic")
					and player:GetAttribute("Coins") == 400
					and Shop.parseOwned(player:GetAttribute("Owned"))["glow.toxic"] == true
			)
			check("an item a change grants is reported, so the garage dresses them again", #reported == seen + 1)
			local snapshot = wallet.view(player)
			if snapshot ~= nil then
				snapshot.state.pity[case.id] = 29
			end
			view = wallet.view(player)
			check("a view's records are copies", view ~= nil and view.state.pity[case.id] == 3)
			wallet.saveAll()
			local saved = store.data.u14
			check(
				"saving adds the change to what is stored",
				saved.coins == 400
					and saved.cases[case.id] == 1
					and table.find(saved.owned, "glow.toxic") ~= nil
					and saved.state.pity[case.id] == 3
			)

			local function packReceipt(userId: number, purchase: string, pack: any): { [string]: any }
				return { PlayerId = userId, PurchaseId = purchase, ProductId = pack.product, CurrencySpent = pack.robux }
			end
			check("a pack is granted", wallet.processReceipt(packReceipt(14, "c1", five)) == Granted)
			view = wallet.view(player)
			check(
				"its cases are stored with the purchase and counted once",
				view ~= nil
					and view.cases[case.id] == 6
					and store.data.u14.cases[case.id] == 6
					and table.find(store.data.u14.receipts, "c1") ~= nil,
				if view ~= nil then view.cases[case.id] else nil
			)
			check("the same receipt again is granted", wallet.processReceipt(packReceipt(14, "c1", five)) == Granted)
			view = wallet.view(player)
			check(
				"without adding its cases twice",
				view ~= nil and view.cases[case.id] == 6 and store.data.u14.cases[case.id] == 6,
				if view ~= nil then view.cases[case.id] else nil
			)
			wallet.apply(player, { cases = { [case.id] = -1 } })
			wallet.saveAll()
			view = wallet.view(player)
			check(
				"once a save brings back the stored wallet, the receipt's cases are not counted apart",
				view ~= nil and view.cases[case.id] == 5 and store.data.u14.cases[case.id] == 5,
				if view ~= nil then view.cases[case.id] else nil
			)
			store.failNext = 1
			check(
				"a pack the store cannot take is tried later",
				wallet.processReceipt(packReceipt(14, "c2", single)) == NotYet
			)
			view = wallet.view(player)
			check("and gives nothing until it lands", view ~= nil and view.cases[case.id] == 5)
			check("Roblox's retry grants it", wallet.processReceipt(packReceipt(14, "c2", single)) == Granted)
			view = wallet.view(player)
			check(
				"once",
				view ~= nil and view.cases[case.id] == 6 and store.data.u14.cases[case.id] == 6,
				if view ~= nil then view.cases[case.id] else nil
			)
			store.loseNextReply = true
			check(
				"a pack whose reply was lost is not granted yet",
				wallet.processReceipt(packReceipt(14, "c3", single)) == NotYet
			)
			check("but its retry is", wallet.processReceipt(packReceipt(14, "c3", single)) == Granted)
			view = wallet.view(player)
			check(
				"and its case counts once",
				view ~= nil and view.cases[case.id] == 7 and store.data.u14.cases[case.id] == 7,
				if view ~= nil then view.cases[case.id] else nil
			)
			check(
				"a pack for a player who is not here is granted",
				wallet.processReceipt(packReceipt(15, "d1", single)) == Granted
			)
			check("and kept for them", store.data.u15 ~= nil and store.data.u15.cases[case.id] == 1)

			-- A case from a pack is spent by opening it even before the wallet has caught up with the pack: its cases come
			-- before any change made since, so the open takes one off them instead of off a count that has none.
			local opener = newPlayer(18)
			wallet.add(opener)
			task.wait(0.05)
			check(
				"a pack for a player with no cases is granted",
				wallet.processReceipt(packReceipt(18, "e1", single)) == Granted
			)
			wallet.apply(opener, { cases = { [case.id] = -1 }, owned = { "title.brawler" } })
			view = wallet.view(opener)
			check(
				"opening its case spends it at once, before any save",
				view ~= nil and (view.cases[case.id] or 0) == 0,
				if view ~= nil then view.cases[case.id] else nil
			)
			wallet.saveAll()
			view = wallet.view(opener)
			check(
				"and the save agrees",
				view ~= nil
					and (view.cases[case.id] or 0) == 0
					and (store.data.u18.cases[case.id] or 0) == 0
					and table.find(store.data.u18.owned, "title.brawler") ~= nil
			)
			local session = newWallet(nil)
			local guest = newPlayer(19)
			session.add(guest)
			task.wait(0.05)
			session.processReceipt(packReceipt(19, "g1", single))
			session.apply(guest, { cases = { [case.id] = -1 } })
			local guestView = session.view(guest)
			check(
				"and so does a wallet that lasts for the session",
				guestView ~= nil and (guestView.cases[case.id] or 0) == 0,
				if guestView ~= nil then guestView.cases[case.id] else nil
			)

			-- However much a player owns, the Owned attribute fits what a place with server authority replicates.
			local Looks: any = load((temp :: any).Shared.Looks)
			local everything = Looks.items()
			wallet.apply(player, { owned = everything })
			local text = player:GetAttribute("Owned")
			local back = Shop.parseOwned(text)
			local all = true
			for _, item in everything do
				all = all and back[item] == true
			end
			check(
				"owning everything still fits one attribute, and reads back",
				type(text) == "string" and #text <= Shop.AttributeLimit and all,
				if type(text) == "string" then #text else nil
			)
		end

		-- Cases and records a newer version wrote are kept, so a server still running this one never writes them away.
		do
			local store = newStore()
			store.data.u17 = {
				v = 1,
				coins = 10,
				owned = {},
				cases = { ["case.foundry"] = 1, ["case.newer"] = 3 },
				state = { pity = { ["case.foundry"] = 2, ["case.newer"] = 7 }, season = { tier = 4 } },
			}
			local wallet = newWallet(store)
			local player = newPlayer(17)
			wallet.add(player)
			task.wait(0.05)
			-- As opening a case does: the pity record as it stands, with this case's counter changed.
			local current = wallet.view(player)
			local pity = table.clone(if current ~= nil and current.state.pity ~= nil then current.state.pity else {})
			pity["case.foundry"] = 3
			wallet.apply(player, { cases = { ["case.newer"] = 5 }, state = { pity = pity } })
			wallet.matchEnded("versus", 0, { player }, 1)
			wallet.saveAll()
			local saved = store.data.u17
			check(
				"a case this version does not know keeps its count, and cannot be added to",
				saved.coins == 10 + Shop.Rewards.versusWin
					and saved.cases["case.foundry"] == 1
					and saved.cases["case.newer"] == 3,
				`{saved.cases["case.foundry"]} {saved.cases["case.newer"]}`
			)
			check(
				"its pity counter and a record this version does not know are kept",
				saved.state.pity ~= nil
					and saved.state.pity["case.foundry"] == 3
					and saved.state.pity["case.newer"] == 7
					and saved.state.season ~= nil
					and saved.state.season.tier == 4
			)
		end

		-- A wallet that cannot be read is not ready, sells nothing, and is read again later.
		do
			local store = newStore()
			store.data.u40 = { v = 1, coins = 500, owned = { "body.monarch" } }
			store.failReads = 3
			local wallet, reported = newWallet(store)
			local player = newPlayer(40)
			wallet.add(player)
			task.wait(0.3)
			check(
				"an unread wallet is not ready, and owns nothing yet",
				player:GetAttribute("WalletReady") == false and not wallet.owns(player, "body.monarch")
			)
			for _ = 1, 12 do
				wallet.matchEnded("bot", 3, { player }, 1)
			end
			check("nothing is sold while it is unread", not wallet.buy(player, "crest.mohawk"))
			check("and nothing is reported yet", #reported == 0, #reported)
			wallet.tick()
			task.wait(0.05)
			check(
				"it is read again, then ready with what is stored and what was earned meanwhile",
				player:GetAttribute("WalletReady") == true
					and wallet.owns(player, "body.monarch")
					and wallet.coins(player) == 500 + 12 * Shop.Rewards.botWin[3],
				wallet.coins(player)
			)
			check("and the garage hears of it", #reported == 1, #reported)
		end

		-- In Studio a store that cannot be read is given up: the wallet lasts for the session, so the shop can be tried.
		do
			local store = newStore()
			store.failReads = 3
			local remote = Instance.new("RemoteEvent")
			table.insert(remotes, remote)
			local reported: { any } = {}
			local wallet = Wallet.new(function(player: any)
				table.insert(reported, player)
			end, {
				store = store,
				remote = remote,
				background = false,
				retryDelay = 0,
				reloadDelay = 0,
				giveUpUnread = true,
				session = "spec",
			})
			table.insert(wallets, wallet)
			local player = newPlayer(60)
			wallet.add(player)
			task.wait(0.3)
			check(
				"a store Studio cannot read is given up for the session",
				player:GetAttribute("WalletReady") == true and #reported == 1,
				#reported
			)
			for _ = 1, 20 do
				wallet.matchEnded("bot", 3, { player }, 1)
			end
			check(
				"and the shop works for the session",
				wallet.buy(player, "crest.crown") and wallet.owns(player, "crest.crown")
			)
			task.wait(0.05)
			check("without writing to the store", store.writes == 0, store.writes)
		end

		-- A match that ends while a coin purchase waits to be written does not cancel its price.
		do
			local store = newStore()
			store.data.u50 = { v = 1, coins = 1000, owned = {} }
			local wallet = newWallet(store)
			local player = newPlayer(50)
			wallet.add(player)
			task.wait(0.05)
			wallet.matchEnded("bot", 3, { player }, 1)
			store.failNext = 1
			check("a crest is bought while the store is down", wallet.buy(player, "crest.mohawk"))
			store.failNext = 1
			check("and another while the first is still unsaved", wallet.buy(player, "crest.crown"))
			wallet.matchEnded("bot", 1, { player }, 2)
			local expected = 1000 + Shop.Rewards.botWin[3] - 350 - 600 + Shop.Rewards.botLoss
			check("both prices are taken, and the payout added", wallet.coins(player) == expected, wallet.coins(player))
			wallet.saveAll()
			check(
				"and so they are saved",
				store.data.u50.coins == expected
					and table.find(store.data.u50.owned, "crest.crown") ~= nil
					and table.find(store.data.u50.owned, "crest.mohawk") ~= nil,
				store.data.u50.coins
			)
		end

		-- Back before their last save went through, after playing elsewhere: the stored wallet is read again, and what this
		-- server had not saved is added to it.
		do
			local store = newStore()
			store.data.u60 = { v = 1, coins = 100, owned = {} }
			local wallet = newWallet(store)
			local first = newPlayer(60)
			wallet.add(first)
			task.wait(0.05)
			wallet.matchEnded("bot", 3, { first }, 1)
			store.failNext = 1000
			wallet.remove(first)
			task.wait(0.05)
			store.data.u60 = { v = 1, coins = 700, owned = { "crest.crown" } }
			local back = newPlayer(60)
			wallet.add(back)
			task.wait(0.05)
			check(
				"a player who comes back sees what they did on another server",
				wallet.owns(back, "crest.crown") and wallet.coins(back) == 700 + Shop.Rewards.botWin[3],
				wallet.coins(back)
			)
			store.failNext = 0
			wallet.saveAll()
			check(
				"and nothing they earned here is lost",
				store.data.u60.coins == 700 + Shop.Rewards.botWin[3],
				store.data.u60.coins
			)
		end

		-- The same, when the save had landed and only its reply was lost: it is not counted twice.
		do
			local store = newStore()
			local wallet = newWallet(store)
			local first = newPlayer(61)
			wallet.add(first)
			task.wait(0.05)
			wallet.matchEnded("bot", 3, { first }, 1)
			store.loseNextReply = true
			store.failAfter = 1000
			wallet.remove(first)
			task.wait(0.05)
			local back = newPlayer(61)
			wallet.add(back)
			task.wait(0.05)
			check(
				"a save that landed unheard is not shown twice",
				wallet.coins(back) == Shop.Rewards.botWin[3],
				wallet.coins(back)
			)
		end

		-- Two servers with the same player: the one whose save comes in late does not take the rewards' records back.
		do
			local store = newStore()
			local late, now = newWallet(store, "late"), newWallet(store, "now")
			local before, after = newPlayer(62), newPlayer(62)
			late.add(before)
			task.wait(0.05)
			local ids = { "play3", "botwin1", "win1" }
			late.apply(before, {
				coins = 5,
				state = {
					daily = { day = 100, streak = 4 },
					contracts = { day = 100, ids = ids, progress = { 1, 1, 0 }, bonus = false },
				},
			})
			now.add(after)
			task.wait(0.05)
			now.apply(after, {
				coins = 7,
				state = {
					daily = { day = 101, streak = 1 },
					contracts = { day = 100, ids = ids, progress = { 3, 0, 1 }, bonus = true },
				},
			}, true)
			task.wait(0.05)
			late.remove(before)
			task.wait(0.05)
			local state = store.data.u62.state
			check("both servers' coins are saved", store.data.u62.coins == 12, store.data.u62.coins)
			check("a late save does not make the daily reward ready again", state.daily.day == 101, state.daily.day)
			check(
				"nor take back a contract's progress or its bonus",
				state.contracts.progress[1] == 3
					and state.contracts.progress[2] == 1
					and state.contracts.progress[3] == 1
					and state.contracts.bonus,
				table.concat(state.contracts.progress, ",")
			)
		end

		-- An urgent change made while a save is on its way goes straight after it.
		do
			local store = newStore()
			local wallet = newWallet(store)
			local player = newPlayer(63)
			wallet.add(player)
			task.wait(0.05)
			store.delay = 0.3
			wallet.apply(player, { coins = 10 }, true)
			task.wait(0.1)
			wallet.apply(player, { coins = 20 }, true)
			task.wait(0.7)
			check(
				"an urgent change does not wait for the next batch",
				store.data.u63 ~= nil and store.data.u63.coins == 30,
				if store.data.u63 ~= nil then store.data.u63.coins else "nothing saved"
			)
		end

		-- Without a store (Studio before the place is published) everything lasts for the session.
		do
			local wallet = newWallet(nil)
			local player = newPlayer(20)
			wallet.add(player)
			task.wait(0.05)
			check(
				"a session wallet starts empty, and ready",
				wallet.coins(player) == 0
					and player:GetAttribute("Owned") == ""
					and player:GetAttribute("WalletReady") == true
			)
			wallet.matchEnded("bot", 3, { player }, 1)
			check("it is paid", wallet.coins(player) == Shop.Rewards.botWin[3])
			check("a purchase is granted for the session", wallet.processReceipt(receipt(20, "s1")) == Granted)
			check("and owned", wallet.owns(player, "body.monarch"))
			check("but not for a player who is not here to have it", wallet.processReceipt(receipt(21, "s2")) == NotYet)
			wallet.saveAll()
			check("saving does nothing and nothing throws", wallet.owns(player, "body.monarch"))
		end
	end)
	if not ok then
		table.insert(failures, "the spec itself failed: " .. tostring(err))
	end

	for _, wallet in wallets do
		wallet.destroy()
	end
	for _, remote in remotes do
		remote:Destroy()
	end
	temp:Destroy()
	return passed, failures
end
