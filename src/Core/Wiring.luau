--!strict

-- Operations that touch several modules in a fixed order, so the API files call one function and cannot skip a step.

local Types = require(script.Parent.Parent.Types)
local Entities = require(script.Parent.Entities)
local GroupPresence = require(script.Parent.GroupPresence)
local Links = require(script.Parent.Links)
local Occupancy = require(script.Parent.Occupancy)
local Registry = require(script.Parent.Registry)
local Scheduler = require(script.Parent.Scheduler)
local ZoneShapes = require(script.Parent.ZoneShapes)
local Destroyed = require(script.Parent.Parent.Utils.Destroyed)

local observers = Registry.observers

local Wiring = {}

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
	if Links.attach(slot, observerId) then
		Scheduler.changeZoneCount(observerId, ZoneShapes.isDynamic(slot), 1)
		ZoneShapes.touch(slot)
	end
end

function Wiring.detach(slot: number, observerId: number)
	if Links.detach(slot, observerId) then
		Scheduler.changeZoneCount(observerId, ZoneShapes.isDynamic(slot), -1)
		ZoneShapes.touch(slot)
	end
end

function Wiring.setZoneDynamic(slot: number, isDynamic: boolean)
	if ZoneShapes.isDynamic(slot) == isDynamic then
		return
	end

	ZoneShapes.setDynamic(slot, isDynamic)

	local attached = Links.slotObservers[slot]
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
	for _, observerId in (Links.detachAll(slot) or {}) :: { number } do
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
	Links.subscribe(observerId, groupId)

	for _, entity in Registry.groups[groupId].members do
		Scheduler.recheck(entity)
	end

	GroupPresence.subscriptionChanged(observerId, groupId)
end

function Wiring.unsubscribe(observerId: number, groupId: number)
	Links.unsubscribe(observerId, groupId)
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
	Links.unsubscribeAll(observerId)

	for slot in Links.slotObservers do
		if Links.isAttached(slot, observerId) then
			Wiring.detach(slot, observerId)
		end
	end
	Links.dropSoleList(observerId)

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
			if Links.subscribes(observerId, groupId) then
				disconnectFromGroup(observerId, groupId)
			end
		end
	end

	Scheduler.rerouteObserver(observerId)
end

return Wiring
