--!strict

-- The tracking record of each entity, the groups it is in, and what callbacks call it, such as the player for their root.

local Config = require(script.Parent.Parent.Config)
local Types = require(script.Parent.Parent.Types)
local Log = require(script.Parent.Parent.Utils.Log)
local Registry = require(script.Parent.Registry)

local STRAT_POS = Config.Strategy.POS
local STRAT_PRIM = Config.Strategy.PRIM
local STRAT_WORLD = Config.Strategy.WORLD
local STRAT_CFRAME = Config.Strategy.CFRAME
local STRAT_TRANSFORM = Config.Strategy.TRANSFORM
local STRAT_PIVOT = Config.Strategy.PIVOT

local DEFAULT_PRECISION_SQ = Config.Observer.precision ^ 2

local UNCHECKED_VERSION = Config.UNCHECKED_VERSION

local Entities = {}

Entities.entityData = {} :: { [Types.Entity]: Types.EntityData }

local entityData = Entities.entityData
local groups = Registry.groups

local function strategyOf(entity: any): number?
	if typeof(entity) == 'Instance' then
		local instance: Instance = entity
		if instance:IsA('BasePart') then
			return STRAT_POS
		elseif instance:IsA('Attachment') or instance:IsA('Bone') then
			return STRAT_WORLD
		elseif instance:IsA('Camera') then
			return STRAT_CFRAME
		elseif instance:IsA('Model') then
			return instance.PrimaryPart and STRAT_PRIM or STRAT_PIVOT
		end
	elseif typeof(entity) == 'table' then
		if entity.Position then
			return STRAT_POS
		elseif entity.CFrame then
			return STRAT_CFRAME
		elseif entity.Transform then
			return STRAT_TRANSFORM
		elseif entity.WorldPosition then
			return STRAT_WORLD
		elseif entity.GetPivot then
			return STRAT_PIVOT
		end
	end
	return nil
end

function Entities.canTrack(x: any): boolean
	return strategyOf(x) ~= nil
end

function Entities.dropGroup(group: Types.InternalGroup)
	table.clear(group.members)
	table.clear(group.memberIndices)
end

function Entities.groupsOf(entity: Types.Entity): { [number]: true }?
	local data = entityData[entity]
	return data and data.groups
end

function Entities.isIn(entity: Types.Entity, groupId: number): boolean
	local data = entityData[entity]
	return data ~= nil and data.groups[groupId] == true
end

function Entities.join(entity: Types.Entity, groupId: number): boolean
	if Entities.isIn(entity, groupId) then
		return false
	end

	local data = entityData[entity]
	if not data then
		local strat = strategyOf(entity)
		if not strat then
			Log.nonFatal(
				'Invalid entity (%s). Expected BasePart, Model, Bone, Attachment, Camera, or a valid EntityTable.',
				nil,
				tostring(entity)
			)
			return false
		end

		local newData: Types.EntityData = {
			strategy = strat,
			groups = {},
			dropped = false,
			linkedObservers = nil,
			lastPosition = Vector3.zero,
			activeObserverMemberships = {},
			precisionSq = DEFAULT_PRECISION_SQ,
			updateRate = -1,
			bucketIndex = 0,
			dynamicVersion = UNCHECKED_VERSION,
			staticVersion = UNCHECKED_VERSION,
			logicVersion = UNCHECKED_VERSION,
			needsStatic = false,
			needsDynamic = false,
			clearCenter = Vector3.zero,
			clearRadius = 0,
		}
		entityData[entity] = newData
		data = newData
	end
	local memberOf = (data :: Types.EntityData).groups
	memberOf[groupId] = true

	local group = groups[groupId]
	local members = group.members
	local idx = #members + 1
	members[idx] = entity
	group.memberIndices[entity] = idx
	return true
end

function Entities.leave(entity: Types.Entity, groupId: number)
	local data = entityData[entity]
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

function Entities.isGroupless(data: Types.EntityData): boolean
	return not data.dropped and next(data.groups) == nil
end

Entities.entityToReference = (setmetatable({}, { __mode = 'k' }) :: any) :: { [Types.Entity]: any }
Entities.referenceToEntity = (setmetatable({}, { __mode = 'v' }) :: any) :: { [any]: Types.Entity }

Entities.everLinked = false

local entityToReference = Entities.entityToReference
local referenceToEntity = Entities.referenceToEntity

function Entities.isPlayer(x: any): boolean
	return typeof(x) == 'Instance' and (x :: Instance):IsA('Player')
end

function Entities.entityOf(x: any): Types.Entity
	if entityData[x] then
		return x
	end
	return referenceToEntity[x] or x
end

function Entities.referenceOf(entity: Types.Entity): any
	return entityToReference[entity] or entity
end

function Entities.link(entity: Types.Entity, reference: any?)
	local oldReference = entityToReference[entity]
	if oldReference ~= nil and oldReference ~= reference and referenceToEntity[oldReference] == entity then
		referenceToEntity[oldReference] = nil
	end
	entityToReference[entity] = reference
	if reference ~= nil then
		Entities.everLinked = true
		referenceToEntity[reference] = entity
	end
end

local function forget(entity: Types.Entity)
	if not Entities.isPlayer(entityToReference[entity]) then
		Entities.link(entity, nil)
	end
end

function Entities.release(reference: any, entity: Types.Entity)
	if referenceToEntity[reference] == entity then
		referenceToEntity[reference] = nil
	end
end

function Entities.drop(entity: Types.Entity, data: Types.EntityData)
	data.dropped = true
	entityData[entity] = nil
	forget(entity)
end

return Entities
