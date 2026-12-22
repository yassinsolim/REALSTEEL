--!strict

-- Frame data for the training mode: numbers derived from the move table, a rolling history of simulation states, and a
-- frame advantage measured from that history so the table can be checked against what really happened.

local FightConfig = require(script.Parent.FightConfig)
local FightSim = require(script.Parent.FightSim)

export type MoveFrameData = {
	name: string,
	startup: number,
	active: number,
	recovery: number,
	total: number,
	onHit: number,
	onBlock: number,
	damage: number,
	chip: number,
	-- What blocking it takes off the guard bar.
	guard: number,
}

export type History = {
	size: number,
	latest: number,
	frames: { number },
	stateA: { number },
	stateB: { number },
	stateFrameA: { number },
	stateFrameB: { number },
	moveA: { number },
	moveB: { number },
	hitDoneA: { boolean },
	hitDoneB: { boolean },
	-- How many frames the state each fighter was in lasts when nothing cuts it short.
	lengthA: { number },
	lengthB: { number },
	-- Whether hitstop was still holding both fighters after this frame, so the next one moves nobody.
	held: { boolean },
}

export type Exchange = {
	attacker: number,
	moveId: number,
	blocked: boolean,
	-- Positive when the attacker can act first.
	advantage: number,
	hitFrame: number,
}

local State = FightSim.State

local FrameData = {}

-- The numbers for one of the attacker's moves, as they work against a defender with the given stats (stock when omitted).
function FrameData.forMove(moveId: number, attacker: FightConfig.Stats?, defender: FightConfig.Stats?): MoveFrameData
	local move = (attacker or FightConfig.BaseStats).moves[moveId]
	local suffered = defender or FightConfig.BaseStats
	local committed = move.active + move.recovery
	return {
		name = move.name,
		startup = move.startup,
		active = move.active,
		recovery = move.recovery,
		total = move.startup + move.active + move.recovery,
		onHit = FightSim.hitstunFor(move, suffered) - committed,
		onBlock = FightSim.blockstunFor(move, suffered) - committed,
		damage = move.damage,
		chip = FightSim.chipFor(move, suffered),
		guard = FightSim.guardDamageFor(move, suffered),
	}
end

function FrameData.newHistory(size: number): History
	return {
		size = size,
		latest = -1,
		frames = table.create(size, -1),
		stateA = table.create(size, 0),
		stateB = table.create(size, 0),
		stateFrameA = table.create(size, 0),
		stateFrameB = table.create(size, 0),
		moveA = table.create(size, 0),
		moveB = table.create(size, 0),
		hitDoneA = table.create(size, false),
		hitDoneB = table.create(size, false),
		lengthA = table.create(size, 0),
		lengthB = table.create(size, 0),
		held = table.create(size, false),
	}
end

-- Attacks run their phases and are over on the frame after; the stuns last as long as the hit made them.
local function stateLength(fighter: FightSim.Fighter): number
	if fighter.state == State.Attack then
		local move = fighter.stats.moves[fighter.moveId]
		return move.startup + move.active + move.recovery + 1
	end
	return fighter.stun
end

-- Entries are keyed by frame number, so a resimulated frame overwrites what was recorded before the rollback.
function FrameData.record(history: History, frame: number, a: FightSim.Fighter, b: FightSim.Fighter)
	local index = frame % history.size + 1
	history.frames[index] = frame
	history.stateA[index] = a.state
	history.stateB[index] = b.state
	history.stateFrameA[index] = a.stateFrame
	history.stateFrameB[index] = b.stateFrame
	history.moveA[index] = a.moveId
	history.moveB[index] = b.moveId
	history.hitDoneA[index] = a.hitDone
	history.hitDoneB[index] = b.hitDone
	history.lengthA[index] = stateLength(a)
	history.lengthB[index] = stateLength(b)
	history.held[index] = a.hitstop > 0 or b.hitstop > 0
	history.latest = frame
end

-- Index of a frame's entry, or nil if it is too old or has been invalidated by a rollback.
local function indexOf(history: History, frame: number): number?
	if frame > history.latest or frame <= history.latest - history.size then
		return nil
	end
	local index = frame % history.size + 1
	if history.frames[index] ~= frame then
		return nil
	end
	return index
end

function FrameData.indexOf(history: History, frame: number): number?
	return indexOf(history, frame)
end

-- True for a frame hitstop kept both fighters from moving on, which the move table does not count.
function FrameData.isFrozen(history: History, frame: number): boolean
	local before = indexOf(history, frame - 1)
	return before ~= nil and history.held[before] and indexOf(history, frame) ~= nil
end

local function isStun(state: number): boolean
	return state == State.Hitstun or state == State.Blockstun
end

-- The frame a fighter could act again after `start`, or nil while it still cannot, or when what it was doing was cut
-- short (hit again, thrown, knocked out or put back by a reset) and so says nothing about the move.
local function freeFrame(history: History, start: number, first: boolean): number?
	local states = if first then history.stateA else history.stateB
	local stateFrames = if first then history.stateFrameA else history.stateFrameB
	local lengths = if first then history.lengthA else history.lengthB

	local index = indexOf(history, start)
	if index == nil then
		return nil
	end
	local state, length, reached = states[index], lengths[index], stateFrames[index]
	for frame = start + 1, history.latest do
		index = indexOf(history, frame)
		if index == nil then
			return nil
		end
		if FightSim.isActionable(states[index]) then
			return if reached + 1 >= length then frame else nil
		end
		if states[index] ~= state or stateFrames[index] < reached then
			return nil
		end
		reached = stateFrames[index]
	end
	return nil
end

-- Measures how many frames sooner the attacker could act than the defender after the contact at hitFrame.
local function measure(history: History, hitFrame: number, attacker: number): Exchange?
	local hitIndex = indexOf(history, hitFrame)
	local attackerFree = freeFrame(history, hitFrame, attacker == 1)
	local defenderFree = freeFrame(history, hitFrame, attacker ~= 1)
	if hitIndex == nil or attackerFree == nil or defenderFree == nil then
		return nil
	end
	local moves = if attacker == 1 then history.moveA else history.moveB
	local defenderStates = if attacker == 1 then history.stateB else history.stateA
	return {
		attacker = attacker,
		moveId = moves[hitIndex],
		blocked = defenderStates[hitIndex] == State.Blockstun,
		advantage = defenderFree - attackerFree,
		hitFrame = hitFrame,
	}
end

-- The most recent exchange both fighters played out where one's attack landed or was blocked, if any is still in history.
function FrameData.lastExchange(history: History): Exchange?
	for frame = history.latest, history.latest - history.size + 2, -1 do
		local index = indexOf(history, frame)
		local previous = indexOf(history, frame - 1)
		if index ~= nil and previous ~= nil then
			if
				isStun(history.stateB[index])
				and not isStun(history.stateB[previous])
				and history.stateA[index] == State.Attack
				and history.hitDoneA[index]
			then
				local exchange = measure(history, frame, 1)
				if exchange ~= nil then
					return exchange
				end
			end
			if
				isStun(history.stateA[index])
				and not isStun(history.stateA[previous])
				and history.stateB[index] == State.Attack
				and history.hitDoneB[index]
			then
				local exchange = measure(history, frame, 2)
				if exchange ~= nil then
					return exchange
				end
			end
		end
	end
	return nil
end

-- Which phase a recorded frame was in, for drawing the frame meter.
function FrameData.cellKind(state: number, moveId: number, stateFrame: number, moves: { FightConfig.MoveData }?): string
	if state == State.Attack then
		local move: FightConfig.MoveData? = (moves or FightConfig.Moves)[moveId]
		if move == nil then
			return "idle"
		end
		if stateFrame <= move.startup then
			return "startup"
		elseif stateFrame <= move.startup + move.active then
			return "active"
		end
		return "recovery"
	elseif state == State.Grab then
		local throw = FightConfig.Throw
		if stateFrame <= throw.startup then
			return "startup"
		elseif stateFrame <= throw.startup + throw.active then
			return "active"
		end
		return "recovery"
	elseif state == State.Hitstun then
		return "hitstun"
	elseif state == State.Blockstun then
		return "blockstun"
	elseif state == State.Guard then
		return "guard"
	elseif state == State.Dash then
		return "dash"
	elseif state == State.KO then
		return "ko"
	elseif state == State.GuardBreak then
		return "broken"
	elseif state == State.Throw or state == State.Thrown or state == State.ThrowBreak then
		return "throw"
	end
	return "idle"
end

return FrameData
