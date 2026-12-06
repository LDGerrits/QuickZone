--!native
--!strict

-- Decides which observers watch each entity and how often it is checked, and runs the update tick that checks them.

local RunService = game:GetService('RunService')

local Config = require(script.Parent.Parent.Config)
local Types = require(script.Parent.Parent.Types)
local Callbacks = require(script.Parent.Callbacks)
local Entities = require(script.Parent.Entities)
local LinearBVH = require(script.Parent.Parent.Utils.LinearBVH)
local Log = require(script.Parent.Parent.Utils.Log)
local Links = require(script.Parent.Links)
local Occupancy = require(script.Parent.Occupancy)
local Registry = require(script.Parent.Registry)
local ZoneChanges = require(script.Parent.Parent.Utils.ZoneChanges)
local ZoneShapes = require(script.Parent.ZoneShapes)

local queryPoint = LinearBVH.queryPoint
local touches = ZoneChanges.touches
local touchesBox = ZoneChanges.touchesBox
local clearRadiusAt = ZoneShapes.clearRadius
local containsPoint = ZoneShapes.containsPoint
local moveMembership = Occupancy.move
local exitMembership = Occupancy.exit
local isSubscribed = Occupancy.isSubscribed

local treeExact = ZoneShapes.treeExact
local containsPointFast = ZoneShapes.containsPointFast
local firstLeaf = LinearBVH.firstLeaf
local zoneIdToZoneObj = Registry.zoneIdToZoneObj
local zoneSlotIds = ZoneShapes.zoneSlotIds
local slotObservers = Links.slotObservers
local slotSoleObserver = Links.slotSoleObserver
local isAttachedTo = Links.isAttached
local autoSyncZones = Registry.autoSyncZones

local observers = Registry.observers

local entityData = Entities.entityData
local groups = Registry.groups
local UNCHECKED_VERSION = Config.UNCHECKED_VERSION

local dirtyProfiles = {} :: { [Types.Entity]: boolean }
local dirtyTopology = {} :: { [Types.Entity]: boolean }
local profilesDirty = false
local currentLogicVersion = 0

local staticTree = ZoneShapes.staticTree
local recentTree = ZoneShapes.recentTree
local dynamicTree = ZoneShapes.dynamicTree
local staticChanges = ZoneShapes.staticChanges
local dynamicChanges = ZoneShapes.dynamicChanges

local ctx_hits = table.create(64) :: { number }
local ctx_cCount: number = 0
local ctx_highestWin: number
local ctx_candidatePriority = table.create(16) :: { [number]: number }
local ctx_candidateIndex = table.create(16) :: { [number]: number }
local ctx_candidateList = table.create(16) :: { [number]: number }
local ctx_linkedObservers: { [number]: true }
local ctx_currentMemberships: { [number]: number }
local ctx_checkingRate: number? = nil
local ctx_checkingIndex = 0
local ctx_checkingData: Types.EntityData? = nil

local frameBudgetSeconds = Config.Scheduler.frameBudgetSeconds
local autoSyncRate = Config.Scheduler.autoSyncRate
local autoSyncTimer = 0
local autoUpdateConnection: RBXScriptConnection?

local bucketList = {} :: { number }
local buckets = {} :: { [number]: { Types.Entity } }
local bucketData = {} :: { [number]: { Types.EntityData } }
local bucketRestStamps = {} :: { [number]: { number } }
local bucketRestCenters = {} :: { [number]: { Vector3 } }
local bucketRestRadii = {} :: { [number]: { number } }
local restCount = 0
local staticStamp, fullStamp = -1, -1
local stampedLogic, stampedStatic, stampedDynamic = -2, -2, -2
local nextBucketIndex = 1
local bucketLastProcessedIndex = {} :: { [number]: number }
local bucketCredit = {} :: { [number]: number }
local BUDGET_CHECK = 32
local NOWHERE = Vector3.new(0 / 0, 0 / 0, 0 / 0)

local MAX_CLEAR_RADIUS = 32
local CLEAR_AFTER_MOVE = 8

local STRAT_POS = Config.Strategy.POS
local STRAT_PRIM = Config.Strategy.PRIM
local STRAT_WORLD = Config.Strategy.WORLD
local STRAT_CFRAME = Config.Strategy.CFRAME
local STRAT_TRANSFORM = Config.Strategy.TRANSFORM
local STRAT_PIVOT = Config.Strategy.PIVOT

local Scheduler = {}

Scheduler.dirtyProfiles = dirtyProfiles
Scheduler.dirtyTopology = dirtyTopology
Scheduler.bucketList = bucketList
Scheduler.buckets = buckets

local function reroute(entity: Types.Entity)
	dirtyProfiles[entity] = true
	profilesDirty = true
	dirtyTopology[entity] = true
end

local function forceCheck(data: Types.EntityData)
	data.logicVersion = UNCHECKED_VERSION
	data.clearRadius = 0
end

function Scheduler.recheck(entity: Types.Entity)
	reroute(entity)
	local data = entityData[entity]
	if data then
		forceCheck(data)
	end
end

function Scheduler.leaveBucket(entity: Types.Entity, data: Types.EntityData)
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

local function openBucket(rate: number)
	buckets[rate] = {}
	bucketData[rate] = {}
	bucketRestStamps[rate] = {}
	bucketRestCenters[rate] = {}
	bucketRestRadii[rate] = {}
	table.insert(bucketList, rate)
	table.sort(bucketList, function(a: number, b: number)
		return a > b
	end)
end

local function closeBucket(rate: number)
	bucketLastProcessedIndex[rate] = nil
	bucketCredit[rate] = nil
	buckets[rate] = nil
	bucketData[rate] = nil
	bucketRestStamps[rate] = nil
	bucketRestCenters[rate] = nil
	bucketRestRadii[rate] = nil
end

local function disarmRest(data: Types.EntityData)
	local stamps = bucketRestStamps[data.updateRate]
	if stamps and data.bucketIndex > 0 then
		stamps[data.bucketIndex] = 0
	end
end

local function processProfileChange(entity: Types.Entity, data: Types.EntityData)
	disarmRest(data)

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
		Scheduler.leaveBucket(entity, data)

		if maxRate > 0 then
			if not buckets[maxRate] then
				openBucket(maxRate)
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
	disarmRest(data)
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
					profilesDirty = true
				end
			end
		end
	end
end

function Scheduler.rerouteObserver(observerId: number)
	markMembersOf(observerId, true)
end

function Scheduler.recheckAll()
	currentLogicVersion += 1
end

function Scheduler.changeZoneCount(observerId: number, isDynamic: boolean, delta: number)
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
			Scheduler.recheckAll()
		end
		markMembersOf(observerId, false)
	end
end

function Scheduler.forget(entity: Types.Entity, data: Types.EntityData)
	Scheduler.leaveBucket(entity, data)
	data.linkedObservers = nil
	data.soleObserver = nil
	dirtyProfiles[entity] = nil
	dirtyTopology[entity] = nil
end

local function settle()
	for entity, _ in dirtyProfiles do
		dirtyProfiles[entity] = nil
		local data = entityData[entity]
		if data then
			processProfileChange(entity, data)
		end
	end
	profilesDirty = false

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
			closeBucket(rate)
			table.remove(bucketList, i)
		end
	end
end

local function processObserverHit(observerId: number, zoneId: number)
	if not ctx_linkedObservers[observerId] then
		return
	end
	local observer = observers[observerId]
	if not observer or not observer.enabled then
		return
	end

	if ctx_candidatePriority[observerId] == nil then
		local priority = observer.priority
		ctx_cCount += 1
		ctx_candidateList[ctx_cCount] = observerId
		ctx_candidateIndex[observerId] = zoneId
		ctx_candidatePriority[observerId] = priority

		if priority > ctx_highestWin then
			ctx_highestWin = priority
		end
	elseif ctx_currentMemberships[observerId] == zoneId then
		ctx_candidateIndex[observerId] = zoneId
	end
end

local function processZoneHit(slot: number)
	local attached = slotObservers[slot]
	if not attached then
		return
	end

	local zoneId = zoneSlotIds[slot]
	for _, observerId in attached do
		processObserverHit(observerId, zoneId)
	end
end

local function queryTree(tree: Types.Tree, position: Vector3)
	local hitCount = queryPoint(tree, position, ctx_hits, 0)
	for i = 1, hitCount do
		local slot = ctx_hits[i]
		local observerId = slotSoleObserver[slot]

		if observerId then
			if ctx_candidatePriority[observerId] ~= nil then
				if ctx_currentMemberships[observerId] ~= zoneSlotIds[slot] then
					continue
				end
			elseif not ctx_linkedObservers[observerId] then
				continue
			end

			if treeExact[slot] or containsPoint(slot, position) then
				processObserverHit(observerId, zoneSlotIds[slot])
			end
		elseif treeExact[slot] or containsPoint(slot, position) then
			processZoneHit(slot)
		end
	end
end

local ctx_soleObserverId = 0

local function acceptsSoleHit(slot: number, position: Vector3): boolean
	return isAttachedTo(slot, ctx_soleObserverId) and (treeExact[slot] or containsPoint(slot, position))
end

local function stillHolds(zoneId: number, observerId: number, position: Vector3): boolean
	local zone = zoneIdToZoneObj[zoneId]
	if not zone then
		return false
	end
	local slot = zone.slot
	return zoneSlotIds[slot] == zoneId and isAttachedTo(slot, observerId) and containsPointFast(slot, position)
end

local function changedNearby(
	changes: typeof(staticChanges),
	since: number,
	current: number,
	data: Types.EntityData,
	position: Vector3,
	lastPosition: Vector3,
	inClear: boolean
): boolean
	if inClear then
		local center: Vector3, extent: Vector3 = data.clearCenter, (vector.one :: any) * data.clearRadius
		return touchesBox(changes, since, current, center - extent, center + extent)
	end
	return touches(changes, since, current, position, lastPosition)
end

local function runTick(dt: number)
	local start = os.clock()

	settle()

	if autoSyncRate > 0 then
		local syncInterval = 1 / autoSyncRate
		autoSyncTimer += dt

		if autoSyncTimer >= syncInterval then
			local rest = autoSyncTimer - syncInterval
			autoSyncTimer = if rest < syncInterval then rest else 0

			for slot, zone in autoSyncZones do
				local reference = zone.reference
				if reference then
					ZoneShapes.setCFrame(
						slot,
						if reference:IsA('Attachment') then reference.WorldCFrame else reference.CFrame
					)
				end
			end
		end
	end

	ZoneShapes.rebuildTrees()

	local numBuckets = #bucketList
	if numBuckets == 0 then
		return
	end

	if nextBucketIndex > numBuckets then
		nextBucketIndex = 1
	end

	local dynamicVersion = ZoneShapes.dynamicVersion
	local staticVersion = ZoneShapes.staticVersion
	local logicVersion = currentLogicVersion
	local staticArm, fullArm = staticStamp, fullStamp
	local staticChanged = logicVersion ~= stampedLogic or staticVersion ~= stampedStatic
	if staticChanged or dynamicVersion ~= stampedDynamic then
		restCount += 1
		fullStamp = restCount
		fullArm = 0
		if staticChanged then
			restCount += 1
			staticStamp = restCount
			staticArm = 0
		end
		stampedLogic, stampedStatic, stampedDynamic = logicVersion, staticVersion, dynamicVersion
	end

	if dt > 0 then
		for _, rate in bucketList do
			local totalEntities = #buckets[rate]
			if totalEntities > 0 then
				local credit = (bucketCredit[rate] or 1) + totalEntities * rate * dt
				bucketCredit[rate] = math.min(credit, totalEntities * 2)
			end
		end
	end

	for _ = 1, numBuckets do
		local rate = bucketList[nextBucketIndex]
		nextBucketIndex = (nextBucketIndex % numBuckets) + 1

		local list = buckets[rate]
		local dataList = bucketData[rate]
		local restStamps = bucketRestStamps[rate]
		local restCenters = bucketRestCenters[rate]
		local restRadii = bucketRestRadii[rate]
		local totalEntities = #list
		if totalEntities == 0 then
			continue
		end

		local workQuota = 1
		if dt > 0 then
			local credit = bucketCredit[rate]
			workQuota = if credit >= totalEntities then totalEntities else math.floor(credit)
			local rest = credit - workQuota
			bucketCredit[rate] = if rest < totalEntities then rest else 0
		end

		local processed = 0
		local idx = bucketLastProcessedIndex[rate] or 1
		if idx > totalEntities then
			idx = 1
		end

		local budgetCheckCountdown = BUDGET_CHECK
		ctx_checkingRate = rate

		while processed < workQuota do
			ctx_checkingIndex = idx
			local entity: any = list[idx]
			local position = nil
			local standing = false
			local stamp = restStamps[idx]
			if stamp == staticStamp or stamp == fullStamp then
				position = (entity :: BasePart).Position
				if position then
					local radius = restRadii[idx]
					local offset = position - restCenters[idx]
					if radius > 0 then
						local distance: Vector3 = vector.abs(offset :: any) :: any
						standing = distance.X < radius and distance.Y < radius and distance.Z < radius
					else
						standing = vector.dot(offset :: any, offset :: any) < -radius
					end
				end
				if not standing then
					restStamps[idx] = 0
				end
			end

			if not standing then
				local data = dataList[idx]

				local strategy = data.strategy
				if strategy == STRAT_POS then
					if not position then
						position = (entity :: BasePart).Position
					end
				elseif strategy == STRAT_WORLD then
					position = (entity :: Attachment).WorldPosition
				elseif strategy == STRAT_CFRAME then
					local cframe = (entity :: BasePart).CFrame
					position = cframe and cframe.Position
				elseif strategy == STRAT_TRANSFORM then
					local transform = (entity :: any).Transform
					position = transform and transform.Position
				elseif strategy == STRAT_PRIM then
					local prim = (entity :: Model).PrimaryPart
					position = prim and prim.Position or (entity :: Model):GetPivot().Position
				elseif strategy == STRAT_PIVOT then
					position = (entity :: any):GetPivot().Position
				end
				if not position then
					position = NOWHERE
				end

				local needsStatic = data.needsStatic
				local needsDynamic = data.needsDynamic

				local lastPosition = data.lastPosition
				local shouldCheck = data.logicVersion ~= logicVersion
				local inClear = false

				if not shouldCheck then
					local clearRadius = data.clearRadius
					if clearRadius > 0 then
						local offset: Vector3 = vector.abs((position - data.clearCenter) :: any) :: any
						if offset.X < clearRadius and offset.Y < clearRadius and offset.Z < clearRadius then
							inClear = true
						else
							data.clearRadius = 0
						end
					end

					if not inClear then
						local dx = position.X - lastPosition.X
						local dy = position.Y - lastPosition.Y
						local dz = position.Z - lastPosition.Z

						local distanceSq = dx * dx + dy * dy + dz * dz
						shouldCheck = distanceSq >= data.precisionSq or distanceSq ~= distanceSq
					end
				end

				if not shouldCheck and needsDynamic and data.dynamicVersion ~= dynamicVersion then
					shouldCheck = changedNearby(
						dynamicChanges,
						data.dynamicVersion,
						dynamicVersion,
						data,
						position,
						lastPosition,
						inClear
					)
					if not shouldCheck then
						data.dynamicVersion = dynamicVersion
					end
				end

				if not shouldCheck and needsStatic and data.staticVersion ~= staticVersion then
					shouldCheck = changedNearby(
						staticChanges,
						data.staticVersion,
						staticVersion,
						data,
						position,
						lastPosition,
						inClear
					)
					if not shouldCheck then
						data.staticVersion = staticVersion
					end
				end

				if shouldCheck and profilesDirty and dirtyProfiles[entity] then
					forceCheck(data)
					shouldCheck = false
				elseif not shouldCheck then
					local arm = if strategy ~= STRAT_POS then 0 elseif needsDynamic then fullArm else staticArm
					if inClear then
						data.lastPosition = position
						if arm > 0 then
							restStamps[idx] = arm
							restCenters[idx] = data.clearCenter
							restRadii[idx] = data.clearRadius
						end
					elseif arm > 0 and data.precisionSq > 0 then
						restStamps[idx] = arm
						restCenters[idx] = lastPosition
						restRadii[idx] = -data.precisionSq
					end
				end

				if shouldCheck then
					local moved: Vector3 = vector.abs((position - lastPosition) :: any) :: any
					data.lastPosition = position
					data.dynamicVersion = dynamicVersion
					data.logicVersion = logicVersion
					data.staticVersion = staticVersion
					ctx_checkingData = data

					local current = data.activeObserverMemberships
					local soleObserverId = data.soleObserver

					if soleObserverId then
						local observer = observers[soleObserverId]
						local currentZoneId = current[soleObserverId]
						local zoneIdx = nil
						if observer and observer.enabled then
							if currentZoneId and stillHolds(currentZoneId, soleObserverId, position) then
								zoneIdx = currentZoneId
							else
								ctx_soleObserverId = soleObserverId
								local slot = if needsDynamic
									then firstLeaf(dynamicTree, position, acceptsSoleHit)
									else nil
								if not slot and needsStatic then
									slot = firstLeaf(staticTree, position, acceptsSoleHit)
									if not slot and recentTree.count > 0 then
										slot = firstLeaf(recentTree, position, acceptsSoleHit)
									end
								end
								if slot then
									zoneIdx = zoneSlotIds[slot]
								end
							end
						end

						if zoneIdx == nil then
							if currentZoneId then
								exitMembership(soleObserverId, entity, data)
							end
						elseif zoneIdx ~= currentZoneId then
							if zoneIdToZoneObj[zoneIdx] then
								moveMembership(soleObserverId, entity, data, zoneIdx)
							end
						end
					else
						ctx_linkedObservers = data.linkedObservers :: { [number]: true }
						ctx_currentMemberships = current

						ctx_cCount = 0
						ctx_highestWin = -math.huge

						if needsDynamic then
							queryTree(dynamicTree, position)
						end

						if needsStatic then
							queryTree(staticTree, position)
							if recentTree.count > 0 then
								queryTree(recentTree, position)
							end
						end

						for observerId in current do
							local newPri = ctx_candidatePriority[observerId]
							if newPri and newPri >= ctx_highestWin then
								continue
							end

							exitMembership(observerId, entity, data)
						end

						for i = 1, ctx_cCount do
							local observerId = ctx_candidateList[i]
							local priority = ctx_candidatePriority[observerId]
							local zoneIdx = ctx_candidateIndex[observerId]

							ctx_candidatePriority[observerId] = nil
							ctx_candidateIndex[observerId] = nil
							ctx_candidateList[i] = nil

							local observer = observers[observerId]
							if not observer then
								continue
							end

							if priority < ctx_highestWin then
								continue
							end

							local currentZoneId = current[observerId]
							if currentZoneId == zoneIdx then
								continue
							end

							local zone = zoneIdToZoneObj[zoneIdx]
							if data.dropped or not zone then
								continue
							end

							if
								not observer.enabled
								or not isAttachedTo(zone.slot, observerId)
								or (profilesDirty and dirtyProfiles[entity] and not isSubscribed(entity, observerId))
							then
								forceCheck(data)
								continue
							end

							moveMembership(observerId, entity, data, zoneIdx)
						end
					end
					if profilesDirty and dirtyProfiles[entity] then
						forceCheck(data)
					elseif
						moved.X < CLEAR_AFTER_MOVE
						and moved.Y < CLEAR_AFTER_MOVE
						and moved.Z < CLEAR_AFTER_MOVE
						and not (needsDynamic and ZoneShapes.dynamicChurn)
					then
						data.clearRadius = clearRadiusAt(position, MAX_CLEAR_RADIUS, needsStatic, needsDynamic)
						data.clearCenter = position
					else
						data.clearRadius = 0
					end
				end
			end

			if list[idx] == entity then
				idx += 1
			end
			totalEntities = #list
			if totalEntities == 0 then
				break
			end
			if idx > totalEntities then
				idx = 1
			end
			processed += 1

			budgetCheckCountdown -= 1
			if budgetCheckCountdown == 0 then
				budgetCheckCountdown = BUDGET_CHECK
				if (os.clock() - start) > frameBudgetSeconds then
					break
				end
			end
		end

		bucketLastProcessedIndex[rate] = idx
		ctx_checkingRate = nil

		if (os.clock() - start) > frameBudgetSeconds then
			break
		end
	end
end

local function recoverFromError()
	ctx_cCount = 0
	table.clear(ctx_candidateList)
	table.clear(ctx_candidatePriority)
	table.clear(ctx_candidateIndex)

	if ctx_checkingRate then
		bucketLastProcessedIndex[ctx_checkingRate] = ctx_checkingIndex + 1
		ctx_checkingRate = nil
	end
	if ctx_checkingData then
		forceCheck(ctx_checkingData)
		ctx_checkingData = nil
	end
end

local tickThread: thread? = nil
local tickCallbackDepth = 0
local warnedYield = false

function Scheduler.update(dt: number?)
	if tickThread and coroutine.status(tickThread) == 'dead' then
		tickThread = nil
		warnedYield = false
		recoverFromError()
		Callbacks.restoreDepth(tickCallbackDepth)
	end

	if tickThread then
		if not warnedYield and coroutine.status(tickThread) == 'suspended' then
			warnedYield = true
			Log.warn(
				'An unsafe callback (safety = false) yielded, so QuickZone waits for it to resume before it '
					.. 'updates again. Unsafe callbacks must not yield.',
				nil
			)
		end
		return
	end

	local step = if type(dt) == 'number' and dt >= 0 then dt else 0

	tickThread = coroutine.running()
	tickCallbackDepth = Callbacks.depth()
	-- Cast, as xpcall's type gives the handler's result no place in its returns
	local ok, trace = xpcall(runTick :: any, debug.traceback :: any, step)
	tickThread = nil
	warnedYield = false
	if not ok then
		recoverFromError()
		error(trace, 0)
	end
end

function Scheduler.setEnabled(enabled: boolean)
	if enabled and not autoUpdateConnection then
		autoUpdateConnection = RunService.PostSimulation:Connect(Scheduler.update)
	elseif not enabled and autoUpdateConnection then
		autoUpdateConnection:Disconnect()
		autoUpdateConnection = nil
	end
end

function Scheduler.checkAutoSyncRate(hz: any)
	if type(hz) ~= 'number' or hz ~= hz then
		Log.fatal('autoSyncRate must be a number, got %s. Use 0 to stop auto-syncing.', nil, tostring(hz))
	end
end

function Scheduler.setAutoSyncRate(hz: number)
	Scheduler.checkAutoSyncRate(hz)
	autoSyncRate = if hz > 0 then hz else 0
end

function Scheduler.checkFrameBudget(n: any)
	if type(n) ~= 'number' or not (n > 0) then
		Log.fatal('frameBudget must be greater than 0.', nil)
	end
end

function Scheduler.setFrameBudget(n: number)
	Scheduler.checkFrameBudget(n)
	frameBudgetSeconds = n
end

Scheduler.setEnabled(Config.Scheduler.enabled)

return Scheduler
