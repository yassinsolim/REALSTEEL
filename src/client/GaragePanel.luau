--!strict

-- The garage screen. A panel beside the robot (along the bottom of a tall, narrow view) with four pages: BUILD (a chassis
-- and a module each for arms, core and legs, every part saying what it gives and what it costs, over bars that rate the
-- whole build), PRESETS (ready-made builds, one tap each), PAINT (armor, accent, finish and crest, then the case items:
-- core glow, strike trail, impact effect and title) and SHOP (premium bodies for Robux and crests for coins: tap a card to
-- try it on, then buy or equip it). A case item the player does not own yet carries a dot in its rarity's color; tapping
-- it tries it on.
--
-- The robot in the arena wears every change at once (see `preview`); the choices go to the server (Garage on the server),
-- which checks them and keeps them. The panel keeps asking until the server's own copy, which it publishes on the player
-- as GarageLoadout and GarageLook, matches what the screen shows. What the player owns and their coins come from the
-- server too (the attributes Owned and Coins, see Wallet), and the server only lets them wear what they own.
--
-- The panel never looks at the game: whoever builds it hands it a place to draw, the player to read the server's codes from,
-- a way to send, a way to buy, and a way to play a sound. Call `step` every frame.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Cases = require(Shared:WaitForChild("Cases"))
local Loadout = require(Shared:WaitForChild("Loadout"))
local Looks = require(Shared:WaitForChild("Looks"))
local Shop = require(Shared:WaitForChild("Shop"))
local Widgets = require(script.Parent:WaitForChild("GarageWidgets"))

export type Options = {
	-- Where the panel goes: the HUD's ScreenGui.
	gui: GuiBase2d,
	-- Carries the codes the server confirmed, as the attributes GarageLoadout and GarageLook, and what the player owns and
	-- has, as Owned and Coins: the local Player.
	owner: Instance,
	-- Sends the player's choices (the keys of a garage profile) to the server.
	send: (choices: { [string]: number }) -> (),
	play: (name: string, gain: number?, pitch: number?) -> (),
	-- Buys a shop item: prompts the Robux purchase, or asks the server to spend coins. Without it nothing can be bought.
	buy: ((item: Shop.Item) -> ())?,
	-- Opens the cases (where case items come from). Without it the PAINT page has no button for them.
	openCases: (() -> ())?,
}

export type Panel = {
	open: () -> (),
	close: () -> (),
	isOpen: () -> boolean,
	-- What every button does, so a check can press them without a mouse.
	actions: Actions,
	-- Call every frame with the time: it sends what changed and follows what the server says.
	step: (now: number) -> (),
	-- A Robux purchase prompt for a shop item closed: bought, or not. A bought item shows as on its way until the server
	-- grants it, and is not offered again meanwhile.
	purchaseFinished: (item: string, purchased: boolean) -> (),
	-- The loadout and look codes the player has picked that the server has not confirmed yet, so the robot can wear them at
	-- once; nil when nothing is waiting.
	preview: () -> (number?, number?),
	-- The loadout and look codes the player has chosen, confirmed or not.
	current: () -> (number, number),
	-- How much of a view of this size the panel covers, for the camera: a fraction of half the view's width (a panel at the
	-- side) and of half its height (a panel at the bottom).
	room: (viewport: Vector2) -> (number, number),
	setCompact: (compact: boolean) -> (),
	destroy: () -> (),
}

type SlotUi = {
	head: TextLabel,
	chips: { Widgets.Option },
	detail: Widgets.Detail,
}

type PresetUi = {
	option: Widgets.Option,
	tag: TextLabel,
}

type TabUi = {
	button: TextButton,
	line: Frame,
}

-- A shop item's card: tap it to try the item on; its button buys or equips it.
type ShopCard = {
	item: Shop.Item,
	option: Widgets.Option,
	action: TextButton,
}

-- A choice that has case items among its options: the heading, the chips (or swatches), and the dot on each case item's
-- chip, shown while the player does not own it.
type CaseSection = {
	head: TextLabel,
	chips: { Widgets.Option },
	locks: { [number]: Frame },
}

type Ui = {
	mode: string,
	metrics: Widgets.Metrics,
	panel: Frame,
	-- Where the panel rests, and where it waits off screen.
	rest: UDim2,
	hidden: UDim2,
	name: TextLabel,
	tabs: { TabUi },
	pages: { ScrollingFrame },
	stats: { Widgets.StatCard },
	chassis: SlotUi,
	modules: { [string]: SlotUi },
	presets: { PresetUi },
	armorHead: TextLabel,
	armor: { Widgets.Option },
	armorLocks: { [number]: Frame },
	accentHead: TextLabel,
	accent: { Widgets.Option },
	accentLocks: { [number]: Frame },
	finishHead: TextLabel,
	finish: { Widgets.Option },
	crestHead: TextLabel,
	crest: { Widgets.Option },
	-- A mark on each crest chip that is a shop item, shown while the player does not own it.
	crestLocks: { [number]: Frame },
	-- The case items' choices, by the look's field: glow, trail, impact and title.
	caseSections: { [string]: CaseSection },
	coins: TextLabel,
	cards: { ShopCard },
}

export type Actions = {
	chassis: (index: number) -> (),
	module: (slot: string, index: number) -> (),
	preset: (index: number) -> (),
	armor: (index: number) -> (),
	accent: (index: number) -> (),
	finish: (index: number) -> (),
	crest: (index: number) -> (),
	-- A case item's choice, by the look's field ("glow", "trail", "impact" or "title"); one the player does not own is
	-- tried on.
	look: (key: string, index: number) -> (),
	-- Opens the cases.
	cases: () -> (),
	-- A shop card, by its place in Shop.Items: tapping it tries the item on; its button buys or equips it.
	item: (index: number) -> (),
	itemAction: (index: number) -> (),
	tab: (index: number) -> (),
	done: () -> (),
}

local GaragePanel = {}

local Color = Widgets.Color
local TAB_NAMES = { "BUILD", "PRESETS", "PAINT", "SHOP" }
local PAINT_TAB = 3
local SHOP_TAB = 4
-- A view narrower than this (width over height) puts the panel along the bottom instead of the side.
local SHEET_ASPECT = 1.2
local SHEET_HEIGHT = 0.56
-- The panel sends at most this often, keeps asking until the server agrees, and gives up after a while.
local SEND_INTERVAL = 0.2
local GIVE_UP_SECONDS = 4
-- The robot keeps the panel's choices a moment after the server agrees, until the fighter's own copy has arrived.
local HOLD_SECONDS = 0.5
-- The panel ignores its own closing keys for this long after it opens, so the key that opened it does not close it.
local KEY_GUARD = 0.25
-- A Robux item's button does not prompt again for this long.
local PROMPT_GUARD = 2
local CHASSIS_COLORS = {
	Color3.fromRGB(118, 150, 214),
	Color3.fromRGB(96, 204, 142),
	Color3.fromRGB(255, 196, 84),
	Color3.fromRGB(255, 108, 132),
	Color3.fromRGB(255, 142, 66),
}

local function toColor(rgb: Looks.Rgb): Color3
	return Color3.fromRGB(math.floor(rgb[1] + 0.5), math.floor(rgb[2] + 0.5), math.floor(rgb[3] + 0.5))
end

local function richName(heading: string, value: string): string
	return `{heading}  <font color="rgb(64,214,232)">{value}</font>`
end

-- A row of buttons that split the width evenly, with a name on each and an optional color bar under it.
local function chipRow(
	parent: Instance,
	order: number,
	metrics: Widgets.Metrics,
	names: { string },
	colors: { Color3 }?,
	columns: number,
	onPick: (index: number) -> ()
): { Widgets.Option }
	local box = Widgets.grid(parent, order, Vector2.new(0, metrics.chip), metrics.cellGap, columns)
	local chips: { Widgets.Option } = {}
	for index, name in names do
		local option = Widgets.option(box, false, function()
			onPick(index)
		end)
		option.button.LayoutOrder = index
		local label = Widgets.text(option.button, name, Enum.Font.GothamBold, metrics.chipText, Color.Text)
		label.Position = UDim2.fromOffset(4, 0)
		label.Size = UDim2.new(1, -8, 1, if colors ~= nil then -5 else 0)
		label.TextXAlignment = Enum.TextXAlignment.Center
		label.TextWrapped = true
		if colors ~= nil then
			local bar = Instance.new("Frame")
			bar.AnchorPoint = Vector2.new(0.5, 1)
			bar.BackgroundColor3 = colors[index]
			bar.BorderSizePixel = 0
			bar.Position = UDim2.new(0.5, 0, 1, -5)
			bar.Size = UDim2.new(1, -18, 0, 3)
			bar.Parent = option.button
			Widgets.round(bar, 2)
		end
		chips[index] = option
	end
	return chips
end

-- A part's section: its heading, the choices, and the box that says what the chosen one gives and costs.
local function newSlot(
	parent: Instance,
	order: number,
	metrics: Widgets.Metrics,
	names: { string },
	colors: { Color3 }?,
	onPick: (index: number) -> ()
): SlotUi
	local frame, head = Widgets.section(parent, order, metrics)
	local chips = chipRow(frame, 2, metrics, names, colors, #names, onPick)
	local detail = Widgets.detail(frame, 3, metrics)
	return { head = head, chips = chips, detail = detail }
end

local function newPreset(
	parent: Instance,
	order: number,
	metrics: Widgets.Metrics,
	preset: Loadout.Preset,
	onPick: () -> ()
): PresetUi
	local option = Widgets.option(parent, false, onPick)
	local button = option.button
	button.LayoutOrder = order
	button.Size = UDim2.new(1, 0, 0, metrics.card)
	local color = CHASSIS_COLORS[preset.chassis]

	local bar = Instance.new("Frame")
	bar.BackgroundColor3 = color
	bar.BorderSizePixel = 0
	bar.Position = UDim2.fromOffset(10, 10)
	bar.Size = UDim2.new(0, 4, 1, -20)
	bar.Parent = button
	Widgets.round(bar, 2)

	local nameHeight = metrics.body + 6
	local blurbHeight = metrics.small + 5
	local partsHeight = if metrics.cardParts then metrics.small + 3 else 0
	local top = math.floor((metrics.card - (nameHeight + blurbHeight + partsHeight)) / 2)
	local name = Widgets.text(button, preset.name, Enum.Font.GothamBold, metrics.body + 3, Color.Text)
	name.Position = UDim2.fromOffset(24, top)
	name.Size = UDim2.new(1, -(24 + 90), 0, nameHeight)
	local tag = Widgets.text(button, "EQUIPPED", Enum.Font.GothamBold, metrics.small - 1, Color.Amber)
	tag.AnchorPoint = Vector2.new(1, 0)
	tag.Position = UDim2.new(1, -12, 0, top + 2)
	tag.Size = UDim2.fromOffset(78, nameHeight - 2)
	tag.TextXAlignment = Enum.TextXAlignment.Right
	tag.Visible = false
	local blurb = Widgets.text(button, preset.blurb, Enum.Font.GothamMedium, metrics.small + 1, Color.Muted)
	blurb.Position = UDim2.fromOffset(24, top + nameHeight)
	blurb.Size = UDim2.new(1, -36, 0, blurbHeight)
	blurb.TextTruncate = Enum.TextTruncate.AtEnd
	if metrics.cardParts then
		local parts = Widgets.text(button, Loadout.summary(preset), Enum.Font.GothamMedium, metrics.small - 1, color)
		parts.Position = UDim2.fromOffset(24, top + nameHeight + blurbHeight)
		parts.Size = UDim2.new(1, -36, 0, partsHeight)
		parts.TextTruncate = Enum.TextTruncate.AtEnd
	end
	return { option = option, tag = tag }
end

-- A shop item's card: a bar (amber for a body, teal for a crest), the name and what it is, the blurb, and a button on the
-- right that buys or equips it.
local function newShopCard(
	parent: Instance,
	order: number,
	metrics: Widgets.Metrics,
	item: Shop.Item,
	kind: string,
	onPick: () -> (),
	onAction: () -> ()
): ShopCard
	local option = Widgets.option(parent, false, onPick)
	local button = option.button
	button.LayoutOrder = order

	local actionWidth = if metrics.cardParts then 104 else 84
	local nameHeight = metrics.body + 6
	-- The blurb wraps onto two lines, so a card is as tall as a preset's or as two lines need, whichever is more.
	local blurbHeight = 2 * math.ceil((metrics.small + 1) * 1.3) + 2
	local height = math.max(metrics.card, nameHeight + blurbHeight + 12)
	button.Size = UDim2.new(1, 0, 0, height)

	local bar = Instance.new("Frame")
	bar.BackgroundColor3 = if item.kind == "body" then Color.Amber else Color.Teal
	bar.BorderSizePixel = 0
	bar.Position = UDim2.fromOffset(10, 10)
	bar.Size = UDim2.new(0, 4, 1, -20)
	bar.Parent = button
	Widgets.round(bar, 2)

	local top = math.floor((height - (nameHeight + blurbHeight)) / 2)
	local textWidth = UDim2.new(1, -(24 + actionWidth + 18), 0, 0)
	local name = Widgets.text(button, "", Enum.Font.GothamBold, metrics.body + 3, Color.Text)
	name.RichText = true
	name.Text = `{item.name}  <font size="{metrics.small}" color="rgb(140,154,184)">{kind}</font>`
	name.Position = UDim2.fromOffset(24, top)
	name.Size = textWidth + UDim2.fromOffset(0, nameHeight)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local blurb = Widgets.text(button, item.blurb, Enum.Font.GothamMedium, metrics.small + 1, Color.Muted)
	blurb.Position = UDim2.fromOffset(24, top + nameHeight)
	blurb.Size = textWidth + UDim2.fromOffset(0, blurbHeight)
	blurb.TextWrapped = true
	blurb.TextYAlignment = Enum.TextYAlignment.Top

	local action = Instance.new("TextButton")
	action.Name = "Action"
	action.AnchorPoint = Vector2.new(1, 0.5)
	action.Position = UDim2.new(1, -10, 0.5, 0)
	action.Size = UDim2.fromOffset(actionWidth, math.min(height - 24, 40))
	action.AutoButtonColor = true
	action.BackgroundColor3 = Color.Row
	action.BorderSizePixel = 0
	action.Font = Enum.Font.GothamBlack
	action.TextSize = metrics.tabText
	action.TextColor3 = Color.Text
	action.Text = ""
	action.Parent = button
	Widgets.round(action, 8)
	action.Activated:Connect(onAction)
	return { item = item, option = option, action = action }
end

-- A grid of paint swatches. The first swatch of every list means the side's team color.
local function newSwatches(
	parent: Instance,
	order: number,
	metrics: Widgets.Metrics,
	swatches: { Looks.Swatch },
	teamColor: Looks.Rgb,
	onPick: (index: number) -> ()
): { Widgets.Option }
	local box = Widgets.grid(parent, order, Vector2.new(metrics.cell, metrics.cell), metrics.cellGap, nil)
	local options: { Widgets.Option } = {}
	for index, swatch in swatches do
		local color = toColor(swatch.color or teamColor)
		local option = Widgets.option(box, true, function()
			onPick(index)
		end)
		option.button.LayoutOrder = index
		option.button.BackgroundColor3 = color
		if swatch.color == nil then
			local luma = 0.299 * color.R + 0.587 * color.G + 0.114 * color.B
			option.button.Text = "TEAM"
			option.button.Font = Enum.Font.GothamBold
			option.button.TextSize = metrics.small - 2
			option.button.TextColor3 = if luma > 0.55 then Color.Dark else Color3.new(1, 1, 1)
		end
		options[index] = option
	end
	return options
end

local function nameOf(item: { name: string }): string
	return item.name
end

local function namesOf<T>(list: { T }, read: (item: T) -> string): { string }
	local names: { string } = {}
	for _, entry in list do
		table.insert(names, read(entry))
	end
	return names
end

-- Every hue, for a spectrum glow or trail.
local SPECTRUM = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 72, 72)),
	ColorSequenceKeypoint.new(0.2, Color3.fromRGB(255, 200, 60)),
	ColorSequenceKeypoint.new(0.4, Color3.fromRGB(96, 255, 120)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(64, 200, 255)),
	ColorSequenceKeypoint.new(0.8, Color3.fromRGB(150, 100, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 80, 200)),
})

-- The small dot in a chip's corner that says the player does not own it yet: amber for a shop item, the rarity's color for
-- a case item.
local function lockMark(button: GuiObject, color: Color3): Frame
	local mark = Instance.new("Frame")
	mark.Name = "Locked"
	mark.AnchorPoint = Vector2.new(1, 0)
	mark.BackgroundColor3 = color
	mark.BorderSizePixel = 0
	mark.Position = UDim2.new(1, -5, 0, 5)
	mark.Size = UDim2.fromOffset(7, 7)
	mark.Parent = button
	Widgets.round(mark, 4)
	return mark
end

-- The dots for the case items in a list of choices, by their place in it.
local function caseLocks(chips: { Widgets.Option }, entries: { { name: string, item: string? } }): { [number]: Frame }
	local locks: { [number]: Frame } = {}
	for index, chip in chips do
		local item = entries[index].item
		local rarity = if item ~= nil then Cases.rarityOf(item) else nil
		if rarity ~= nil then
			locks[index] = lockMark(chip.button, toColor(Cases.Rarities[rarity].color))
		end
	end
	return locks
end

-- A choice with case items among its options, as a section of chips. `bars` colors the bar under each chip (a sweep of
-- colors, so a trail can show where it starts and ends); without it the chips have none.
local function newCaseSection(
	parent: Instance,
	order: number,
	metrics: Widgets.Metrics,
	entries: { { name: string, item: string? } },
	bars: { ColorSequence }?,
	onPick: (index: number) -> ()
): CaseSection
	local frame, head = Widgets.section(parent, order, metrics)
	local white: { Color3 }? = nil
	if bars ~= nil then
		white = table.create(#entries, Color3.new(1, 1, 1))
	end
	local chips = chipRow(frame, 2, metrics, namesOf(entries, nameOf), white, 3, onPick)
	if bars ~= nil then
		for index, chip in chips do
			-- The bar is the chip's only Frame until the lock dots go on.
			local bar = chip.button:FindFirstChildOfClass("Frame")
			if bar ~= nil then
				local gradient = Instance.new("UIGradient")
				gradient.Color = bars[index]
				gradient.Parent = bar
			end
		end
	end
	return { head = head, chips = chips, locks = caseLocks(chips, entries) }
end

-- The bars for the case items' choices: a glow's or an impact's color, a trail's sweep, and every hue for a spectrum. The
-- first glow and trail follow the accent, so their bars are the team's; the standard impact bursts amber (see Effects).
local function solid(color: Color3): ColorSequence
	return ColorSequence.new(color)
end

local function glowBars(): { ColorSequence }
	local bars: { ColorSequence } = {}
	for index, glow in Looks.Glows do
		bars[index] = if glow.animation == "spectrum"
			then SPECTRUM
			else solid(toColor(glow.color or Looks.Team.me.accent))
	end
	return bars
end

local function trailBars(): { ColorSequence }
	local bars: { ColorSequence } = {}
	for index, trail in Looks.Trails do
		if trail.animation == "spectrum" then
			bars[index] = SPECTRUM
		else
			local to = toColor(trail.to or Looks.Team.me.accent)
			bars[index] = ColorSequence.new(if trail.from ~= nil then toColor(trail.from) else Color3.new(1, 1, 1), to)
		end
	end
	return bars
end

local function impactBars(): { ColorSequence }
	local bars: { ColorSequence } = {}
	for index, impact in Looks.Impacts do
		bars[index] = solid(if impact.color ~= nil then toColor(impact.color) else Color3.fromRGB(255, 190, 80))
	end
	return bars
end

type Entries = { { name: string, item: string? } }

-- The choices on the PAINT page that come from cases besides paint: the look's field, the heading, the list, and the bars
-- under its chips.
local CASE_CHOICES: { { key: string, heading: string, entries: Entries, bars: { ColorSequence }? } } = {
	{ key = "glow", heading = "CORE GLOW", entries = Looks.Glows :: any, bars = glowBars() },
	{ key = "trail", heading = "STRIKE TRAIL", entries = Looks.Trails :: any, bars = trailBars() },
	{ key = "impact", heading = "IMPACT FX", entries = Looks.Impacts :: any, bars = impactBars() },
	{ key = "title", heading = "TITLE", entries = Looks.Titles :: any },
}

local function buildUi(gui: GuiBase2d, mode: string, actions: Actions, canOpenCases: boolean): Ui
	local metrics = if mode == "side" then Widgets.Regular else Widgets.Compact
	local pad = metrics.pad

	local panel = Instance.new("Frame")
	panel.Name = "Garage"
	panel.BackgroundColor3 = Color.Panel
	panel.BackgroundTransparency = 0.06
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.Visible = false
	panel.ZIndex = 30
	panel.Parent = gui
	Widgets.round(panel, 12)
	Widgets.stroke(panel, Color.Teal, 1.5, 0.45)

	local rest: UDim2
	local hidden: UDim2
	if mode == "sheet" then
		panel.AnchorPoint = Vector2.new(0.5, 1)
		panel.Size = UDim2.new(1, -2 * metrics.margin, SHEET_HEIGHT, 0)
		rest = UDim2.new(0.5, 0, 1, -metrics.margin)
		hidden = UDim2.fromScale(0.5, 1.7)
	else
		panel.AnchorPoint = Vector2.new(0, 0.5)
		panel.Size = UDim2.new(0, metrics.width, 1, -2 * metrics.margin)
		rest = UDim2.new(0, metrics.margin, 0.5, 0)
		hidden = UDim2.new(0, -(metrics.width + 40), 0.5, 0)
	end
	panel.Position = rest

	-- The header: the title and the name of the build, with DONE at the right.
	local headerWidth = UDim2.new(1, -(pad * 2 + metrics.done.X + 8), 0, 0)
	local title = Widgets.text(panel, "GARAGE", Enum.Font.Michroma, metrics.title, Color3.new(1, 1, 1))
	title.Position = UDim2.fromOffset(pad, pad)
	title.Size = headerWidth + UDim2.fromOffset(0, metrics.title + 4)
	local name = Widgets.text(panel, "", Enum.Font.GothamBold, metrics.name, Color.Teal)
	name.Position = UDim2.fromOffset(pad, pad + metrics.title + 6)
	name.Size = headerWidth + UDim2.fromOffset(0, metrics.name + 4)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local done = Instance.new("TextButton")
	done.Name = "Done"
	done.AnchorPoint = Vector2.new(1, 0)
	done.Position = UDim2.new(1, -pad, 0, pad)
	done.Size = UDim2.fromOffset(metrics.done.X, metrics.done.Y)
	done.BackgroundColor3 = Color.Amber
	done.BorderSizePixel = 0
	done.Text = "DONE"
	done.Font = Enum.Font.GothamBlack
	done.TextSize = metrics.tabText + 1
	done.TextColor3 = Color.Dark
	done.Parent = panel
	Widgets.round(done, 8)
	done.Activated:Connect(actions.done)

	-- The tabs.
	local tabsTop = pad + metrics.title + metrics.name + metrics.gap + 8
	local tabBar = Widgets.grid(panel, 0, Vector2.new(0, metrics.tab), 4, #TAB_NAMES)
	tabBar.Name = "Tabs"
	tabBar.Position = UDim2.fromOffset(pad, tabsTop)
	tabBar.Size = UDim2.new(1, -2 * pad, 0, metrics.tab)
	local tabs: { TabUi } = {}
	for index, tabName in TAB_NAMES do
		local button = Instance.new("TextButton")
		button.Name = tabName
		button.LayoutOrder = index
		button.AutoButtonColor = false
		button.BackgroundColor3 = Color.Row
		button.BorderSizePixel = 0
		button.Text = tabName
		button.Font = Enum.Font.GothamBold
		button.TextSize = metrics.tabText
		button.TextColor3 = Color.Muted
		button.Parent = tabBar
		Widgets.round(button, 8)
		local line = Instance.new("Frame")
		line.AnchorPoint = Vector2.new(0.5, 1)
		line.BackgroundColor3 = Color.Teal
		line.BorderSizePixel = 0
		line.Position = UDim2.new(0.5, 0, 1, -3)
		line.Size = UDim2.new(1, -24, 0, 2)
		line.Visible = false
		line.Parent = button
		Widgets.round(line, 1)
		button.Activated:Connect(function()
			actions.tab(index)
		end)
		tabs[index] = { button = button, line = line }
	end

	-- One scrolling page for each tab.
	local bodyTop = tabsTop + metrics.tab + metrics.gap
	local pages: { ScrollingFrame } = {}
	for index = 1, #TAB_NAMES do
		local page = Instance.new("ScrollingFrame")
		page.Name = TAB_NAMES[index]
		page.BackgroundTransparency = 1
		page.BorderSizePixel = 0
		page.Position = UDim2.fromOffset(pad, bodyTop)
		page.Size = UDim2.new(1, -2 * pad, 1, -(bodyTop + pad))
		page.CanvasSize = UDim2.new()
		page.AutomaticCanvasSize = Enum.AutomaticSize.Y
		page.ScrollingDirection = Enum.ScrollingDirection.Y
		page.ScrollBarThickness = 4
		page.ScrollBarImageColor3 = Color.Teal
		page.ScrollBarImageTransparency = 0.5
		page.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
		page.Visible = index == 1
		page.Parent = panel
		Widgets.list(page, metrics.gap)
		Widgets.padding(page, 0, 10, 8, 0)
		pages[index] = page
	end

	-- BUILD.
	local stats = { Widgets.stats(pages[1], 1, metrics), Widgets.stats(pages[2], 1, metrics) }
	local chassisNames = namesOf(Loadout.Chassis, nameOf)
	local chassis = newSlot(pages[1], 2, metrics, chassisNames, CHASSIS_COLORS, actions.chassis)
	local modules: { [string]: SlotUi } = {}
	for order, slot in Loadout.Slots do
		modules[slot] = newSlot(
			pages[1],
			2 + order,
			metrics,
			namesOf(Loadout.Modules[slot], nameOf),
			nil,
			function(index: number)
				actions.module(slot, index)
			end
		)
	end

	-- PRESETS.
	local presets: { PresetUi } = {}
	for index, preset in Loadout.Presets do
		presets[index] = newPreset(pages[2], 1 + index, metrics, preset, function()
			actions.preset(index)
		end)
	end

	-- PAINT.
	local armorBox, armorHead = Widgets.section(pages[3], 1, metrics)
	local armor = newSwatches(armorBox, 2, metrics, Looks.Armor, Looks.Team.me.armor, actions.armor)
	local armorLocks = caseLocks(armor, Looks.Armor :: any)
	local accentBox, accentHead = Widgets.section(pages[3], 2, metrics)
	local accent = newSwatches(accentBox, 2, metrics, Looks.Accents, Looks.Team.me.accent, actions.accent)
	local accentLocks = caseLocks(accent, Looks.Accents :: any)
	local finishBox, finishHead = Widgets.section(pages[3], 3, metrics)
	local finish = chipRow(finishBox, 2, metrics, namesOf(Looks.Finishes, nameOf), nil, 4, actions.finish)
	local crestBox, crestHead = Widgets.section(pages[3], 4, metrics)
	local crest = chipRow(crestBox, 2, metrics, Looks.Crests, nil, 4, actions.crest)
	local crestLocks: { [number]: Frame } = {}
	for index, chip in crest do
		if Looks.crestItem(index) ~= nil then
			-- A shop crest the player does not own: a small amber mark, and picking it opens the shop.
			crestLocks[index] = lockMark(chip.button, Color.Amber)
		end
	end

	-- The case items: what they are, a way to the cases, then one section for each kind.
	local caseBox, caseHead = Widgets.section(pages[3], 5, metrics)
	caseHead.Text = "FROM CASES"
	local caseHint = Widgets.text(
		caseBox,
		"Core glows, strike trails, impact effects, titles and a few paints come from cases. A dot in a rarity's color marks one you don't own yet: tap it to try it on.",
		Enum.Font.GothamMedium,
		metrics.small,
		Color.Muted
	)
	caseHint.LayoutOrder = 2
	caseHint.TextWrapped = true
	caseHint.AutomaticSize = Enum.AutomaticSize.Y
	caseHint.Size = UDim2.fromScale(1, 0)
	local openCases = Instance.new("TextButton")
	openCases.Name = "OpenCases"
	openCases.LayoutOrder = 3
	openCases.Size = UDim2.new(1, 0, 0, metrics.chip)
	openCases.BackgroundColor3 = Color.Hot
	openCases.BorderSizePixel = 0
	openCases.AutoButtonColor = true
	openCases.Text = "OPEN CASES"
	openCases.Font = Enum.Font.GothamBlack
	openCases.TextSize = metrics.tabText
	openCases.TextColor3 = Color.Amber
	openCases.Parent = caseBox
	openCases.Visible = canOpenCases
	Widgets.round(openCases, 8)
	Widgets.stroke(openCases, Color.Amber, 1.5, 0.4)
	openCases.Activated:Connect(actions.cases)
	local caseSections: { [string]: CaseSection } = {}
	for order, entry in CASE_CHOICES do
		local key = entry.key
		caseSections[key] = newCaseSection(
			pages[3],
			5 + order,
			metrics,
			entry.entries,
			entry.bars,
			function(index: number)
				actions.look(key, index)
			end
		)
	end

	-- SHOP: the coins, then the bodies and the crests for sale.
	local walletBox, coins = Widgets.section(pages[SHOP_TAB], 1, metrics)
	local hint = Widgets.text(
		walletBox,
		"Every match pays coins: more for a win and for a harder bot. Bodies change the look only, never the stats.",
		Enum.Font.GothamMedium,
		metrics.small,
		Color.Muted
	)
	hint.LayoutOrder = 2
	hint.TextWrapped = true
	hint.AutomaticSize = Enum.AutomaticSize.Y
	hint.Size = UDim2.fromScale(1, 0)
	local cards: { ShopCard } = {}
	for order, kind in { "body", "crest" } do
		local box, head = Widgets.section(pages[SHOP_TAB], 1 + order, metrics)
		head.Text = if kind == "body" then "PREMIUM BODIES" else "CRESTS"
		for index, item in Shop.Items do
			if item.kind == kind then
				local tag = "CREST"
				local body = Looks.bodyFor(item.id)
				local forChassis = if body ~= nil then Looks.Bodies[body].chassis else nil
				if forChassis ~= nil then
					tag = `BODY FOR {Loadout.Chassis[forChassis].name}`
				end
				cards[index] = newShopCard(box, 1 + index, metrics, item, tag, function()
					actions.item(index)
				end, function()
					actions.itemAction(index)
				end)
			end
		end
	end

	return {
		mode = mode,
		metrics = metrics,
		panel = panel,
		rest = rest,
		hidden = hidden,
		name = name,
		tabs = tabs,
		pages = pages,
		stats = stats,
		chassis = chassis,
		modules = modules,
		presets = presets,
		armorHead = armorHead,
		armor = armor,
		armorLocks = armorLocks,
		accentHead = accentHead,
		accent = accent,
		accentLocks = accentLocks,
		finishHead = finishHead,
		finish = finish,
		crestHead = crestHead,
		crest = crest,
		crestLocks = crestLocks,
		caseSections = caseSections,
		coins = coins,
		cards = cards,
	}
end

local function sameChoice(a: Loadout.Choice, b: Loadout.Choice): boolean
	return a.chassis == b.chassis and a.arms == b.arms and a.core == b.core and a.legs == b.legs
end

function GaragePanel.new(options: Options): Panel
	local gui = options.gui
	local owner = options.owner

	local choice: Loadout.Choice = Loadout.decode(owner:GetAttribute("GarageLoadout"))
	local look: Looks.Look = Looks.decode(owner:GetAttribute("GarageLook"))
	local ui: Ui? = nil
	local opened = false
	local tab = 1
	local compact = false
	-- Picks the server has not confirmed yet (field by field), since when, and until when the robot keeps wearing them after
	-- it has.
	local dirty = false
	local changed: { [string]: number } = {}
	local dirtySince = 0
	local holdUntil = 0
	local lastSend = -math.huge
	local lastNow = os.clock()
	local openedAt = -math.huge
	local lastSize = Vector2.zero
	-- What the player owns and their coins, as the server last published them, and whether it has read their wallet yet
	-- (until then nothing is sold, since they might own it already); the shop item being tried on (its place in
	-- Shop.Items); an item just bought, put on as soon as the server says it is owned; Robux items paid for whose grant has
	-- not arrived yet; and when each Robux item was last prompted.
	local ownedText: unknown = nil
	local owned: { [string]: boolean } = {}
	local coins = 0
	local walletReady = false
	local trying: number? = nil
	local equipWhenOwned: string? = nil
	local awaiting: { [string]: boolean } = {}
	local promptedAt: { [string]: number } = {}
	-- A case item the player does not own, being tried on: the look's field and the place in its list.
	local tryingCase: { key: string, index: number }? = nil

	local function moduleIndex(slot: string): number
		return if slot == "ARMS" then choice.arms elseif slot == "CORE" then choice.core else choice.legs
	end

	local function readWallet(): boolean
		local text = owner:GetAttribute("Owned")
		local count = owner:GetAttribute("Coins")
		local nextCoins = if type(count) == "number" then count else 0
		local ready = owner:GetAttribute("WalletReady") == true
		if text == ownedText and nextCoins == coins and ready == walletReady then
			return false
		end
		ownedText = text
		owned = Shop.parseOwned(text)
		coins = nextCoins
		walletReady = ready
		for id in awaiting do
			if owned[id] then
				awaiting[id] = nil
			end
		end
		return true
	end
	readWallet()

	-- Whether the loadout and look wear a shop item: the body on its own chassis, or the crest.
	local function wearing(item: Shop.Item, onChoice: Loadout.Choice, onLook: Looks.Look): boolean
		local body = Looks.bodyFor(item.id)
		if body ~= nil then
			return onLook.body == body and Looks.Bodies[body].chassis == onChoice.chassis
		end
		return Looks.crestFor(item.id) == onLook.crest
	end

	-- The loadout and look with a shop item put on (a body also picks its chassis), or taken off when `off`.
	local function wearingItem(item: Shop.Item, off: boolean): (Loadout.Choice, Looks.Look)
		local nextChoice = table.clone(choice)
		local nextLook = table.clone(look)
		local body = Looks.bodyFor(item.id)
		local crest = Looks.crestFor(item.id)
		if body ~= nil then
			nextLook.body = if off then 1 else body
			local chassis = Looks.Bodies[body].chassis
			if not off and chassis ~= nil then
				nextChoice.chassis = chassis
			end
		elseif crest ~= nil then
			nextLook.crest = if off then 1 else crest
		end
		return nextChoice, nextLook
	end

	-- Draws the picks: bars, names, which chips are chosen and what they say.
	local function refresh()
		local current = ui
		if current == nil then
			return
		end
		local ratings = Loadout.ratings(Loadout.stats(Loadout.encode(choice)))
		local values = { ratings.health, ratings.mobility, ratings.damage, ratings.speed, ratings.reach }
		for _, card in current.stats do
			card.set(values)
		end
		current.name.Text = Loadout.buildName(choice)

		local chassis = Loadout.Chassis[choice.chassis]
		current.chassis.head.Text = richName("CHASSIS", chassis.name)
		for index, chip in current.chassis.chips do
			Widgets.setSelected(chip, index == choice.chassis)
		end
		current.chassis.detail.set(chassis.role, chassis.blurb, Loadout.describe(chassis.mods))
		for _, slot in Loadout.Slots do
			local slotUi = current.modules[slot]
			local picked = moduleIndex(slot)
			local module = Loadout.Modules[slot][picked]
			slotUi.head.Text = richName(slot, module.name)
			for index, chip in slotUi.chips do
				Widgets.setSelected(chip, index == picked)
			end
			slotUi.detail.set(nil, module.blurb, Loadout.describe(module.mods))
		end

		local equipped = Loadout.presetIndex(choice)
		for index, entry in current.presets do
			Widgets.setSelected(entry.option, index == equipped)
			entry.tag.Visible = index == equipped
		end

		-- PAINT: each choice's heading and lit chip follow the look, or the case item being tried on in that choice; a case
		-- item the player does not own says its rarity.
		local function shownIndex(key: string): number
			local case = tryingCase
			if case ~= nil and case.key == key then
				return case.index
			end
			return (look :: any)[key]
		end
		local function heading(title: string, key: string, entries: Entries): string
			local entry = entries[shownIndex(key)]
			local item = entry.item
			local rarity = if item ~= nil and not owned[item] then Cases.rarityOf(item) else nil
			if rarity ~= nil then
				local info = Cases.Rarities[rarity]
				local color = info.color
				return `{title}  <font color="rgb({color[1]},{color[2]},{color[3]})">{entry.name}  ·  {info.name}, FROM CASES</font>`
			end
			return richName(title, entry.name)
		end
		local function light(chips: { Widgets.Option }, locks: { [number]: Frame }, key: string, entries: Entries)
			local shown = shownIndex(key)
			for index, option in chips do
				Widgets.setSelected(option, index == shown)
			end
			for index, mark in locks do
				local item = entries[index].item
				mark.Visible = item ~= nil and not owned[item]
			end
		end
		current.armorHead.Text = heading("ARMOR", "armor", Looks.Armor :: any)
		current.accentHead.Text = heading("ACCENT", "accent", Looks.Accents :: any)
		current.finishHead.Text = richName("FINISH", Looks.Finishes[look.finish].name)
		current.crestHead.Text = richName("CREST", Looks.Crests[look.crest])
		light(current.armor, current.armorLocks, "armor", Looks.Armor :: any)
		light(current.accent, current.accentLocks, "accent", Looks.Accents :: any)
		for index, option in current.finish do
			Widgets.setSelected(option, index == look.finish)
		end
		for index, option in current.crest do
			Widgets.setSelected(option, index == look.crest)
		end
		for index, mark in current.crestLocks do
			local item = Looks.crestItem(index)
			mark.Visible = item ~= nil and not owned[item]
		end
		for _, entry in CASE_CHOICES do
			local section = current.caseSections[entry.key]
			section.head.Text = heading(entry.heading, entry.key, entry.entries)
			light(section.chips, section.locks, entry.key, entry.entries)
		end

		-- SHOP: the coins, and on each card what its button does.
		current.coins.Text = richName("COINS", Shop.formatCoins(coins))
		for index, card in current.cards do
			local item = card.item
			Widgets.setSelected(card.option, trying == index)
			local action = card.action
			if owned[item.id] then
				local on = wearing(item, choice, look)
				action.Text = if on then "EQUIPPED" else "EQUIP"
				action.BackgroundColor3 = if on then Color.Amber else Color.Teal
				action.TextColor3 = Color.Dark
			elseif not walletReady or awaiting[item.id] then
				action.Text = if walletReady then "PENDING" else "LOADING"
				action.BackgroundColor3 = Color.Row
				action.TextColor3 = Color.Muted
			elseif item.coins ~= nil then
				local affordable = coins >= item.coins
				action.Text = `{Shop.formatCoins(item.coins)} COINS`
				action.BackgroundColor3 = if affordable then Color.Hot else Color.Row
				action.TextColor3 = if affordable then Color.Amber else Color.Muted
			elseif Shop.forRobux(item) and options.buy ~= nil then
				action.Text = `R$ {item.robux}`
				action.BackgroundColor3 = Color.Good
				action.TextColor3 = Color.Dark
			else
				action.Text = "SOON"
				action.BackgroundColor3 = Color.Row
				action.TextColor3 = Color.Muted
			end
		end
	end

	local function applyTab()
		local current = ui
		if current == nil then
			return
		end
		for index, page in current.pages do
			page.Visible = index == tab
		end
		for index, entry in current.tabs do
			local active = index == tab
			entry.button.BackgroundColor3 = if active then Color.Hot else Color.Row
			entry.button.TextColor3 = if active then Color.Text else Color.Muted
			entry.line.Visible = active
		end
	end

	-- Notes a pick: only the fields it changed are sent, so a pick made before the saved garage arrived does not write the
	-- stock one over the rest of it.
	local function commit(nextChoice: Loadout.Choice?, nextLook: Looks.Look?)
		if nextChoice ~= nil then
			for key, value in nextChoice :: any do
				if value ~= (choice :: any)[key] then
					changed[key] = value
				end
			end
			choice = nextChoice
		end
		if nextLook ~= nil then
			for key, value in nextLook :: any do
				if value ~= (look :: any)[key] then
					changed[key] = value
				end
			end
			look = nextLook
		end
		tryingCase = nil
		dirty = true
		dirtySince = lastNow
		holdUntil = 0
		options.play("clank", 0.16, 1.9)
		refresh()
	end

	-- Whether what the server shows has every pick still on its way.
	local function hasTaken(loadoutCode: number, lookCode: number): boolean
		local serverChoice, serverLook = Loadout.decode(loadoutCode) :: any, Looks.decode(lookCode) :: any
		for key, value in changed do
			if (serverChoice[key] or serverLook[key]) ~= value then
				return false
			end
		end
		return true
	end

	-- Puts a choice on the look (`key` is its field). A case item the player does not own is only tried on: the robot here
	-- wears it until the next pick, and a second tap takes it off again.
	local function pickLook(key: string, index: number)
		local item = Looks.itemAt(key, index)
		if item ~= nil and not owned[item] and Cases.rarityOf(item) ~= nil then
			local case = tryingCase
			tryingCase = if case ~= nil
					and case.key == key
					and case.index == index
				then nil
				else { key = key, index = index }
			options.play("clank", 0.12, 2.6)
			refresh()
			return
		end
		if index ~= (look :: any)[key] then
			local nextLook: any = table.clone(look)
			nextLook[key] = index
			commit(nil, nextLook)
		elseif tryingCase ~= nil then
			tryingCase = nil
			refresh()
		end
	end

	local function setTab(index: number)
		local wrapped = ((index - 1) % #TAB_NAMES) + 1
		local current = ui
		if wrapped ~= tab and current ~= nil then
			tab = wrapped
			if tab ~= SHOP_TAB then
				-- Trying things on is for the shop, and for case items on the PAINT page.
				trying = nil
			end
			if tab ~= PAINT_TAB then
				tryingCase = nil
			end
			current.pages[tab].CanvasPosition = Vector2.zero
			options.play("clank", 0.1, 2.3)
			applyTab()
			refresh()
		end
	end

	-- Tries a shop item on (the robot wears it until the panel leaves the shop), or stops trying it.
	local function tryOn(index: number)
		local item = Shop.Items[index]
		if item == nil then
			return
		end
		trying = if trying == index or owned[item.id] then nil else index
		options.play("clank", 0.12, 2.6)
		refresh()
	end

	local close: () -> ()
	local actions: Actions = {
		chassis = function(index: number)
			if index ~= choice.chassis then
				commit({ chassis = index, arms = choice.arms, core = choice.core, legs = choice.legs }, nil)
			end
		end,
		module = function(slot: string, index: number)
			if index ~= moduleIndex(slot) then
				commit({
					chassis = choice.chassis,
					arms = if slot == "ARMS" then index else choice.arms,
					core = if slot == "CORE" then index else choice.core,
					legs = if slot == "LEGS" then index else choice.legs,
				}, nil)
			end
		end,
		preset = function(index: number)
			local preset = Loadout.Presets[index]
			local next: Loadout.Choice = {
				chassis = preset.chassis,
				arms = preset.arms,
				core = preset.core,
				legs = preset.legs,
			}
			if not sameChoice(next, choice) then
				commit(next, nil)
			end
		end,
		armor = function(index: number)
			pickLook("armor", index)
		end,
		accent = function(index: number)
			pickLook("accent", index)
		end,
		finish = function(index: number)
			pickLook("finish", index)
		end,
		crest = function(index: number)
			local item = Looks.crestItem(index)
			if item ~= nil and not owned[item] then
				-- Not theirs yet: off to the shop, wearing it.
				for shopIndex, entry in Shop.Items do
					if entry.id == item then
						setTab(SHOP_TAB)
						trying = shopIndex
						refresh()
					end
				end
				return
			end
			pickLook("crest", index)
		end,
		look = pickLook,
		cases = function()
			local openCases = options.openCases
			if openCases ~= nil then
				openCases()
			end
		end,
		item = tryOn,
		itemAction = function(index: number)
			local item = Shop.Items[index]
			if item == nil then
				return
			end
			if owned[item.id] then
				-- Owned: put it on, or take it off when it is on.
				local nextChoice, nextLook = wearingItem(item, wearing(item, choice, look))
				trying = nil
				commit(if sameChoice(nextChoice, choice) then nil else nextChoice, nextLook)
				return
			end
			local buy = options.buy
			local forCoins = item.coins ~= nil and coins >= item.coins
			local forRobux = item.coins == nil and Shop.forRobux(item)
			-- A Robux item is not prompted again while its purchase is on its way, nor twice in quick succession.
			local settled = not awaiting[item.id] and lastNow - (promptedAt[item.id] or -math.huge) > PROMPT_GUARD
			if buy ~= nil and walletReady and (forCoins or (forRobux and settled)) then
				equipWhenOwned = item.id
				trying = index
				if forRobux then
					promptedAt[item.id] = lastNow
				end
				options.play("whoosh", 0.2, 1.8)
				buy(item)
			else
				options.play("clank", 0.1, 0.8)
			end
			refresh()
		end,
		tab = setTab,
		done = function()
			close()
		end,
	}

	local function modeFor(size: Vector2): string
		if size.X / math.max(size.Y, 1) < SHEET_ASPECT then
			return "sheet"
		end
		return if compact then "compact" else "side"
	end

	-- Builds the panel for the view's size, or builds it again when the size or the input changed what suits it.
	local function ensureUi()
		local size = gui.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			return
		end
		local mode = modeFor(size)
		local current = ui
		if current ~= nil and current.mode == mode then
			return
		end
		if current ~= nil then
			current.panel:Destroy()
		end
		local built = buildUi(gui, mode, actions, options.openCases ~= nil)
		ui = built
		built.panel.Visible = opened
		refresh()
		applyTab()
	end

	local function adopt(loadoutCode: number, lookCode: number)
		choice = Loadout.decode(loadoutCode)
		look = Looks.decode(lookCode)
		refresh()
	end

	-- The codes the server has published for the player. Anything that is not a real code is ignored.
	local function serverCodes(): (number?, number?)
		local loadoutCode = owner:GetAttribute("GarageLoadout")
		local lookCode = owner:GetAttribute("GarageLook")
		if not Loadout.isValidCode(loadoutCode) or not Looks.isValidCode(lookCode) then
			return nil, nil
		end
		return loadoutCode :: number, lookCode :: number
	end

	local function slide(target: UDim2, style: Enum.EasingStyle, direction: Enum.EasingDirection, seconds: number)
		local current = ui
		if current ~= nil then
			TweenService:Create(current.panel, TweenInfo.new(seconds, style, direction), { Position = target }):Play()
		end
	end

	local function open()
		if opened then
			return
		end
		opened = true
		openedAt = lastNow
		local loadoutCode, lookCode = serverCodes()
		if not dirty and loadoutCode ~= nil and lookCode ~= nil then
			adopt(loadoutCode, lookCode)
		end
		ensureUi()
		local current = ui
		if current ~= nil then
			current.panel.Visible = true
			current.panel.Position = current.hidden
			slide(current.rest, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 0.32)
			if UserInputService.PreferredInput == Enum.PreferredInput.Gamepad then
				GuiService.SelectedObject = current.chassis.chips[choice.chassis].button
			end
		end
		options.play("whoosh", 0.25, 1.5)
	end

	close = function()
		if not opened then
			return
		end
		opened = false
		trying = nil
		tryingCase = nil
		local current = ui
		if current ~= nil then
			slide(current.hidden, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0.2)
			task.delay(0.22, function()
				if not opened and ui == current then
					current.panel.Visible = false
				end
			end)
			if GuiService.SelectedObject ~= nil and GuiService.SelectedObject:IsDescendantOf(current.panel) then
				GuiService.SelectedObject = nil
			end
		end
	end

	local function step(now: number)
		lastNow = now
		if readWallet() then
			local bought = equipWhenOwned
			if bought ~= nil and owned[bought] then
				-- A purchase went through: put the item on.
				equipWhenOwned = nil
				local item = Shop.item(bought)
				if item ~= nil and not wearing(item, choice, look) then
					local nextChoice, nextLook = wearingItem(item, false)
					trying = nil
					commit(if sameChoice(nextChoice, choice) then nil else nextChoice, nextLook)
				end
			end
			refresh()
		end
		local loadoutCode, lookCode = serverCodes()
		if dirty then
			if loadoutCode ~= nil and lookCode ~= nil and hasTaken(loadoutCode, lookCode) then
				dirty = false
				table.clear(changed)
				holdUntil = now + HOLD_SECONDS
			elseif now - dirtySince > GIVE_UP_SECONDS then
				-- The server never took the picks, so show what it has.
				dirty = false
				table.clear(changed)
				if loadoutCode ~= nil and lookCode ~= nil then
					adopt(loadoutCode, lookCode)
				end
			elseif now - lastSend >= SEND_INTERVAL then
				lastSend = now
				options.send(table.clone(changed))
			end
		elseif now >= holdUntil and loadoutCode ~= nil and lookCode ~= nil then
			-- Nothing of ours is waiting, so follow the server (a saved garage arriving late, for one).
			if loadoutCode ~= Loadout.encode(choice) or lookCode ~= Looks.encode(look) then
				adopt(loadoutCode, lookCode)
			end
		end

		local size = gui.AbsoluteSize
		if size ~= lastSize then
			lastSize = size
			if ui ~= nil or opened then
				ensureUi()
			end
		elseif opened and ui == nil then
			ensureUi()
		end
	end

	local keys = UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if not opened then
			return
		end
		local key = input.KeyCode
		local settled = lastNow - openedAt > KEY_GUARD
		if
			key == Enum.KeyCode.ButtonB or (not processed and (key == Enum.KeyCode.Backspace or key == Enum.KeyCode.G))
		then
			if settled then
				close()
			end
		elseif key == Enum.KeyCode.ButtonL1 or (not processed and key == Enum.KeyCode.Q) then
			setTab(tab - 1)
		elseif key == Enum.KeyCode.ButtonR1 or (not processed and key == Enum.KeyCode.E) then
			setTab(tab + 1)
		end
	end)

	return {
		open = open,
		close = close,
		isOpen = function()
			return opened
		end,
		actions = actions,
		step = step,
		purchaseFinished = function(item: string, purchased: boolean)
			if purchased then
				if not owned[item] then
					awaiting[item] = true
				end
			else
				promptedAt[item] = nil
				if equipWhenOwned == item then
					equipWhenOwned = nil
				end
			end
			refresh()
		end,
		preview = function(): (number?, number?)
			local item = if trying ~= nil and opened then Shop.Items[trying] else nil
			if item ~= nil then
				local tryChoice, tryLook = wearingItem(item, false)
				return Loadout.encode(tryChoice), Looks.encode(tryLook)
			end
			local case = tryingCase
			if case ~= nil and opened then
				local tryLook: any = table.clone(look)
				tryLook[case.key] = case.index
				return Loadout.encode(choice), Looks.encode(tryLook)
			end
			if dirty or lastNow < holdUntil then
				return Loadout.encode(choice), Looks.encode(look)
			end
			return nil, nil
		end,
		current = function(): (number, number)
			return Loadout.encode(choice), Looks.encode(look)
		end,
		room = function(viewport: Vector2): (number, number)
			local current = ui
			if current == nil then
				return 0, 0
			end
			local origin = gui.AbsolutePosition
			local size = gui.AbsoluteSize
			if current.mode == "sheet" then
				local top = origin.Y + size.Y - current.metrics.margin - size.Y * SHEET_HEIGHT
				return 0, math.clamp((viewport.Y - top) / math.max(viewport.Y, 1), 0, 0.9)
			end
			local right = origin.X + current.metrics.margin + current.metrics.width + 8
			return math.clamp(right / math.max(viewport.X, 1), 0, 0.85), 0
		end,
		setCompact = function(value: boolean)
			if value ~= compact then
				compact = value
				if ui ~= nil then
					ensureUi()
				end
			end
		end,
		destroy = function()
			keys:Disconnect()
			local current = ui
			if current ~= nil then
				current.panel:Destroy()
			end
			ui = nil
			opened = false
		end,
	}
end

return GaragePanel
