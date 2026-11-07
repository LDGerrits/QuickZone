--!native
--!optimize 2
--!strict

local RunService = game:GetService('RunService')

local Config = require(script.Parent.Parent.Config)
local Types = require(script.Parent.Parent.Types)
local Callbacks = require(script.Parent.Callbacks)
local LinearBVH = require(script.Parent.Parent.Utils.LinearBVH)
local Log = require(script.Parent.Parent.Utils.Log)
local Memberships = require(script.Parent.Memberships)
local State = require(script.Parent.State)
local ZoneShapes = require(script.Parent.ZoneShapes)
local ZoneChanges = require(script.Parent.ZoneChanges)

local queryPoint = LinearBVH.queryPoint
local touches = ZoneChanges.touches
local containsPoint = ZoneShapes.containsPoint
local fireCallback = Callbacks.fire
local moveMembership = Memberships.move
local exitMembership = Memberships.exit
local isSubscribed = Memberships.isSubscribed

local staticSlots = State.staticSlots
local dynamicSlots = State.dynamicSlots
local shapeBoundsMin = State.shapeBoundsMin
local shapeBoundsMax = State.shapeBoundsMax
local shapePositions = State.shapePositions
local treeExact = State.treeExact
local zoneIdToZoneObj = State.zoneIdToZoneObj
local zoneSlotIds = State.zoneSlotIds
local zoneAttachedObservers = State.zoneAttachedObservers
local zoneSoleObserver = State.zoneSoleObserver
local autoSyncZones = State.autoSyncZones

local observerPriorityMap = State.observerPriorityMap
local observerTrackingEntities = State.observerTrackingEntities
local observerEnteredCallbacks = State.observerEnteredCallbacks
local observerTransitionedCallbacks = State.observerTransitionedCallbacks
local observerEnabled = State.observerEnabled
local observerSafety = State.observerSafety
local observerPrecisionSq = State.observerPrecisionSq
local observerUpdateRate = State.observerUpdateRate
local observerStaticCount = State.observerStaticCount
local observerDynamicCount = State.observerDynamicCount

local entityToReference = State.entityToReference
local entityData = State.entityData
local entityToObservers = State.entityToObservers
local entityToGroups = State.entityToGroups
local groupToObservers = State.groupToObservers
local dirtyProfiles = State.dirtyProfiles
local dirtyTopology = State.dirtyTopology

local staticTree = State.staticTree
local dynamicTree = State.dynamicTree
local staticChanges = State.staticChanges
local dynamicChanges = State.dynamicChanges

local ctx_hits = table.create(64) :: { number }
local ctx_cCount: number = 0
local ctx_highestWin: number
local ctx_candidatePriority = table.create(16) :: { [number]: number }
local ctx_candidateIndex = table.create(16) :: { [number]: number }
local ctx_candidateList = table.create(16) :: { [number]: number }
local ctx_linkedObservers: { [number]: boolean }
local ctx_currentMemberships: { [number]: number }
local ctx_rate: number? = nil
local ctx_index = 0

local frameBudget = Config.Scheduler.frameBudget
local autoSyncRate = Config.Scheduler.autoSyncRate
local autoSyncTimer = 0
local autoUpdateConnection: RBXScriptConnection?

local bucketList = State.bucketList
local buckets = State.buckets
local nextBucketIndex = 1
local bucketLastProcessedIndex = {} :: { [number]: number }
local BUDGET_CHECK = 32
local NOWHERE = Vector3.new(0 / 0, 0 / 0, 0 / 0)

local STRAT_POS = Config.Strategy.POS
local STRAT_PRIM = Config.Strategy.PRIM
local STRAT_WORLD = Config.Strategy.WORLD
local STRAT_CFRAME = Config.Strategy.CFRAME
local STRAT_TRANSFORM = Config.Strategy.TRANSFORM
local STRAT_PIVOT = Config.Strategy.PIVOT

local Scheduler = {}

function Scheduler.reroute(entity: Types.Entity)
	dirtyProfiles[entity] = true
	dirtyTopology[entity] = true
end

function Scheduler.recheck(entity: Types.Entity)
	Scheduler.reroute(entity)
	local data = entityData[entity]
	if data then
		data.logicVersion = -1
	end
end

function Scheduler.leaveBucket(entity: Types.Entity, data: Types.EntityData)
	local bucket = buckets[data.updateRate]
	local idx = data.bucketIndex
	if not bucket or bucket[idx] ~= entity then
		return
	end

	local last = #bucket
	local lastEntity = bucket[last]
	bucket[idx] = lastEntity
	entityData[lastEntity].bucketIndex = idx
	bucket[last] = nil
	data.bucketIndex = 0
end

local function processProfileChange(entity: Types.Entity)
	local groups = entityToGroups[entity]
	if not groups then
		return
	end

	local linkedObservers = entityToObservers[entity]
	if linkedObservers then
		table.clear(linkedObservers)
	else
		linkedObservers = {}
	end

	local minPrecSq = math.huge
	local maxRate = 0

	for groupId, _ in groups do
		local observers = groupToObservers[groupId]
		if not observers then
			continue
		end

		for observerId, _ in observers do
			linkedObservers[observerId] = true

			local prec = observerPrecisionSq[observerId]
			local rate = observerUpdateRate[observerId]

			if prec < minPrecSq then
				minPrecSq = prec
			end
			if rate > maxRate then
				maxRate = rate
			end
		end
	end

	local data = entityData[entity]

	if data.updateRate ~= maxRate then
		Scheduler.leaveBucket(entity, data)

		if maxRate > 0 then
			if not buckets[maxRate] then
				buckets[maxRate] = {}
				table.insert(bucketList, maxRate)
				table.sort(bucketList, function(a: number, b: number)
					return a > b
				end)
			end

			local newBucket = buckets[maxRate]
			local newIdx = #newBucket + 1
			newBucket[newIdx] = entity
			data.bucketIndex = newIdx
		end

		data.updateRate = maxRate
	end

	if maxRate > 0 then
		data.precisionSq = minPrecSq
		entityToObservers[entity] = linkedObservers
	else
		entityToObservers[entity] = nil
	end
end

local function processTopologyChange(entity: Types.Entity)
	local data = entityData[entity]
	if not data then
		return
	end

	local needsStatic = false
	local needsDynamic = false
	local linkedObservers = entityToObservers[entity]

	if linkedObservers then
		for observerId, _ in linkedObservers do
			if (observerStaticCount[observerId] or 0) > 0 then
				needsStatic = true
			end
			if (observerDynamicCount[observerId] or 0) > 0 then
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

local function processObserverHit(observerId: number, zoneId: number)
	if not ctx_linkedObservers[observerId] or observerEnabled[observerId] == false then
		return
	end

	local currentPriority = ctx_candidatePriority[observerId]
	local priority = observerPriorityMap[observerId] or 0

	if not currentPriority then
		ctx_cCount += 1
		ctx_candidateList[ctx_cCount] = observerId
		ctx_candidateIndex[observerId] = zoneId
		ctx_candidatePriority[observerId] = priority

		if priority > ctx_highestWin then
			ctx_highestWin = priority
		end
	elseif priority > currentPriority then
		ctx_candidateIndex[observerId] = zoneId
		ctx_candidatePriority[observerId] = priority

		if priority > ctx_highestWin then
			ctx_highestWin = priority
		end
	elseif priority == currentPriority and ctx_currentMemberships[observerId] == zoneId then
		ctx_candidateIndex[observerId] = zoneId
	end
end

local function processZoneHit(slot: number)
	local observers = zoneAttachedObservers[slot]
	if not observers then
		return
	end

	local zoneId = zoneSlotIds[slot]
	for _, observerId in observers do
		processObserverHit(observerId, zoneId)
	end
end

local function queryTree(tree: Types.Tree, position: Vector3)
	local hitCount = queryPoint(tree, position, ctx_hits, 0)
	for i = 1, hitCount do
		local slot = ctx_hits[i]
		local observerId = zoneSoleObserver[slot]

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

local function runTick(dt: number)
	local start = os.clock()

	for entity, _ in dirtyProfiles do
		dirtyProfiles[entity] = nil
		if entityData[entity] then
			processProfileChange(entity)
		end
	end

	for entity, _ in dirtyTopology do
		dirtyTopology[entity] = nil
		if entityData[entity] then
			processTopologyChange(entity)
		end
	end

	for i = #bucketList, 1, -1 do
		local rate = bucketList[i]
		if #buckets[rate] == 0 then
			buckets[rate] = nil
			bucketLastProcessedIndex[rate] = nil
			table.remove(bucketList, i)
		end
	end

	if autoSyncRate > 0 then
		local syncInterval = 1 / autoSyncRate
		autoSyncTimer += dt

		if autoSyncTimer >= syncInterval then
			autoSyncTimer = 0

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

	Scheduler.rebuildTrees()

	local numBuckets = #bucketList
	if numBuckets == 0 then
		return
	end

	if nextBucketIndex > numBuckets then
		nextBucketIndex = 1
	end

	local dynamicVersion = State.dynamicVersion
	local staticVersion = State.staticVersion
	local logicVersion = State.logicVersion

	for _ = 1, numBuckets do
		local rate = bucketList[nextBucketIndex]
		nextBucketIndex = (nextBucketIndex % numBuckets) + 1

		local list = buckets[rate]
		local totalEntities = #list
		if totalEntities == 0 then
			continue
		end

		local rawQuota = math.ceil(totalEntities * rate * dt)
		local workQuota = if rawQuota >= totalEntities then totalEntities elseif rawQuota >= 1 then rawQuota else 1

		local processed = 0
		local idx = bucketLastProcessedIndex[rate] or 1
		if idx > totalEntities then
			idx = 1
		end

		local budgetCheckCountdown = BUDGET_CHECK
		ctx_rate = rate

		while processed < workQuota do
			ctx_index = idx
			local entity = list[idx]
			local data = entityData[entity] :: Types.EntityData

			local position
			local strategy = data.strategy
			if strategy == STRAT_POS then
				position = (entity :: BasePart).Position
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

			if not shouldCheck then
				local dx = position.X - lastPosition.X
				local dy = position.Y - lastPosition.Y
				local dz = position.Z - lastPosition.Z

				-- A NaN position counts as moved, so the entity leaves its zone instead of keeping it forever
				shouldCheck = not ((dx * dx + dy * dy + dz * dz) < data.precisionSq)
			end

			if not shouldCheck and needsDynamic and data.dynamicVersion ~= dynamicVersion then
				shouldCheck = touches(dynamicChanges, data.dynamicVersion, dynamicVersion, position, lastPosition)
				if not shouldCheck then
					data.dynamicVersion = dynamicVersion
				end
			end

			if not shouldCheck and needsStatic and data.staticVersion ~= staticVersion then
				shouldCheck = touches(staticChanges, data.staticVersion, staticVersion, position, lastPosition)
				if not shouldCheck then
					data.staticVersion = staticVersion
				end
			end

			if shouldCheck and dirtyProfiles[entity] then
				data.logicVersion = -1
				shouldCheck = false
			end

			if shouldCheck then
				data.lastPosition = position
				data.dynamicVersion = dynamicVersion
				data.logicVersion = logicVersion
				data.staticVersion = staticVersion

				ctx_linkedObservers = entityToObservers[entity]
				ctx_currentMemberships = data.activeObserverMemberships

				ctx_cCount = 0
				ctx_highestWin = -math.huge

				if needsDynamic then
					queryTree(dynamicTree, position)
				end

				if needsStatic then
					queryTree(staticTree, position)
				end

				local current = data.activeObserverMemberships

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

					if not observerTrackingEntities[observerId] then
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
					if entityData[entity] ~= data or not zone then
						continue
					end

					local attached = zoneAttachedObservers[zone.slot]
					if
						observerEnabled[observerId] == false
						or not attached
						or not table.find(attached, observerId)
						or (dirtyProfiles[entity] and not isSubscribed(entity, observerId))
					then
						data.logicVersion = -1
						continue
					end

					moveMembership(observerId, entity, data, zoneIdx)

					local reference = entityToReference[entity] or entity
					fireCallback(
						if currentZoneId then observerTransitionedCallbacks else observerEnteredCallbacks,
						observerId,
						reference,
						zone,
						entity,
						observerSafety[observerId],
						zoneIdx
					)
				end

				if dirtyProfiles[entity] then
					data.logicVersion = -1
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
				if (os.clock() - start) > frameBudget then
					break
				end
			end
		end

		bucketLastProcessedIndex[rate] = idx
		ctx_rate = nil

		if (os.clock() - start) > frameBudget then
			break
		end
	end
end

local function recoverFromError()
	ctx_cCount = 0
	table.clear(ctx_candidateList)
	table.clear(ctx_candidatePriority)
	table.clear(ctx_candidateIndex)

	if ctx_rate then
		bucketLastProcessedIndex[ctx_rate] = ctx_index + 1
		ctx_rate = nil
	end
end

local tickThread: thread? = nil
local warnedYield = false

function Scheduler.update(dt: number?)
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
	local ok, trace = xpcall(runTick, debug.traceback, step)
	tickThread = nil
	warnedYield = false
	if not ok then
		recoverFromError()
		error(trace, 0)
	end
end

function Scheduler.setEnabled(enabled: boolean)
	if enabled then
		if not autoUpdateConnection then
			autoUpdateConnection = RunService.PostSimulation:Connect(Scheduler.update)
		end
	else
		if autoUpdateConnection then
			autoUpdateConnection:Disconnect()
			autoUpdateConnection = nil
		end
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
	frameBudget = n
end

local function updateTree(tree: Types.Tree, members: { [number]: any })
	if tree.membersChanged or not LinearBVH.refit(tree, shapeBoundsMin, shapeBoundsMax) then
		LinearBVH.build(tree, members, shapeBoundsMin, shapeBoundsMax, shapePositions)
		tree.membersChanged = false
	end
	tree.pending = false
	ZoneShapes.markBuilt(members)
end

function Scheduler.rebuildTrees()
	if dynamicTree.pending then
		updateTree(dynamicTree, dynamicSlots)
	end

	if staticTree.pending then
		updateTree(staticTree, staticSlots)
	end

	if ZoneChanges.commit(dynamicChanges, State.dynamicVersion + 1, (dynamicTree.count + 1) // 2) then
		State.dynamicVersion += 1
	end

	if ZoneChanges.commit(staticChanges, State.staticVersion + 1, (staticTree.count + 1) // 2) then
		State.staticVersion += 1
	end
end

Scheduler.setEnabled(Config.Scheduler.enabled)

return Scheduler
