--!native
--!strict

-- The zone each entity is in for each observer. Moving or leaving fires the enter, transition and exit callbacks.

local Callbacks = require(script.Parent.Callbacks)
local Entities = require(script.Parent.Entities)
local Links = require(script.Parent.Links)
local References = require(script.Parent.References)
local Registry = require(script.Parent.Registry)
local ZoneShapes = require(script.Parent.ZoneShapes)
local Types = require(script.Parent.Parent.Types)
local Snapshot = require(script.Parent.Parent.Utils.Snapshot)

local entityData = Entities.entityData
local entityToReference = References.entityToReference
local groups = Registry.groups
local observers = Registry.observers
local isAttached = Links.isAttached
local zoneIdToZoneObj = Registry.zoneIdToZoneObj
local zoneSlotIds = ZoneShapes.zoneSlotIds
local staleSlots = ZoneShapes.staleSlots

local Occupancy = {}

Occupancy.zoneOccupants = {} :: { [number]: number }
Occupancy.zonesBeingDestroyed = {} :: { [number]: true }

local zoneOccupants = Occupancy.zoneOccupants
local zonesBeingDestroyed = Occupancy.zonesBeingDestroyed

local leafHits = {} :: { number }

local fire = Callbacks.fire

local function referenceOf(entity: Types.Entity): any
	return References.everLinked and entityToReference[entity] or entity
end

local function addOccupant(zoneId: number)
	zoneOccupants[zoneId] = (zoneOccupants[zoneId] or 0) + 1
end

local function removeOccupant(zoneId: number)
	local count = zoneOccupants[zoneId]
	if count then
		if count > 1 then
			zoneOccupants[zoneId] = count - 1
		else
			zoneOccupants[zoneId] = nil
		end
	end
end

function Occupancy.bringsIn(groupId: number, entity: Types.Entity, observerId: number): boolean
	return Entities.isIn(entity, groupId) and Links.subscribes(observerId, groupId)
end

function Occupancy.isSubscribed(entity: Types.Entity, observerId: number): boolean
	local data = entityData[entity]
	if not data then
		return false
	end

	for groupId in data.groups do
		local group = groups[groupId]
		if group and group.subscribers[observerId] then
			return true
		end
	end

	return false
end

function Occupancy.move(observerId: number, entity: Types.Entity, data: Types.EntityData, zoneId: number)
	local memberships = data.activeObserverMemberships
	local oldZoneId = memberships[observerId]
	local observer = observers[observerId]
	if oldZoneId == zoneId or not observer then
		return
	end

	memberships[observerId] = zoneId
	observer.tracked[entity] = zoneId
	if oldZoneId then
		removeOccupant(oldZoneId)
	end
	addOccupant(zoneId)

	fire(
		if oldZoneId then observer.transitionedCallbacks else observer.enteredCallbacks,
		observerId,
		referenceOf(entity),
		zoneIdToZoneObj[zoneId],
		entity,
		observer.safety,
		zoneId
	)
end

function Occupancy.exit(observerId: number, entity: Types.Entity, data: Types.EntityData)
	local zoneId = data.activeObserverMemberships[observerId]
	if not zoneId then
		return
	end

	data.activeObserverMemberships[observerId] = nil
	removeOccupant(zoneId)

	local observer = observers[observerId]
	if observer then
		observer.tracked[entity] = nil
		fire(
			observer.exitedCallbacks,
			observerId,
			referenceOf(entity),
			zoneIdToZoneObj[zoneId],
			entity,
			observer.safety
		)
	end
end

local function canMoveInto(slot: number, observerId: number): boolean
	local otherId = zoneSlotIds[slot]
	return otherId ~= nil and not zonesBeingDestroyed[otherId] and isAttached(slot, observerId)
end

local function otherZoneOf(observerId: number, data: Types.EntityData): number?
	local position = data.lastPosition
	local hitCount = ZoneShapes.leavesAtPoint(position, leafHits)
	for i = 1, hitCount do
		local slot = leafHits[i]
		if canMoveInto(slot, observerId) and ZoneShapes.leafHitContains(slot, position) then
			return zoneSlotIds[slot]
		end
	end

	for slot in staleSlots do
		if canMoveInto(slot, observerId) and ZoneShapes.containsPoint(slot, position) then
			return zoneSlotIds[slot]
		end
	end
	return nil
end

local function leaveDestroyedZone(observer: Types.InternalObserver, zoneId: number)
	local observerId = observer.id

	local leaving = {}
	for entity, trackedZoneId in observer.tracked do
		if trackedZoneId == zoneId then
			table.insert(leaving, entity)
		end
	end

	for _, entity in leaving do
		local data = entityData[entity]
		if not data or data.activeObserverMemberships[observerId] ~= zoneId then
			continue
		end
		local otherId = otherZoneOf(observerId, data)
		if otherId then
			Occupancy.move(observerId, entity, data, otherId)
		else
			Occupancy.exit(observerId, entity, data)
		end
	end
end

function Occupancy.exitObserver(observer: Types.InternalObserver)
	local observerId = observer.id
	for entity in Snapshot.keys(observer.tracked) do
		local data = entityData[entity]
		if data then
			Occupancy.exit(observerId, entity, data)
		end
	end
end

function Occupancy.leaveZone(zoneId: number)
	if not zoneOccupants[zoneId] then
		return
	end

	for _, observer in Snapshot.keys(observers) do
		leaveDestroyedZone(observer :: Types.InternalObserver, zoneId)
		if not zoneOccupants[zoneId] then
			break
		end
	end

	zoneOccupants[zoneId] = nil
end

function Occupancy.exitUnsubscribed(entity: Types.Entity, data: Types.EntityData)
	local leaving: { number }? = nil
	for observerId in data.activeObserverMemberships do
		if not Occupancy.isSubscribed(entity, observerId) then
			leaving = leaving or {}
			table.insert(leaving :: { number }, observerId)
		end
	end

	if leaving then
		for _, observerId in leaving do
			if not Occupancy.isSubscribed(entity, observerId) then
				Occupancy.exit(observerId, entity, data)
			end
		end
	end
end

function Occupancy.exitAll(entity: Types.Entity, data: Types.EntityData)
	for observerId in Snapshot.keys(data.activeObserverMemberships) do
		Occupancy.exit(observerId :: number, entity, data)
	end
end

function Occupancy.setZoneDestroying(zoneId: number, destroying: boolean)
	if destroying then
		zonesBeingDestroyed[zoneId] = true
	else
		zonesBeingDestroyed[zoneId] = nil
	end
end

return Occupancy
