--!strict
-- QuickZone v1.6.0-beta.1
-- https://github.com/LDGerrits/QuickZone
-- MIT License, Copyright (c) 2026 Loek Gerrits
--[=[
	@class QuickZone
	A high-performance, physics-free spatial query library for Roblox.
	Maintain 60 FPS with 1M+ zones.
]=]

local Types = require(script.Types)
local Entities = require(script.Core.Entities)
local Groups = require(script.Core.Groups)
local References = require(script.Core.References)
local Registry = require(script.Core.Registry)
local Scheduler = require(script.Core.Scheduler)
local Visualizer = require(script.Core.Visualizer)
local ZoneShapes = require(script.Core.ZoneShapes)
local Destroyed = require(script.Utils.Destroyed)
local Log = require(script.Utils.Log)
local Snapshot = require(script.Utils.Snapshot)

local isPlayer = References.isPlayer
local entityOf = References.entityOf
local leavesAtPoint = ZoneShapes.leavesAtPoint
local leafHitContains = ZoneShapes.leafHitContains
local containsPoint = ZoneShapes.containsPoint

local entityData = Entities.entityData
local entityToReference = References.entityToReference
local referenceToEntity = References.referenceToEntity
local groups = Registry.groups
local observers = Registry.observers
local zoneIdToZoneObj = Registry.zoneIdToZoneObj
local zoneSlotIds = ZoneShapes.zoneSlotIds

local queryHits = {} :: { number }
local spareCandidates = {} :: { { Types.InternalZone } }

export type QuickZone = Types.QuickZone
export type Zone = Types.Zone
export type Zones = Types.Zones
export type Observer<T> = Types.Observer<T>
export type Group<T> = Types.Group<T>
export type Entity = Types.Entity

local QuickZone = {
	Zone = require(script.API.Zone) :: Types.ZoneClass,
	Observer = require(script.API.Observer) :: Types.ObserverClass,
	Group = require(script.API.Group) :: Types.GroupClass,
}

--[=[ 
	Configure the QuickZone settings. 

	```lua
	QuickZone:configure({
		enabled = true,
		autoSyncRate = 10,
		frameBudget = 0.5,
	})
	```

	@tag Chainable
	@method configure
	@within QuickZone
	@param config { enabled: boolean?, autoSyncRate: number?, frameBudget: number? }
	@return QuickZone
]=]
function QuickZone:configure(config: { enabled: boolean?, autoSyncRate: number?, frameBudget: number? }): QuickZone
	if type(config) ~= 'table' then
		Log.fatal('configure expects a config table, got %s.', nil, typeof(config))
	end
	if config.autoSyncRate ~= nil then
		Scheduler.checkAutoSyncRate(config.autoSyncRate)
	end
	if config.frameBudget ~= nil then
		local ms = config.frameBudget
		Scheduler.checkFrameBudget(if type(ms) == 'number' then ms / 1000 else ms)
	end

	if config.enabled ~= nil then
		self:setEnabled(config.enabled)
	end

	if config.autoSyncRate ~= nil then
		self:setAutoSyncRate(config.autoSyncRate)
	end

	if config.frameBudget ~= nil then
		self:setFrameBudget(config.frameBudget)
	end

	return self
end

--[=[ 
	Enables or disables automatic updating. If false, you must call `QuickZone:update(dt)` manually.

	@tag Chainable
	@method setEnabled
	@within QuickZone
	@param enabled boolean
	@return QuickZone
]=]
function QuickZone:setEnabled(enabled: boolean): QuickZone
	Scheduler.setEnabled(not not enabled)
	return self
end

--[=[ 
	Manually processes the spatial queries and trigger callbacks.
	This is only necessary if you disabled automatic updating.

	Called from inside a callback, while an update is running, it does nothing: its work is done by the next update.

	@tag Chainable
	@method update
	@within QuickZone
	@param dt number? -- Seconds since the last update. An update checks the share `updateRate * dt` of the entities, so left out (0) it checks only one per update rate
	@return QuickZone
]=]
function QuickZone:update(dt: number?): QuickZone
	Scheduler.update(dt)
	return self
end

--[=[ 
	Sets the automatic sync rate for zones with references. 
	This controls how often QuickZone checks the reference's position and updates the zone accordingly.

	@tag Chainable
	@method setAutoSyncRate
	@within QuickZone
	@param hz number -- Sync frequency in Hz. Set to 0 to disable auto-syncing.
	@return QuickZone	
]=]
function QuickZone:setAutoSyncRate(hz: number): QuickZone
	Scheduler.setAutoSyncRate(hz)
	return self
end

--[=[ 
	Instantly forces the internal trees to rebuild if any zones have been modified.

	This is only necessary if you have made manual changes to zones or references
	and want to ensure the changes take effect immediately. 
	Otherwise, the Scheduler will automatically rebuild the trees on the next update step.

	@tag Chainable
	@method rebuild
	@within QuickZone
	@return QuickZone
]=]
function QuickZone:rebuild(): QuickZone
	ZoneShapes.rebuildTrees()
	return self
end

--[=[ 
	Set a reference to an entity. If set, the callbacks will now pass the reference instead of the entity.
	
	```lua
	QuickZone:setReference(transformComponent, numberId)

	local entityGroup = QuickZone.Group.new({ entities = { transformComponent } })
	local observer = QuickZone.Observer.new({ groups = { entityGroup } })

	observer:onEnter(function(numberId, zone)
		print(tostring(numberId) .. " entered!")
	end)
	```

	:::info Lifetime
	The reference is forgotten once the entity leaves its last group, so set it again when you add the entity back.
	The `HumanoidRootPart` of a player QuickZone tracks keeps the player as its reference; setting another one is ignored.
	A `Player` cannot be the reference of another entity.
	:::

	@tag Chainable
	@method setReference
	@within QuickZone
	@param entity Entity
	@param reference any?
	@return QuickZone
]=]
function QuickZone:setReference(entity: Entity, reference: any?): QuickZone
	local oldReference = entityToReference[entity]

	if isPlayer(oldReference) then
		if reference ~= oldReference then
			Log.warn("Cannot change the reference of a player's HumanoidRootPart. Ignoring request.", nil)
		end
		return self
	end
	if isPlayer(reference) then
		Log.warn("Cannot use a Player as an entity's reference. Ignoring request.", nil)
		return self
	end
	References.link(entity, reference)
	return self
end

--[=[ 
	Sets the global execution budget for the Scheduler per frame in milliseconds.
	
	The Scheduler will 'dispatch' entity steps until this threshold is reached, 
	at which point it yields until the next frame to prevent render stutter.
	
	Defaults to 1ms.

	```lua
	-- Allow QuickZone to use up to 0.5ms of frame time
	QuickZone:setFrameBudget(0.5)
	```

	@tag Chainable
	@method setFrameBudget
	@within QuickZone
	@param ms number -- Time in milliseconds
	@return QuickZone
]=]
function QuickZone:setFrameBudget(ms: number): QuickZone
	Scheduler.setFrameBudget(if type(ms) == 'number' then ms / 1000 else ms)
	return self
end

--[=[
	Instantly and safely removes the entity from QuickZone. 
	It will be removed from all Groups, resolving any active Observers 
	and firing their `onExit` events. Managed groups (`Group.players`, `Group.fromTag`) keep it,
	and warn once, as they decide their own members.

	Accepts a Player, an entity, or the reference an entity was given with `setReference`.

	@tag Chainable
	@method removeEntity
	@within QuickZone
	@param entity any
	@return QuickZone
]=]
function QuickZone:removeEntity(entity: any): QuickZone
	local asked = {} :: { [any]: true }

	if isPlayer(entity) then
		for _, group in Groups.ofPlayer(entity) do
			asked[group] = true
			group:remove(entity)
		end
	end

	entity = entityOf(entity)

	local groupIds = Entities.groupsOf(entity)
	if not groupIds then
		return self
	end

	local idsToRemove = {}
	for groupId in groupIds do
		table.insert(idsToRemove, groupId)
	end

	local reference = entityToReference[entity]
	local target = if isPlayer(reference) then reference else entity
	for _, groupId in idsToRemove do
		local group = groups[groupId]
		if group and not asked[group] then
			group:remove(target)
		end
	end

	return self
end

--[=[
	Returns the physical Entity associated with the reference.

	@method getEntityOfReference
	@within QuickZone
	@param reference any
	@return Entity?
]=]
function QuickZone:getEntityOfReference(reference: any): Types.Entity?
	local entity = referenceToEntity[reference]
	if entity then
		return entity
	end

	return if Entities.canTrack(reference) then reference else nil
end

--[=[
	Returns the reference associated with the Entity.

	@method getReferenceOfEntity
	@within QuickZone
	@param entity Entity
	@return any
]=]
function QuickZone:getReferenceOfEntity(entity: any): any
	return References.referenceOf(entity)
end

--[=[ 
	Returns an array of all Observers currently existing.

	@method getObservers
	@within QuickZone
	@return { Observer }
]=]
function QuickZone:getObservers(): { Types.Observer<any> }
	return Snapshot.collect(Snapshot.values(observers) :: () -> Types.Observer<any>?)
end

--[=[ 
	Returns an array of all Groups (including PlayerGroups) currently 
	registered.

	@method getGroups
	@within QuickZone
	@return { Group }
]=]
function QuickZone:getGroups(): { Types.Group }
	return Snapshot.collect(Snapshot.values(groups) :: () -> Types.Group?)
end

--[=[ 
	Returns an array containing every Zone currently registered.
	This includes both static and dynamic zones.

	@method getZones
	@within QuickZone
	@return { Zone }
]=]
function QuickZone:getZones(): { Types.Zone }
	return Snapshot.collect(Snapshot.values(zoneIdToZoneObj) :: () -> Types.Zone?)
end

--[=[ 
	Returns a flattened array of every entity currently 
	being tracked across all Groups.

	@method getEntities
	@within QuickZone
	@return { any }
]=]
function QuickZone:getEntities(): { any }
	local result = {}
	local count = 0

	for entity in entityData do
		count += 1
		result[count] = References.referenceOf(entity)
	end

	return result
end

--[=[ 
	Performs a spatial query to find all Zones containing the given point.

	@method getZonesAtPoint
	@within QuickZone
	@param position Vector3 -- The world position to check.
	@return { Zone }
]=]
function QuickZone:getZonesAtPoint(position: Vector3): { Zone }
	local results: { Zone } = {}
	local count = 0

	local hitCount = leavesAtPoint(position, queryHits)
	for i = 1, hitCount do
		local slot = queryHits[i]
		if leafHitContains(slot, position) then
			local zone = zoneIdToZoneObj[zoneSlotIds[slot]]
			if zone then
				count += 1
				results[count] = zone
			end
		end
	end

	return results
end

--[=[ 
	Returns an array of all Zones the given entity is actively inside, 
	based on its observer memberships.

	@method getZonesOfEntity
	@within QuickZone
	@param entity any
	@return { Zone }
]=]
function QuickZone:getZonesOfEntity(entity: any): { Types.Zone }
	entity = entityOf(entity)
	local data = entityData[entity]
	if not data then
		return {}
	end

	local results: { Types.Zone } = {}
	local seenZones = {}

	for _, zoneId in data.activeObserverMemberships do
		if seenZones[zoneId] then
			continue
		end
		seenZones[zoneId] = true

		local zone = zoneIdToZoneObj[zoneId]
		if zone then
			table.insert(results, zone)
		end
	end

	return results
end

--[=[ 
	Returns an array of all Groups that the specified entity is currently in.

	@method getGroupsOfEntity
	@within QuickZone
	@param entity any
	@return { Group }
]=]
function QuickZone:getGroupsOfEntity(entity: any): { Types.Group }
	entity = entityOf(entity)
	local groupIds = Entities.groupsOf(entity)
	if not groupIds then
		return if isPlayer(entity) then Groups.ofPlayer(entity) :: { Types.Group } else {}
	end

	local results: { Types.Group } = {}
	local count = 0

	for groupId in groupIds do
		local group = groups[groupId]
		if group then
			count += 1
			results[count] = group
		end
	end

	return results
end

--[=[
	Returns an iterator for all Groups.
	Safe to use while groups are added and removed: those removed before the loop reaches them
	are skipped, those added are not visited. Finishing the loop lets the next one reuse its memory.

	@method iterGroups
	@within QuickZone
	@return () -> Group?
]=]
function QuickZone:iterGroups(): () -> Types.Group?
	return Snapshot.values(groups)
end

--[=[
	Returns an iterator for all Zones.
	Safe to use while zones are added and removed: those removed before the loop reaches them
	are skipped, those added are not visited. Finishing the loop lets the next one reuse its memory.

	@method iterZones
	@within QuickZone
	@return () -> Zone?
]=]
function QuickZone:iterZones(): () -> Types.Zone?
	return Snapshot.values(zoneIdToZoneObj)
end

--[=[
	Returns an iterator for all entities.
	Safe to use while entities are added and removed: those removed before the loop reaches them
	are skipped, those added are not visited. Finishing the loop lets the next one reuse its memory.

	@method iterEntities
	@within QuickZone
	@return () -> any?
]=]
function QuickZone:iterEntities(): () -> any?
	local nextEntity = Snapshot.keys(entityData)
	return function(): any?
		local entity = nextEntity()
		if entity ~= nil then
			return References.referenceOf(entity)
		end
		return nil
	end
end

--[=[
	Returns an iterator for all Observers.
	Safe to use while observers are added and removed: those removed before the loop reaches them
	are skipped, those added are not visited. Finishing the loop lets the next one reuse its memory.

	@method iterObservers
	@within QuickZone
	@return () -> Observer?
]=]
function QuickZone:iterObservers(): () -> Types.Observer<any>?
	return Snapshot.values(observers)
end

--[=[ 
	Returns an iterator for all Groups that the specified entity is currently in.
	Safe to use while groups are added and removed: those removed before the loop reaches them
	are skipped, those added are not visited. Finishing the loop lets the next one reuse its memory.

	@method iterGroupsOfEntity
	@within QuickZone
	@param entity any
	@return () -> Group?
]=]
function QuickZone:iterGroupsOfEntity(entity: any): () -> Types.Group?
	entity = entityOf(entity)

	local groupIds = Entities.groupsOf(entity)
	if not groupIds then
		local list = if isPlayer(entity) then Groups.ofPlayer(entity) else {}
		local i = 0
		return function(): Types.Group?
			while true do
				i += 1
				local group = list[i]
				if group == nil or not Destroyed.isDead(group) then
					return group
				end
			end
		end
	end

	local nextGroupId = Snapshot.keys(groupIds)
	return function(): Types.Group?
		while true do
			local groupId = nextGroupId()
			if groupId == nil then
				return nil
			end
			local group = groups[groupId]
			if group then
				return group
			end
		end
	end
end

--[=[ 
	Returns an iterator for all unique Zones the given entity is actively inside.

	@method iterZonesOfEntity
	@within QuickZone
	@param entity any
	@return () -> Zone?
]=]
function QuickZone:iterZonesOfEntity(entity: any): () -> Types.Zone?
	entity = entityOf(entity)

	local data = entityData[entity]
	if not data then
		return function()
			return nil
		end
	end

	local nextMembership = Snapshot.keys(data.activeObserverMemberships)
	local seenZones: { [number]: boolean } = {}

	return function(): Types.Zone?
		while true do
			local _, zoneId = nextMembership()
			if not zoneId then
				return nil
			end

			if seenZones[zoneId] then
				continue
			end

			seenZones[zoneId] = true
			local zone = zoneIdToZoneObj[zoneId]

			if zone then
				return zone
			end
		end
	end
end

--[=[
	Returns an iterator that returns every Zone intersecting the given point.
	Ideal for ECS queries. Safe to `break` out of early.

	:::info Changes while iterating
	The zones whose bounds hold the point are found when the iterator is created. Each is checked against
	the point when it is reached, so zones destroyed or moved away in between are skipped, and zones that
	arrive in between are not yielded. Finishing the loop lets the next iterator reuse its memory, so prefer
	that in hot paths.
	:::

	@method iterZonesAtPoint
	@within QuickZone
	@param point Vector3
	@return () -> Zone?
]=]
function QuickZone:iterZonesAtPoint(point: Vector3): () -> Types.Zone?
	local list = table.remove(spareCandidates) or {}
	local count = 0

	local hitCount = leavesAtPoint(point, queryHits)
	for i = 1, hitCount do
		local zone = zoneIdToZoneObj[zoneSlotIds[queryHits[i]]]
		if zone then
			count += 1
			list[count] = zone
		end
	end

	local candidates: { Types.InternalZone }? = list
	local index = 0

	return function(): Types.Zone?
		if not candidates then
			return nil
		end

		while index < count do
			index += 1
			local zone = candidates[index]
			if not Destroyed.isDead(zone) and containsPoint(zone.slot, point) then
				return zone
			end
		end

		table.clear(candidates)
		table.insert(spareCandidates, candidates)
		candidates = nil

		return nil
	end
end

--[=[ 
	Enables or disables visual rendering of all registered Zones.
	Static and Dynamic zones are colored differently based on their active status.

	@tag Chainable
	@method visualize
	@within QuickZone
	@param enabled boolean -- Whether to show the debug visuals.
	@return QuickZone
]=]
function QuickZone:visualize(enabled: boolean): QuickZone
	Visualizer.setEnabled(enabled)
	return self
end

-- Through any, as the old type solver can't relate the two
return (QuickZone :: any) :: Types.QuickZone
