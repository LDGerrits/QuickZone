--!native
--!optimize 2
--!strict

local Types = require(script.Parent.Parent.Types)
local Entities = require(script.Parent.Entities)
local Registry = require(script.Parent.Registry)

local observers = Registry.observers

local entityData = Entities.entityData
local groups = Registry.groups

local UNCHECKED_VERSION = -1

local Routing = {}

Routing.logicVersion = 0
Routing.dirtyProfiles = {} :: { [Types.Entity]: boolean }
-- Whether dirtyProfiles may hold an entity, so the scheduler can skip looking each entity up
Routing.profilesDirty = false
Routing.dirtyTopology = {} :: { [Types.Entity]: boolean }
Routing.bucketList = {} :: { number }
Routing.buckets = {} :: { [number]: { Types.Entity } }
-- Each bucket's entity data, at the same index as the entity, so the scheduler reads it without a hash lookup
Routing.bucketData = {} :: { [number]: { Types.EntityData } }
-- Where each bucket's entities can stay without a check, at the same index as the entity, so the scheduler skips one
-- that stays there without reading its data: the scheduler's stamp when the region was armed (0 when none is), its
-- center, and its radius (a cube's half size, or minus the squared radius of a ball)
Routing.bucketRestStamps = {} :: { [number]: { number } }
Routing.bucketRestCenters = {} :: { [number]: { Vector3 } }
Routing.bucketRestRadii = {} :: { [number]: { number } }

local dirtyProfiles = Routing.dirtyProfiles
local dirtyTopology = Routing.dirtyTopology
local bucketList = Routing.bucketList
local buckets = Routing.buckets
local bucketData = Routing.bucketData
local bucketRestStamps = Routing.bucketRestStamps
local bucketRestCenters = Routing.bucketRestCenters
local bucketRestRadii = Routing.bucketRestRadii

function Routing.reroute(entity: Types.Entity)
	dirtyProfiles[entity] = true
	Routing.profilesDirty = true
	dirtyTopology[entity] = true
end

function Routing.recheck(entity: Types.Entity)
	Routing.reroute(entity)
	local data = entityData[entity]
	if data then
		data.logicVersion = UNCHECKED_VERSION
	end
end

function Routing.leaveBucket(entity: Types.Entity, data: Types.EntityData)
	local bucket = buckets[data.updateRate]
	local idx = data.bucketIndex
	if not bucket or bucket[idx] ~= entity then
		return
	end

	local rate = data.updateRate
	local dataList = bucketData[rate]
	local stamps = bucketRestStamps[rate]
	local last = #bucket
	local lastEntity = bucket[last]
	local lastData = dataList[last]
	bucket[idx] = lastEntity
	dataList[idx] = lastData
	stamps[idx] = 0
	lastData.bucketIndex = idx
	bucket[last] = nil
	dataList[last] = nil
	stamps[last] = nil
	bucketRestCenters[rate][last] = nil
	bucketRestRadii[rate][last] = nil
	data.bucketIndex = 0
end

local function processProfileChange(entity: Types.Entity, data: Types.EntityData)
	-- Its links or precision may change, and with them where it may rest
	local stamps = bucketRestStamps[data.updateRate]
	if stamps and data.bucketIndex > 0 then
		stamps[data.bucketIndex] = 0
	end

	local linkedObservers = data.linkedObservers
	if linkedObservers then
		table.clear(linkedObservers)
	else
		linkedObservers = {}
	end

	local minPrecSq = math.huge
	local maxRate = 0
	local linkCount = 0
	local soleObserver = nil

	for groupId, _ in data.groups do
		local group = groups[groupId]
		if not group then
			continue
		end

		for observerId, _ in group.subscribers do
			if not (linkedObservers :: { [number]: true })[observerId] then
				linkCount += 1
				soleObserver = observerId
			end
			(linkedObservers :: { [number]: true })[observerId] = true

			local observer = observers[observerId]
			local prec = observer.precisionSq
			local rate = observer.updateRate

			if prec < minPrecSq then
				minPrecSq = prec
			end
			if rate > maxRate then
				maxRate = rate
			end
		end
	end

	if data.updateRate ~= maxRate then
		Routing.leaveBucket(entity, data)

		if maxRate > 0 then
			if not buckets[maxRate] then
				buckets[maxRate] = {}
				bucketData[maxRate] = {}
				bucketRestStamps[maxRate] = {}
				bucketRestCenters[maxRate] = {}
				bucketRestRadii[maxRate] = {}
				table.insert(bucketList, maxRate)
				table.sort(bucketList, function(a: number, b: number)
					return a > b
				end)
			end

			local newBucket = buckets[maxRate]
			local newIdx = #newBucket + 1
			newBucket[newIdx] = entity
			bucketData[maxRate][newIdx] = data
			bucketRestStamps[maxRate][newIdx] = 0
			data.bucketIndex = newIdx
		end

		data.updateRate = maxRate
	end

	if maxRate > 0 then
		data.precisionSq = minPrecSq
		data.linkedObservers = linkedObservers
		data.soleObserver = if linkCount == 1 then soleObserver else nil
	else
		data.linkedObservers = nil
		data.soleObserver = nil
	end
end

local function processTopologyChange(data: Types.EntityData)
	local needsStatic = false
	local needsDynamic = false
	local linkedObservers = data.linkedObservers

	if linkedObservers then
		for observerId, _ in linkedObservers do
			local observer = observers[observerId]
			if not observer then
				continue
			end
			if observer.staticZoneCount > 0 then
				needsStatic = true
			end
			if observer.dynamicZoneCount > 0 then
				needsDynamic = true
			end
			if needsStatic and needsDynamic then
				break
			end
		end
	end

	data.needsStatic = needsStatic
	data.needsDynamic = needsDynamic
end

local function markMembersOf(observerId: number, alsoProfiles: boolean)
	for _, group in groups do
		if group.subscribers[observerId] then
			for _, entity in group.members do
				dirtyTopology[entity] = true
				if alsoProfiles then
					dirtyProfiles[entity] = true
					Routing.profilesDirty = true
				end
			end
		end
	end
end

function Routing.rerouteObserver(observerId: number)
	markMembersOf(observerId, true)
end

function Routing.recheckAll()
	Routing.logicVersion += 1
end

function Routing.changeZoneCount(observerId: number, isDynamic: boolean, delta: number)
	local observer = observers[observerId]
	local current = if isDynamic then observer.dynamicZoneCount else observer.staticZoneCount
	local newCount = current + delta
	if isDynamic then
		observer.dynamicZoneCount = newCount
	else
		observer.staticZoneCount = newCount
	end

	if current == 0 or newCount == 0 then
		if newCount == 0 then
			Routing.recheckAll()
		end
		markMembersOf(observerId, false)
	end
end

function Routing.forget(entity: Types.Entity, data: Types.EntityData)
	Routing.leaveBucket(entity, data)
	data.linkedObservers = nil
	data.soleObserver = nil
	dirtyProfiles[entity] = nil
	dirtyTopology[entity] = nil
end

function Routing.settle(onBucketDropped: (rate: number) -> ())
	for entity, _ in dirtyProfiles do
		dirtyProfiles[entity] = nil
		local data = entityData[entity]
		if data then
			processProfileChange(entity, data)
		end
	end
	Routing.profilesDirty = false

	for entity, _ in dirtyTopology do
		dirtyTopology[entity] = nil
		local data = entityData[entity]
		if data then
			processTopologyChange(data)
		end
	end

	for i = #bucketList, 1, -1 do
		local rate = bucketList[i]
		if #buckets[rate] == 0 then
			buckets[rate] = nil
			bucketData[rate] = nil
			bucketRestStamps[rate] = nil
			bucketRestCenters[rate] = nil
			bucketRestRadii[rate] = nil
			onBucketDropped(rate)
			table.remove(bucketList, i)
		end
	end
end

return Routing
