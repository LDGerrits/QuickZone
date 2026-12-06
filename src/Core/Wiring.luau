--!native
--!strict

-- Operations that touch several modules in a fixed order, so the API files call one function and cannot skip a step.

local Types = require(script.Parent.Parent.Types)
local Entities = require(script.Parent.Entities)
local GroupPresence = require(script.Parent.GroupPresence)
local Occupancy = require(script.Parent.Occupancy)
local Registry = require(script.Parent.Registry)
local Scheduler = require(script.Parent.Scheduler)
local ZoneShapes = require(script.Parent.ZoneShapes)
local Destroyed = require(script.Parent.Parent.Utils.Destroyed)

local observers = Registry.observers
local groups = Registry.groups
local slotObservers = Registry.slotObservers
local slotSoleObserver = Registry.slotSoleObserver
local soleLists = Registry.soleLists
local isAttached = Registry.isAttached

local Wiring = {}

local function soleListOf(observerId: number): { number }
	local list = soleLists[observerId]
	if not list then
		list = table.freeze({ observerId })
		soleLists[observerId] = list
	end
	return list
end

local function link(slot: number, observerId: number): boolean
	local attached = slotObservers[slot]
	if not attached then
		slotObservers[slot] = soleListOf(observerId)
		slotSoleObserver[slot] = observerId
		return true
	end

	if table.find(attached, observerId) then
		return false
	end
	if #attached == 1 then
		slotObservers[slot] = { attached[1], observerId }
		slotSoleObserver[slot] = nil
	else
		table.insert(attached, observerId)
	end
	return true
end

local function unlink(slot: number, observerId: number): boolean
	local attached = slotObservers[slot]
	local idx = attached and table.find(attached, observerId)
	if not attached or not idx then
		return false
	end

	local count = #attached
	if count == 1 then
		slotObservers[slot] = nil
		slotSoleObserver[slot] = nil
	elseif count == 2 then
		local remaining = if idx == 1 then attached[2] else attached[1]
		slotObservers[slot] = soleListOf(remaining)
		slotSoleObserver[slot] = remaining
	else
		attached[idx] = attached[count]
		attached[count] = nil
	end
	return true
end

local function unlinkAll(slot: number): { number }?
	local attached = slotObservers[slot]
	slotObservers[slot] = nil
	slotSoleObserver[slot] = nil
	return attached
end

local function disconnectFromGroup(observerId: number, groupId: number)
	for _, entity in table.clone(Registry.groups[groupId].members) do
		local data = Entities.entityData[entity]
		if not data then
			continue
		end

		Scheduler.recheck(entity)

		local observer = observers[observerId]
		if observer and observer.enabled and Occupancy.isSubscribed(entity, observerId) then
			continue
		end

		Occupancy.exit(observerId, entity, data)
	end
end

function Wiring.attach(slot: number, observerId: number)
	if link(slot, observerId) then
		Scheduler.changeZoneCount(observerId, ZoneShapes.isDynamic(slot), 1)
		ZoneShapes.touch(slot)
	end
end

function Wiring.detach(slot: number, observerId: number)
	if unlink(slot, observerId) then
		Scheduler.changeZoneCount(observerId, ZoneShapes.isDynamic(slot), -1)
		ZoneShapes.touch(slot)
	end
end

function Wiring.setZoneDynamic(slot: number, isDynamic: boolean)
	if ZoneShapes.isDynamic(slot) == isDynamic then
		return
	end

	ZoneShapes.setDynamic(slot, isDynamic)

	local attached = slotObservers[slot]
	if attached then
		for _, observerId in attached do
			Scheduler.changeZoneCount(observerId, not isDynamic, -1)
			Scheduler.changeZoneCount(observerId, isDynamic, 1)
		end
	end
end

function Wiring.addZone(
	zone: Types.InternalZone,
	isDynamic: boolean,
	cframe: CFrame,
	halfSize: Vector3,
	shapeType: number,
	part: BasePart?
)
	local slot = ZoneShapes.allocateSlot(zone.id)
	zone.slot = slot
	ZoneShapes.add(slot, isDynamic, cframe, halfSize, shapeType, part)
	Registry.zoneIdToZoneObj[zone.id] = zone
end

function Wiring.removeZone(zone: Types.InternalZone)
	local id = zone.id
	local slot = zone.slot

	local isDynamic = ZoneShapes.isDynamic(slot)
	for _, observerId in (unlinkAll(slot) or {}) :: { number } do
		Scheduler.changeZoneCount(observerId, isDynamic, -1)
	end
	Occupancy.leaveZone(id)

	Destroyed.fireCallbacks(zone.onDestroyCallbacks)

	Registry.zoneIdToZoneObj[id] = nil
	ZoneShapes.remove(slot)
end

function Wiring.destroyZones(zoneIds: { number }, destroy: () -> ())
	for _, id in zoneIds do
		Occupancy.setZoneDestroying(id, true)
	end
	destroy()
	for _, id in zoneIds do
		Occupancy.setZoneDestroying(id, false)
	end
end

function Wiring.subscribe(observerId: number, groupId: number)
	groups[groupId].subscribers[observerId] = true

	for _, entity in Registry.groups[groupId].members do
		Scheduler.recheck(entity)
	end

	GroupPresence.subscriptionChanged(observerId, groupId)
end

function Wiring.unsubscribe(observerId: number, groupId: number)
	local group = groups[groupId]
	if group then
		group.subscribers[observerId] = nil
	end
	disconnectFromGroup(observerId, groupId)
	GroupPresence.subscriptionChanged(observerId, groupId)
end

function Wiring.addObserver(observer: Types.InternalObserver)
	observers[observer.id] = observer
end

function Wiring.removeObserver(observer: Types.InternalObserver)
	local observerId = observer.id
	Wiring.setEnabled(observerId, false)
	Occupancy.exitObserver(observer)

	Scheduler.rerouteObserver(observerId)
	for _, group in groups do
		group.subscribers[observerId] = nil
	end

	for slot in slotObservers do
		if isAttached(slot, observerId) then
			Wiring.detach(slot, observerId)
		end
	end
	soleLists[observerId] = nil

	observers[observerId] = nil
	observer.enteredCallbacks = {}
	observer.exitedCallbacks = {}
	observer.transitionedCallbacks = {}
	observer.trackers = nil
end

function Wiring.setEnabled(observerId: number, enabled: boolean)
	local observer = observers[observerId]
	if observer.enabled == enabled then
		return
	end

	observer.enabled = enabled
	Scheduler.recheckAll()

	if not enabled then
		for groupId in table.clone(Registry.groups) do
			if Registry.subscribes(observerId, groupId) then
				disconnectFromGroup(observerId, groupId)
			end
		end
	end

	Scheduler.rerouteObserver(observerId)
end

return Wiring
