--!native
--!optimize 2
--!strict

local Callbacks = require(script.Parent.Callbacks)
local State = require(script.Parent.State)
local ZoneShapes = require(script.Parent.ZoneShapes)
local Types = require(script.Parent.Parent.Types)

local entityData = State.entityData
local entityToGroups = State.entityToGroups
local entityToReference = State.entityToReference
local groupToObservers = State.groupToObservers
local observerTrackingEntities = State.observerTrackingEntities
local observerExitedCallbacks = State.observerExitedCallbacks
local observerGroupTrackers = State.observerGroupTrackers
local observerSafety = State.observerSafety
local observerTransitionedCallbacks = State.observerTransitionedCallbacks
local zoneAttachedObservers = State.zoneAttachedObservers
local zoneIdToZoneObj = State.zoneIdToZoneObj
local zoneOccupants = State.zoneOccupants
local zoneSlotIds = State.zoneSlotIds
local staleSlots = State.staleSlots
local zonesBeingDestroyed = State.zonesBeingDestroyed

local leafHits = {} :: { number }

local fire = Callbacks.fire

local function addOccupant(zoneId: number)
	zoneOccupants[zoneId] = (zoneOccupants[zoneId] or 0) + 1
end

local function removeOccupant(zoneId: number)
	local count = zoneOccupants[zoneId]
	if count then
		zoneOccupants[zoneId] = if count > 1 then count - 1 else nil
	end
end

local function runTrackers(observerId: number, entity: Types.Entity?, destroyedGroupId: number?)
	for _, track in observerGroupTrackers[observerId] or {} do
		track(entity, destroyedGroupId)
	end
end

local Memberships = {}

function Memberships.isSubscribed(entity: Types.Entity, observerId: number): boolean
	local groups = entityToGroups[entity]
	if not groups then
		return false
	end

	for groupId in groups do
		local observers = groupToObservers[groupId]
		if observers and observers[observerId] then
			return true
		end
	end

	return false
end

function Memberships.move(observerId: number, entity: Types.Entity, data: Types.EntityData, zoneId: number): number?
	local memberships = data.activeObserverMemberships
	local oldZoneId = memberships[observerId]
	local tracked = observerTrackingEntities[observerId]
	if oldZoneId == zoneId or not tracked then
		return oldZoneId
	end

	memberships[observerId] = zoneId
	tracked[entity] = zoneId
	if oldZoneId then
		removeOccupant(oldZoneId)
	end
	addOccupant(zoneId)

	return oldZoneId
end

function Memberships.exit(observerId: number, entity: Types.Entity, data: Types.EntityData)
	local zoneId = data.activeObserverMemberships[observerId]
	if not zoneId then
		return
	end

	data.activeObserverMemberships[observerId] = nil
	local tracked = observerTrackingEntities[observerId]
	if tracked then
		tracked[entity] = nil
	end
	removeOccupant(zoneId)

	local reference = entityToReference[entity] or entity
	fire(observerExitedCallbacks, observerId, reference, zoneIdToZoneObj[zoneId], entity, observerSafety[observerId])
end

local function isOtherZone(slot: number, observerId: number, zoneId: number): boolean
	local otherId = zoneSlotIds[slot]
	local attached = zoneAttachedObservers[slot]
	return otherId ~= nil
		and otherId ~= zoneId
		and not zonesBeingDestroyed[otherId]
		and attached ~= nil
		and table.find(attached, observerId) ~= nil
end

local function otherZoneOf(observerId: number, data: Types.EntityData, zoneId: number): number?
	local position = data.lastPosition
	local hitCount = ZoneShapes.leavesAtPoint(position, leafHits)
	for i = 1, hitCount do
		local slot = leafHits[i]
		if isOtherZone(slot, observerId, zoneId) and ZoneShapes.leafContainsPoint(slot, position) then
			return zoneSlotIds[slot]
		end
	end

	for slot in staleSlots do
		if isOtherZone(slot, observerId, zoneId) and ZoneShapes.containsPoint(slot, position) then
			return zoneSlotIds[slot]
		end
	end
	return nil
end

function Memberships.leaveDestroyedZone(observerId: number, zoneId: number)
	local tracked = observerTrackingEntities[observerId]
	if not tracked then
		return
	end

	local leaving = {}
	for entity, trackedZoneId in tracked do
		if trackedZoneId == zoneId then
			table.insert(leaving, entity)
		end
	end

	for _, entity in leaving do
		local data = entityData[entity]
		if not data or data.activeObserverMemberships[observerId] ~= zoneId then
			continue
		end
		local otherId = otherZoneOf(observerId, data, zoneId)
		if otherId then
			Memberships.move(observerId, entity, data, otherId)
			local reference = entityToReference[entity] or entity
			fire(
				observerTransitionedCallbacks,
				observerId,
				reference,
				zoneIdToZoneObj[otherId],
				entity,
				observerSafety[observerId],
				otherId
			)
		else
			Memberships.exit(observerId, entity, data)
		end
	end
end

function Memberships.exitObserver(observerId: number)
	local tracked = observerTrackingEntities[observerId]
	if not tracked then
		return
	end

	local leaving = {}
	for entity in tracked do
		table.insert(leaving, entity)
	end

	for _, entity in leaving do
		local data = entityData[entity]
		if data then
			Memberships.exit(observerId, entity, data)
		end
	end
end

function Memberships.leaveZone(zoneId: number)
	if not zoneOccupants[zoneId] then
		return
	end

	local observerIds = {}
	for observerId in observerTrackingEntities do
		table.insert(observerIds, observerId)
	end
	for _, observerId in observerIds do
		Memberships.leaveDestroyedZone(observerId, zoneId)
		if not zoneOccupants[zoneId] then
			break
		end
	end

	zoneOccupants[zoneId] = nil
end

function Memberships.groupsChanged(entity: Types.Entity, observerId: number?)
	local data = entityData[entity]
	if not data then
		return
	end

	local observerIds: { number }? = nil
	for id in data.activeObserverMemberships do
		if observerGroupTrackers[id] and (observerId == nil or id == observerId) then
			observerIds = observerIds or {}
			table.insert(observerIds :: { number }, id)
		end
	end

	if observerIds then
		for _, id in observerIds do
			runTrackers(id, entity, nil)
		end
	end
end

function Memberships.groupDestroyed(groupId: number)
	local observerIds = {}
	for id in observerGroupTrackers do
		table.insert(observerIds, id)
	end
	for _, id in observerIds do
		runTrackers(id, nil, groupId)
	end
end

function Memberships.exitUnsubscribed(entity: Types.Entity, data: Types.EntityData)
	local leaving: { number }? = nil
	for observerId in data.activeObserverMemberships do
		if not Memberships.isSubscribed(entity, observerId) then
			leaving = leaving or {}
			table.insert(leaving :: { number }, observerId)
		end
	end

	if leaving then
		for _, observerId in leaving do
			if not Memberships.isSubscribed(entity, observerId) then
				Memberships.exit(observerId, entity, data)
			end
		end
	end
end

return Memberships
