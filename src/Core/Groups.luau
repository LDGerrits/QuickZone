--!strict

-- Group membership: adding and removing entities, and following each player's character root through respawns.

local Players = game:GetService('Players')

local Types = require(script.Parent.Parent.Types)
local Entities = require(script.Parent.Entities)
local Occupancy = require(script.Parent.Occupancy)
local Registry = require(script.Parent.Registry)
local Scheduler = require(script.Parent.Scheduler)
local Destroyed = require(script.Parent.Parent.Utils.Destroyed)
local Log = require(script.Parent.Parent.Utils.Log)

type Tracked = {
	groupIds: { [number]: true },
	character: Model?,
	hrp: BasePart?,
	stop: () -> (),
}

local tracked = {} :: { [Player]: Tracked }
-- Parent is still Players while PlayerRemoving runs
local leaving = (setmetatable({}, { __mode = 'k' }) :: any) :: { [Player]: true }

local groups = Registry.groups
local isPlayer = Entities.isPlayer

local Groups = {}

local function isDestroyed(groupId: number): boolean
	local group = groups[groupId]
	return group == nil or Destroyed.isDestroyed(group)
end

local function unwatchAll(group: Types.InternalGroup)
	for _, conn in group.removalWatches do
		conn:Disconnect()
	end
	table.clear(group.removalWatches)
end

local function join(entity: Types.Entity, groupId: number): boolean
	if Entities.isIn(entity, groupId) then
		return false
	end

	local data = Entities.getOrCreate(entity)
	if not data then
		return false
	end
	data.groups[groupId] = true

	local group = groups[groupId]
	local members = group.members
	local idx = #members + 1
	members[idx] = entity
	group.memberIndices[entity] = idx
	return true
end

local function leave(entity: Types.Entity, groupId: number)
	local data = Entities.entityData[entity]
	if data then
		data.groups[groupId] = nil
	end

	local group = groups[groupId]
	local indices = group and group.memberIndices
	local idx = indices and indices[entity]
	if idx then
		local members = (group :: Types.InternalGroup).members
		local lastIdx = #members
		local lastEntity = members[lastIdx]
		members[idx] = lastEntity
		indices[lastEntity] = idx
		members[lastIdx] = nil
		indices[entity] = nil
	end
end

local function removeEntity(groupId: number, entity: Types.Entity)
	if not Entities.isIn(entity, groupId) then
		return
	end

	local group = groups[groupId]
	local watches = group and group.removalWatches
	local watch = watches and watches[entity :: any]
	if watch then
		watch:Disconnect()
		watches[entity :: any] = nil
	end

	local data = Entities.entityData[entity] :: Types.EntityData
	leave(entity, groupId)

	Scheduler.recheck(entity)

	Occupancy.exitUnsubscribed(entity, data)
	Occupancy.groupsChanged(entity)

	if Entities.isGroupless(data) then
		Scheduler.forget(entity, data)
		Entities.drop(entity, data)
	end
end

local function isTrackedRoot(groupId: number, entity: Types.Entity): boolean
	local reference = Entities.entityToReference[entity]
	local state = if isPlayer(reference) then tracked[reference] else nil
	return state ~= nil and (state.hrp :: any) == entity and state.groupIds[groupId] ~= nil
end

local function watchRemoval(group: Types.InternalGroup, entity: Types.Entity)
	local watches = group.removalWatches
	if typeof(entity) == 'Instance' and not watches[entity] then
		local groupId = group.id
		watches[entity] = entity.AncestryChanged:Connect(function(_, parent)
			if not parent and not isTrackedRoot(groupId, entity :: any) then
				removeEntity(groupId, entity :: any)
			end
		end)
	end
end

local function addEntity(groupId: number, entity: Types.Entity)
	if isDestroyed(groupId) then
		return
	end
	if entity == nil then
		Log.nonFatal('Cannot add nil to Group %d.', nil, groupId)
		return
	end

	if not join(entity, groupId) then
		return
	end

	Scheduler.recheck(entity)

	local group = groups[groupId]
	if group.autoClean then
		watchRemoval(group, entity)
	end

	Occupancy.groupsChanged(entity)
end

function Groups.setAutoClean(groupId: number, enabled: boolean)
	local group = groups[groupId]
	if group.autoClean == enabled then
		return
	end
	group.autoClean = enabled
	if enabled then
		for _, entity in group.members do
			watchRemoval(group, entity)
		end
	else
		unwatchAll(group)
	end
end

local stopTracking: (player: Player) -> ()

local function trackPlayer(player: Player, groupIds: { [number]: true }): Tracked
	local state: Tracked = { groupIds = groupIds, stop = nil :: any }
	tracked[player] = state

	local charConn: RBXScriptConnection?
	local charAncestryConn: RBXScriptConnection?
	local hrpConn: RBXScriptConnection?

	local function clearHrp(targetHrp: BasePart?)
		if targetHrp and targetHrp ~= state.hrp then
			return
		end

		if hrpConn then
			hrpConn:Disconnect()
			hrpConn = nil
		end

		local hrp = state.hrp
		if hrp then
			state.hrp = nil
			Entities.release(player, hrp)

			for groupId in table.clone(state.groupIds) do
				if state.hrp == hrp then
					break
				end
				removeEntity(groupId, hrp)
			end

			local data = Entities.entityData[hrp]
			if data and state.hrp ~= hrp then
				Occupancy.exitAll(hrp, data)
			end
			if state.hrp ~= hrp then
				Entities.link(hrp, nil)
				if Entities.entityData[hrp] then
					Scheduler.recheck(hrp)
				end
			end
		end
	end

	local function clearCharacter()
		state.character = nil
		if charConn then
			charConn:Disconnect()
			charConn = nil
		end
		if charAncestryConn then
			charAncestryConn:Disconnect()
			charAncestryConn = nil
		end
		clearHrp()
	end

	local function checkHrp(character: Model)
		if character ~= state.character then
			return
		end

		local hrp = character:FindFirstChild('HumanoidRootPart')

		if hrp and hrp:IsA('BasePart') and hrp ~= state.hrp and hrp:IsDescendantOf(workspace) then
			clearHrp()

			local data = Entities.entityData[hrp]
			if data then
				Occupancy.exitAll(hrp, data)
			end
			if character ~= state.character or (state.hrp :: any) or not hrp:IsDescendantOf(workspace) then
				return
			end
			state.hrp = hrp

			Entities.link(hrp, player)
			if Entities.entityData[hrp] then
				Scheduler.recheck(hrp)
			end

			hrpConn = hrp.AncestryChanged:Connect(function()
				if not hrp:IsDescendantOf(workspace) then
					clearHrp(hrp)
					local current = state.character
					if current and current:IsDescendantOf(workspace) then
						checkHrp(current)
					end
				end
			end)

			for groupId in table.clone(state.groupIds) do
				if state.hrp ~= hrp then
					break
				elseif state.groupIds[groupId] then
					addEntity(groupId, hrp)
				end
			end
		end
	end

	local function onCharacterAdded(character: Model)
		if next(state.groupIds) == nil then
			stopTracking(player)
			return
		end

		clearCharacter()
		state.character = character
		checkHrp(character)

		charConn = character.ChildAdded:Connect(function(child)
			if child.Name == 'HumanoidRootPart' then
				checkHrp(character)
			end
		end)

		-- Put back into the world, a character keeps its HRP without ChildAdded
		charAncestryConn = character.AncestryChanged:Connect(function()
			if character:IsDescendantOf(workspace) then
				checkHrp(character)
			end
		end)
	end

	local addedConn = player.CharacterAdded:Connect(onCharacterAdded)
	local removingConn = player.CharacterRemoving:Connect(function(character)
		if state.character == character then
			clearCharacter()
		end
	end)

	state.stop = function()
		addedConn:Disconnect()
		removingConn:Disconnect()
		clearCharacter()
	end

	if player.Character then
		onCharacterAdded(player.Character)
	end
	return state
end

local function addPlayer(groupId: number, player: Player)
	if player.Parent ~= Players or leaving[player] then
		return
	end

	local state = tracked[player]
	if state then
		state.groupIds[groupId] = true
	else
		state = trackPlayer(player, { [groupId] = true })
	end

	local hrp = state.hrp
	if hrp then
		addEntity(groupId, hrp)
	end
end

local function removePlayer(groupId: number, player: Player)
	local state = tracked[player]
	if not state then
		return
	end

	state.groupIds[groupId] = nil
	local hrp = state.hrp
	if hrp then
		removeEntity(groupId, hrp)
	end
end

local function hasPlayer(groupId: number, player: Player): boolean
	local state = tracked[player]
	return state ~= nil and state.groupIds[groupId] ~= nil
end

function Groups.ofPlayer(player: Player): { Types.InternalGroup }
	local list = {}
	local state = tracked[player]
	if state then
		for groupId in state.groupIds do
			table.insert(list, groups[groupId])
		end
	end
	return list
end

local function dropAllPlayers(groupId: number)
	for _, state in tracked do
		state.groupIds[groupId] = nil
	end
end

function stopTracking(player: Player)
	local state = tracked[player]
	if state then
		state.stop()
		tracked[player] = nil
	end
end

local function removeMember(groupId: number, entity: Types.Entity)
	local reference = Entities.entityToReference[entity]
	if isPlayer(reference) then
		removePlayer(groupId, reference)
		if Entities.entityOf(reference) == entity then
			return
		end
	end
	removeEntity(groupId, entity)
end

function Groups.add(groupId: number, reference: any)
	if isDestroyed(groupId) then
		return
	end

	if isPlayer(reference) then
		addPlayer(groupId, reference)
	else
		addEntity(groupId, Entities.entityOf(reference))
	end
end

function Groups.addBulk(groupId: number, references: { any })
	for _, reference in references do
		Groups.add(groupId, reference)
	end
end

function Groups.remove(groupId: number, reference: any)
	if isPlayer(reference) then
		removePlayer(groupId, reference)
		return
	end

	removeMember(groupId, Entities.entityOf(reference))
end

function Groups.removeBulk(groupId: number, references: { any })
	for _, reference in references do
		Groups.remove(groupId, reference)
	end
end

Groups.addEntity = addEntity
Groups.removeEntity = removeEntity

function Groups.clear(groupId: number)
	dropAllPlayers(groupId)
	local group = groups[groupId]
	local members = group and group.members
	if members then
		for idx = #members, 1, -1 do
			local entity = members[idx]
			if entity ~= nil then
				removeMember(groupId, entity)
			end
		end
	end
end

function Groups.contains(groupId: number, reference: any): boolean
	return Entities.isIn(Entities.entityOf(reference), groupId)
		or (isPlayer(reference) and hasPlayer(groupId, reference))
end

function Groups.create(group: Types.InternalGroup)
	Registry.groups[group.id] = group
end

function Groups.destroy(group: Types.InternalGroup)
	local groupId = group.id
	Groups.clear(groupId)
	Occupancy.groupDestroyed(groupId)

	table.clear(group.members)
	table.clear(group.memberIndices)
	unwatchAll(group)
	Registry.groups[groupId] = nil
end

Players.PlayerRemoving:Connect(function(player)
	leaving[player] = true
	stopTracking(player)
end)

return Groups
