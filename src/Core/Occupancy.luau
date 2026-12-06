--!native
--!strict

-- The zone each entity is in for each observer. Moving or leaving fires the enter, transition and exit callbacks,
-- and the group presence trackers behind observeGroup and onGroupEnter/Exit watch those events.

local Entities = require(script.Parent.Entities)
local Registry = require(script.Parent.Registry)
local ZoneShapes = require(script.Parent.ZoneShapes)
local Types = require(script.Parent.Parent.Types)
local Snapshot = require(script.Parent.Parent.Utils.Snapshot)

local entityData = Entities.entityData
local entityToReference = Entities.entityToReference
local groups = Registry.groups
local observers = Registry.observers
local isAttached = Registry.isAttached
local zoneIdToZoneObj = Registry.zoneIdToZoneObj
local zoneSlotIds = ZoneShapes.zoneSlotIds
local staleSlots = ZoneShapes.staleSlots

type CallbackList = { any }
type Tracker = Types.Tracker
export type OnPresence = (groupId: number, group: Types.Group, zone: Types.Zone, entity: Types.Entity) -> ()
local Occupancy = {}

local firing = 0
local blanked = {} :: { [CallbackList]: true }

local function withTraceback(err: any): string
	return debug.traceback(tostring(err), 2)
end

local function compact(list: CallbackList)
	local count = 0
	for _, callback in list do
		if callback then
			count += 1
			list[count] = callback
		end
	end
	for i = #list, count + 1, -1 do
		list[i] = nil
	end
end

local function compactBlanked()
	if firing == 0 and next(blanked) then
		for list in blanked do
			compact(list)
		end
		table.clear(blanked)
	end
end

function Occupancy.connect(list: CallbackList, callback: Types.ObserverCallback): () -> ()
	table.insert(list, callback)

	local connected = true
	return function()
		if not connected then
			return
		end
		connected = false
		local idx = table.find(list, callback)
		if not idx then
			return
		elseif firing > 0 then
			list[idx] = false
			blanked[list] = true
		else
			table.remove(list, idx)
		end
	end
end

local function call<A...>(callback: (A...) -> ...any, safety: boolean, ...: A...)
	if safety then
		task.spawn(callback, ...)
	else
		local ok, trace = xpcall(callback, withTraceback, ...)
		if not ok then
			task.spawn(error, trace, 0)
		end
	end
end

Occupancy.call = call

local function fire(
	callbacks: CallbackList,
	observerId: number,
	reference: any,
	zone: Types.Zone,
	entity: any,
	safety: boolean,
	zoneId: number?
)
	firing += 1

	for i = 1, #callbacks do
		local callback = callbacks[i]
		if not callback then
			continue
		end

		if i > 1 then
			local data = entityData[entity]
			local now = if data then data.activeObserverMemberships[observerId] else nil
			if now ~= zoneId then
				local observer = observers[observerId]
				if now == nil or not observer or callbacks ~= observer.enteredCallbacks then
					break
				end
				zoneId = now
				zone = zoneIdToZoneObj[now]
			end
		end

		call(callback, safety, reference, zone, entity)
	end

	firing -= 1
	compactBlanked()
end

function Occupancy.callbackDepth(): number
	return firing
end

function Occupancy.restoreCallbackDepth(depth: number)
	firing = depth
	compactBlanked()
end

Occupancy.zoneOccupants = {} :: { [number]: number }
Occupancy.zonesBeingDestroyed = {} :: { [number]: true }

local zoneOccupants = Occupancy.zoneOccupants
local zonesBeingDestroyed = Occupancy.zonesBeingDestroyed

local leafHits = {} :: { number }

local function referenceOf(entity: Types.Entity): any
	return Entities.everLinked and entityToReference[entity] or entity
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
	return Entities.isIn(entity, groupId) and Registry.subscribes(observerId, groupId)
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

local function addTracker(observer: Types.InternalObserver, track: Tracker)
	local updated = if observer.trackers then table.clone(observer.trackers) else {}
	table.insert(updated, track)
	observer.trackers = updated
end

local function removeTracker(observer: Types.InternalObserver, track: Tracker)
	local current = observer.trackers
	local idx = current and table.find(current, track)
	if idx then
		local remaining = table.clone(current :: { Tracker })
		table.remove(remaining, idx)
		observer.trackers = if #remaining > 0 then remaining else nil
	end
end

local function trackersOf(observerId: number): { Tracker }?
	local observer = observers[observerId]
	return observer and observer.trackers
end

local function runTrackers(observerId: number, entity: Types.Entity?, destroyedGroupId: number?)
	local trackers = trackersOf(observerId)
	if trackers then
		for _, track in trackers do
			track(entity, destroyedGroupId)
		end
	end
end

function Occupancy.groupsChanged(entity: Types.Entity)
	local data = entityData[entity]
	if not data then
		return
	end

	local observerIds: { number }? = nil
	for id in data.activeObserverMemberships do
		if trackersOf(id) then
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

function Occupancy.trackGroupPresence(
	observer: Types.InternalObserver,
	onArrive: OnPresence,
	onLeave: OnPresence
): () -> ()
	local observerId = observer.id
	local present = {} :: { [number]: { [Types.Entity]: true } }
	local counted = {} :: { [Types.Entity]: { [number]: true } }
	local lastZones = {} :: { [Types.Entity]: Types.Zone }
	local disconnected = false

	local function counts(entity: Types.Entity, groupId: number): boolean
		local data = entityData[entity]
		return data ~= nil
			and data.activeObserverMemberships[observerId] ~= nil
			and Occupancy.bringsIn(groupId, entity, observerId)
	end

	local function reconcile(entity: Types.Entity, exitZone: Types.Zone?)
		local data = entityData[entity]
		local zoneId = data and data.activeObserverMemberships[observerId]
		local current = if zoneId then zoneIdToZoneObj[zoneId] else exitZone
		if current and counted[entity] then
			lastZones[entity] = current
		end

		local leaving: { number }? = nil
		local arriving: { number }? = nil
		local have = counted[entity]
		if have then
			for groupId in have do
				if not counts(entity, groupId) then
					leaving = leaving or {}
					table.insert(leaving :: { number }, groupId)
				end
			end
		end
		if data then
			for groupId in data.groups do
				if not (have and have[groupId]) and counts(entity, groupId) then
					arriving = arriving or {}
					table.insert(arriving :: { number }, groupId)
				end
			end
		end

		if leaving then
			for _, groupId in leaving do
				local now = counted[entity]
				if disconnected or not (now and now[groupId]) or counts(entity, groupId) then
					continue
				end
				now[groupId] = nil
				if next(now) == nil then
					counted[entity] = nil
					lastZones[entity] = nil
				end
				local members = present[groupId]
				members[entity] = nil
				if next(members) == nil then
					present[groupId] = nil
					local group = groups[groupId]
					if group then
						onLeave(groupId, group, current :: Types.Zone, entity)
					end
				end
			end
		end

		if arriving then
			for _, groupId in arriving do
				local now = counted[entity]
				if disconnected or (now and now[groupId]) or not counts(entity, groupId) then
					continue
				end
				if not now then
					now = {}
					counted[entity] = now
					lastZones[entity] = current :: Types.Zone
				end
				(now :: { [number]: true })[groupId] = true
				local members = present[groupId]
				if members then
					members[entity] = true
				else
					present[groupId] = { [entity] = true }
					onArrive(groupId, groups[groupId], current :: Types.Zone, entity)
				end
			end
		end
	end

	local function onEvent(_, zone: Types.Zone, entity: Types.Entity)
		if not disconnected then
			reconcile(entity, zone)
		end
	end
	local disconnectEnter = Occupancy.connect(observer.enteredCallbacks, onEvent)
	local disconnectTransition = Occupancy.connect(observer.transitionedCallbacks, onEvent)
	local disconnectExit = Occupancy.connect(observer.exitedCallbacks, onEvent)

	local function dropGroup(groupId: number)
		local members = present[groupId]
		if not members then
			return
		end
		present[groupId] = nil
		local last: Types.Entity?, zone: Types.Zone?
		for entity in members do
			last = entity
			zone = lastZones[entity]
			local have = counted[entity]
			if have then
				have[groupId] = nil
				if next(have) == nil then
					counted[entity] = nil
					lastZones[entity] = nil
				end
			end
		end
		local group = groups[groupId]
		if group then
			onLeave(groupId, group, zone :: Types.Zone, last :: Types.Entity)
		end
	end

	local function track(entity: Types.Entity?, destroyedGroupId: number?)
		if disconnected then
			return
		elseif destroyedGroupId then
			dropGroup(destroyedGroupId)
		else
			reconcile(entity :: Types.Entity, nil)
		end
	end
	addTracker(observer, track)

	local inside = {}
	for entity in observer.tracked do
		table.insert(inside, entity)
	end
	for _, entity in inside do
		reconcile(entity, nil)
	end

	return function()
		disconnected = true
		disconnectEnter()
		disconnectTransition()
		disconnectExit()
		removeTracker(observer, track)
	end
end

function Occupancy.subscriptionChanged(observerId: number, groupId: number)
	local group = groups[groupId]
	if group and trackersOf(observerId) then
		for _, entity in table.clone(group.members) do
			local data = entityData[entity]
			if data and data.activeObserverMemberships[observerId] then
				runTrackers(observerId, entity, nil)
			end
		end
	end
end

function Occupancy.groupDestroyed(groupId: number)
	for id in Snapshot.keys(observers) do
		runTrackers(id, nil, groupId)
	end
end

return Occupancy
