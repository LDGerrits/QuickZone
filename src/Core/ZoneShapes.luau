--!native
--!strict

local Geometry = require(script.Parent.Parent.Utils.Geometry)
local LinearBVH = require(script.Parent.Parent.Utils.LinearBVH)
local ZoneChanges = require(script.Parent.ZoneChanges)
local Types = require(script.Parent.Parent.Types)

local BLOCK_SHAPE_VALUE = Geometry.BLOCK_SHAPE_VALUE
local BALL_SHAPE_VALUE = Geometry.BALL_SHAPE_VALUE
local CYLINDER_SHAPE_VALUE = Geometry.CYLINDER_SHAPE_VALUE
local EMPTY_MIN = Vector3.one * math.huge
local EMPTY_MAX = -EMPTY_MIN

local getBounds = Geometry.getBounds
local queryPoint = LinearBVH.queryPoint
local clearRadius = LinearBVH.clearRadius
local isPointInShape = Geometry.isPointInShape

local INV_SQRT3 = 1 / math.sqrt(3)
-- Kept off every clear radius, so float rounding at a zone's face can't put a point on the wrong side
local CLEAR_MARGIN = 1e-3

local ZoneShapes = {}

ZoneShapes.zoneSlotCount = 0
ZoneShapes.freeZoneSlots = {} :: { number }
ZoneShapes.zoneSlotIds = {} :: { [number]: number }
ZoneShapes.dynamicSlots = {} :: { [number]: true }
ZoneShapes.shapeFilledHalfSizes = {} :: { [number]: Vector3 }
ZoneShapes.shapeHalfSizes = {} :: { [number]: Vector3 }
ZoneShapes.shapeTypes = {} :: { [number]: number }
ZoneShapes.shapeParts = {} :: { [number]: BasePart? }
ZoneShapes.shapePositions = {} :: { [number]: Vector3 }
ZoneShapes.shapeRights = {} :: { [number]: Vector3 }
ZoneShapes.shapeUps = {} :: { [number]: Vector3 }
ZoneShapes.shapeBacks = {} :: { [number]: Vector3 }
ZoneShapes.shapeBoundsMin = {} :: { [number]: Vector3 }
ZoneShapes.shapeBoundsMax = {} :: { [number]: Vector3 }
ZoneShapes.treeExact = {} :: { [number]: boolean }
ZoneShapes.staleSlots = {} :: { [number]: boolean }
ZoneShapes.staticChanges = ZoneChanges.new()
ZoneShapes.dynamicChanges = ZoneChanges.new()
ZoneShapes.staticTree = LinearBVH.new()
ZoneShapes.recentTree = LinearBVH.new()
ZoneShapes.dynamicTree = LinearBVH.new()
ZoneShapes.staticVersion = 0
ZoneShapes.dynamicVersion = 0
ZoneShapes.dynamicChurn = false

local zoneSlotIds = ZoneShapes.zoneSlotIds
local shapeHalfSizes = ZoneShapes.shapeHalfSizes
local shapeFilledHalfSizes = ZoneShapes.shapeFilledHalfSizes
local shapeTypes = ZoneShapes.shapeTypes
local shapeParts = ZoneShapes.shapeParts
local shapePositions = ZoneShapes.shapePositions
local shapeRights = ZoneShapes.shapeRights
local shapeUps = ZoneShapes.shapeUps
local shapeBacks = ZoneShapes.shapeBacks
local shapeBoundsMin = ZoneShapes.shapeBoundsMin
local shapeBoundsMax = ZoneShapes.shapeBoundsMax
local treeExact = ZoneShapes.treeExact
local staleSlots = ZoneShapes.staleSlots
local dynamicSlots = ZoneShapes.dynamicSlots
local dynamicTree = ZoneShapes.dynamicTree
local staticTree = ZoneShapes.staticTree
local recentTree = ZoneShapes.recentTree
local staticChanges = ZoneShapes.staticChanges
local dynamicChanges = ZoneShapes.dynamicChanges
local leafBoxes: Types.LeafBoxes = {
	min = shapeBoundsMin,
	max = shapeBoundsMax,
	centers = shapePositions,
	halfSizes = shapeFilledHalfSizes,
}

-- Whether staleSlots may hold a slot. next() on a large emptied table scans every free node, so hot paths read this.
local hasStale = false

local staticCount = 0
local recentStaticSlots = {} :: { [number]: true }
local recentCount = 0
local orphanLeafSlots = {} :: { number }

local RECENT_FROM = 256
local REBUILD_SHARE = 8
local MIN_REBUILD_LIMIT = 32
local RELEASE_SCRATCH_FROM = 65536

local function isAxis(direction: Vector3): boolean
	local magnitude: Vector3 = vector.abs(direction :: any) :: any
	return magnitude == Vector3.xAxis or magnitude == Vector3.yAxis or magnitude == Vector3.zAxis
end

local function isAxisPermutation(right: Vector3, up: Vector3, back: Vector3): boolean
	return isAxis(right)
		and isAxis(up)
		and isAxis(back)
		and (vector.abs(right :: any) :: any + vector.abs(up :: any) :: any + vector.abs(back :: any) :: any)
			== Vector3.one
end

local function changesOf(isDynamic: boolean): Types.ZoneChanges
	return if isDynamic then dynamicChanges else staticChanges
end

local function requestRefit(tree: Types.Tree)
	if tree.pendingUpdate == 'none' then
		tree.pendingUpdate = 'refit'
	end
end

local function requestRebuild(tree: Types.Tree)
	tree.pendingUpdate = 'rebuild'
end

local function staticTreeCount(): number
	return staticCount - recentCount
end

local function rebuildLimit(): number
	return math.max(MIN_REBUILD_LIMIT, staticTreeCount() // REBUILD_SHARE)
end

local function addStatic(slot: number)
	local useRecent = staticTreeCount() >= RECENT_FROM
		and staticTree.pendingUpdate ~= 'rebuild'
		and recentCount < rebuildLimit()
	staticCount += 1
	if useRecent then
		recentStaticSlots[slot] = true
		recentCount += 1
		requestRebuild(recentTree)
	else
		requestRebuild(staticTree)
	end
end

local function removeStatic(slot: number): boolean
	if shapeTypes[slot] == nil or dynamicSlots[slot] then
		return false
	end
	staticCount -= 1

	if recentStaticSlots[slot] then
		recentStaticSlots[slot] = nil
		recentCount -= 1
		requestRebuild(recentTree)
		return false
	elseif staticTree.pendingUpdate == 'rebuild' then
		return false
	end

	if #orphanLeafSlots + 1 >= rebuildLimit() then
		requestRebuild(staticTree)
	end
	return true
end

local function extentsOf(halfSize: Vector3, shapeType: number): Vector3
	local extents: Vector3 = vector.max(halfSize :: any, Vector3.zero :: any) :: any
	if shapeType == BALL_SHAPE_VALUE then
		local radius = math.min(extents.X, extents.Y, extents.Z)
		return Vector3.new(radius, radius, radius)
	elseif shapeType == CYLINDER_SHAPE_VALUE then
		local radius = math.min(extents.Y, extents.Z)
		return Vector3.new(extents.X, radius, radius)
	end
	return extents
end

-- CFrame and Vector3 both hold float32 numbers, so cframeOf rebuilds the exact CFrame, scaled or skewed ones too
local function partsOf(cframe: CFrame): (Vector3, Vector3, Vector3, Vector3)
	local x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22 = cframe:GetComponents()
	return Vector3.new(x, y, z), Vector3.new(r00, r10, r20), Vector3.new(r01, r11, r21), Vector3.new(r02, r12, r22)
end

function ZoneShapes.cframeOf(slot: number): CFrame
	local p, r, u, b = shapePositions[slot], shapeRights[slot], shapeUps[slot], shapeBacks[slot]
	return CFrame.new(p.X, p.Y, p.Z, r.X, u.X, b.X, r.Y, u.Y, b.Y, r.Z, u.Z, b.Z)
end

local function rawHalfSizeOf(slot: number): Vector3
	return shapeHalfSizes[slot] or shapeFilledHalfSizes[slot]
end
ZoneShapes.rawHalfSizeOf = rawHalfSizeOf

-- Most zones have no part, and writing nil to a missing key still adds one
local function setPart(slot: number, part: BasePart?)
	if part ~= nil or shapeParts[slot] ~= nil then
		shapeParts[slot] = part
	end
end

local function boundsOf(slot: number): (Vector3, Vector3)
	local min = shapeBoundsMin[slot]
	if min then
		return min, shapeBoundsMax[slot]
	end
	local position, halfSize = shapePositions[slot], shapeFilledHalfSizes[slot]
	return position - halfSize, position + halfSize
end

local function isAxisAligned(slot: number): boolean
	return shapeTypes[slot] == BLOCK_SHAPE_VALUE
		and isAxisPermutation(shapeRights[slot], shapeUps[slot], shapeBacks[slot])
end

local function deriveWorldShape(
	slot: number,
	rawHalfSize: Vector3,
	position: Vector3,
	right: Vector3,
	up: Vector3,
	back: Vector3
)
	local isDynamic = dynamicSlots[slot] == true
	local shapeType = shapeTypes[slot]
	local halfSize = extentsOf(rawHalfSize, shapeType)

	local unrotated = right.Y == 0
		and right.Z == 0
		and up.X == 0
		and up.Z == 0
		and back.X == 0
		and back.Y == 0
		and math.abs(right.X) == 1
		and math.abs(up.Y) == 1
		and math.abs(back.Z) == 1
	local boundsMin, boundsMax
	local keepBounds = true
	if
		(unrotated or shapeType == BALL_SHAPE_VALUE)
		and halfSize.X < math.huge
		and halfSize.Y < math.huge
		and halfSize.Z < math.huge
	then
		boundsMin, boundsMax = position - halfSize, position + halfSize
		keepBounds = false
	else
		boundsMin, boundsMax = getBounds(position, right, up, back, halfSize)
	end
	if boundsMin ~= boundsMin or boundsMax ~= boundsMax then
		boundsMin, boundsMax = EMPTY_MIN, EMPTY_MAX
		keepBounds = true
	end

	local changes = changesOf(isDynamic)
	if not changes.all then
		if shapePositions[slot] then
			ZoneChanges.add(changes, boundsOf(slot))
		end
		ZoneChanges.add(changes, boundsMin, boundsMax)
	end

	shapeFilledHalfSizes[slot] = halfSize
	-- Writing nil to a missing key still adds one, so only a slot that has a raw size gets it cleared
	if rawHalfSize ~= halfSize then
		shapeHalfSizes[slot] = rawHalfSize
	elseif shapeHalfSizes[slot] then
		shapeHalfSizes[slot] = nil
	end
	shapePositions[slot] = position
	shapeRights[slot] = right
	shapeUps[slot] = up
	shapeBacks[slot] = back
	if keepBounds then
		shapeBoundsMin[slot] = boundsMin
		shapeBoundsMax[slot] = boundsMax
	elseif shapeBoundsMin[slot] then
		shapeBoundsMin[slot] = nil
		shapeBoundsMax[slot] = nil
	end

	treeExact[slot] = nil
	staleSlots[slot] = shapeType == BLOCK_SHAPE_VALUE and (unrotated or isAxisPermutation(right, up, back))
	hasStale = true

	requestRefit(if isDynamic then dynamicTree elseif recentStaticSlots[slot] then recentTree else staticTree)
end

function ZoneShapes.allocateSlot(zoneId: number): number
	local freed = table.remove(ZoneShapes.freeZoneSlots)
	if freed then
		ZoneShapes.zoneSlotIds[freed] = zoneId
		return freed
	end
	local slot = ZoneShapes.zoneSlotCount + 1
	ZoneShapes.zoneSlotCount = slot
	ZoneShapes.zoneSlotIds[slot] = zoneId
	return slot
end

function ZoneShapes.add(
	slot: number,
	isDynamic: boolean,
	cframe: CFrame,
	halfSize: Vector3,
	shapeType: number,
	part: BasePart?
)
	if isDynamic then
		dynamicSlots[slot] = true
		requestRebuild(dynamicTree)
	else
		addStatic(slot)
	end

	shapeTypes[slot] = shapeType
	setPart(slot, part)
	deriveWorldShape(slot, halfSize, partsOf(cframe))
end

-- Whether the slot already has this CFrame. Vector3 and CFrame both compare exactly, so this agrees with ==.
local function hasCFrame(slot: number, position: Vector3, right: Vector3, up: Vector3, back: Vector3): boolean
	return shapePositions[slot] == position
		and shapeRights[slot] == right
		and shapeUps[slot] == up
		and shapeBacks[slot] == back
end

function ZoneShapes.set(slot: number, cframe: CFrame, halfSize: Vector3, shapeType: number, part: BasePart?)
	-- A late property signal can write to a removed zone
	if not shapeTypes[slot] then
		return
	end

	local position, right, up, back = partsOf(cframe)
	if
		hasCFrame(slot, position, right, up, back)
		and rawHalfSizeOf(slot) == halfSize
		and shapeTypes[slot] == shapeType
		and shapeParts[slot] == part
	then
		return
	end

	shapeTypes[slot] = shapeType
	setPart(slot, part)
	deriveWorldShape(slot, halfSize, position, right, up, back)
end

function ZoneShapes.setCFrame(slot: number, cframe: CFrame)
	if not shapeTypes[slot] then
		return
	end
	local position, right, up, back = partsOf(cframe)
	if hasCFrame(slot, position, right, up, back) then
		return
	end
	deriveWorldShape(slot, rawHalfSizeOf(slot), position, right, up, back)
end

local function setSizeAndShape(slot: number, halfSize: Vector3, shapeType: number, part: BasePart?)
	if not shapeTypes[slot] then
		return
	end
	if rawHalfSizeOf(slot) == halfSize and shapeTypes[slot] == shapeType and shapeParts[slot] == part then
		return
	end
	shapeTypes[slot] = shapeType
	setPart(slot, part)
	deriveWorldShape(slot, halfSize, shapePositions[slot], shapeRights[slot], shapeUps[slot], shapeBacks[slot])
end

function ZoneShapes.setHalfSize(slot: number, halfSize: Vector3)
	setSizeAndShape(slot, halfSize, shapeTypes[slot], shapeParts[slot])
end

function ZoneShapes.setShape(slot: number, shapeType: number, part: BasePart?)
	setSizeAndShape(slot, rawHalfSizeOf(slot), shapeType, part)
end

function ZoneShapes.isDynamic(slot: number): boolean
	return dynamicSlots[slot] == true
end

function ZoneShapes.setDynamic(slot: number, isDynamic: boolean)
	if (dynamicSlots[slot] == true) == isDynamic then
		return
	end

	if isDynamic then
		if removeStatic(slot) then
			requestRebuild(staticTree)
		end
		dynamicSlots[slot] = true
	else
		dynamicSlots[slot] = nil
		addStatic(slot)
	end
	requestRebuild(dynamicTree)
	staleSlots[slot] = isAxisAligned(slot)
	hasStale = true

	if shapePositions[slot] then
		local min, max = boundsOf(slot)
		ZoneChanges.add(staticChanges, min, max)
		ZoneChanges.add(dynamicChanges, min, max)
	end
end

function ZoneShapes.touch(slot: number)
	if shapePositions[slot] then
		ZoneChanges.add(changesOf(dynamicSlots[slot] == true), boundsOf(slot))
	end
end

function ZoneShapes.remove(slot: number)
	local isDynamic = dynamicSlots[slot] == true
	ZoneShapes.touch(slot)

	local leafStays = false
	if isDynamic then
		dynamicSlots[slot] = nil
		requestRebuild(dynamicTree)
	else
		leafStays = removeStatic(slot)
	end

	if shapeHalfSizes[slot] then
		shapeHalfSizes[slot] = nil
	end
	shapeFilledHalfSizes[slot] = nil
	shapeTypes[slot] = nil
	setPart(slot, nil)
	shapePositions[slot] = nil
	shapeRights[slot] = nil
	shapeUps[slot] = nil
	shapeBacks[slot] = nil
	if shapeBoundsMin[slot] then
		shapeBoundsMin[slot] = nil
		shapeBoundsMax[slot] = nil
	end
	treeExact[slot] = nil
	staleSlots[slot] = nil

	ZoneShapes.zoneSlotIds[slot] = nil
	table.insert(if leafStays then orphanLeafSlots else ZoneShapes.freeZoneSlots, slot)
end

-- Exact, for any slot
function ZoneShapes.containsPoint(slot: number, point: Vector3): boolean
	local shapeType = shapeTypes[slot]
	if not shapeType then
		return false
	end

	return isPointInShape(
		point,
		shapePositions[slot],
		shapeRights[slot],
		shapeUps[slot],
		shapeBacks[slot],
		shapeFilledHalfSizes[slot],
		shapeType,
		shapeParts[slot]
	)
end

local function leafRadius(
	slot: number,
	point: Vector3,
	minX: number,
	minY: number,
	minZ: number,
	maxX: number,
	maxY: number,
	maxZ: number
): number
	if zoneSlotIds[slot] == nil then
		return math.huge
	elseif treeExact[slot] then
		local px, py, pz = point.X, point.Y, point.Z
		return math.min(px - minX, maxX - px, py - minY, maxY - py, pz - minZ, maxZ - pz)
	end

	local shapeType = shapeTypes[slot]
	if shapeType == BALL_SHAPE_VALUE then
		local offset = point - shapePositions[slot]
		return math.abs(shapeFilledHalfSizes[slot].X - math.sqrt(vector.dot(offset :: any, offset :: any))) * INV_SQRT3
	elseif shapeType == BLOCK_SHAPE_VALUE then
		local right, up, back = shapeRights[slot], shapeUps[slot], shapeBacks[slot]
		local rightUp, upBack, backRight =
			math.abs(vector.dot(right :: any, up :: any)),
			math.abs(vector.dot(up :: any, back :: any)),
			math.abs(vector.dot(back :: any, right :: any))
		local maxAxisStretch = math.sqrt(
			math.max(
				vector.dot(right :: any, right :: any) + rightUp + backRight,
				vector.dot(up :: any, up :: any) + rightUp + upBack,
				vector.dot(back :: any, back :: any) + upBack + backRight
			)
		)
		local offset = point - shapePositions[slot]
		local half = shapeFilledHalfSizes[slot]
		local localPoint: Vector3 = vector.abs(
			Vector3.new(
				vector.dot(offset :: any, right :: any),
				vector.dot(offset :: any, up :: any),
				vector.dot(offset :: any, back :: any)
			) :: any
		) :: any
		if vector.min(localPoint :: any, half :: any) :: any == localPoint then
			local inside = half - localPoint
			return math.min(inside.X, inside.Y, inside.Z) * INV_SQRT3 / maxAxisStretch
		end
		local outside: Vector3 = vector.max((localPoint - half) :: any, Vector3.zero :: any) :: any
		return math.sqrt(vector.dot(outside :: any, outside :: any)) * INV_SQRT3 / maxAxisStretch
	end

	return 0
end

function ZoneShapes.clearRadius(point: Vector3, maxRadius: number, useStatic: boolean, useDynamic: boolean): number
	if hasStale then
		return 0
	end

	local radius = maxRadius
	if useDynamic then
		radius = clearRadius(dynamicTree, point, radius, leafRadius)
	end
	if useStatic and radius > 0 then
		radius = clearRadius(staticTree, point, radius, leafRadius)
		if radius > 0 and recentTree.count > 0 then
			radius = clearRadius(recentTree, point, radius, leafRadius)
		end
	end

	radius -= CLEAR_MARGIN
	return if radius > 0 then radius else 0
end

-- The same answer for any slot, cheaper when the zone fills its bounds
function ZoneShapes.containsPointViaBounds(slot: number, point: Vector3): boolean
	if treeExact[slot] then
		local min, max = boundsOf(slot)
		return vector.max(min :: any, point :: any) :: any == point
			and vector.min(max :: any, point :: any) :: any == point
	end
	return ZoneShapes.containsPoint(slot, point)
end

-- Only for a slot a tree query just returned for this point
function ZoneShapes.leafHitContains(slot: number, point: Vector3): boolean
	return treeExact[slot] == true or ZoneShapes.containsPoint(slot, point)
end

function ZoneShapes.leavesAtPoint(point: Vector3, hits: { number }): number
	local hitCount = queryPoint(dynamicTree, point, hits, 0)
	hitCount = queryPoint(staticTree, point, hits, hitCount)
	return queryPoint(recentTree, point, hits, hitCount)
end

local function updateTree(tree: Types.Tree, members: { [number]: any })
	if tree.pendingUpdate == 'rebuild' or not LinearBVH.tryRefit(tree, leafBoxes) then
		LinearBVH.build(tree, members, leafBoxes)
	end
	tree.pendingUpdate = 'none'
end

function ZoneShapes.rebuildTrees()
	if dynamicTree.pendingUpdate ~= 'none' then
		updateTree(dynamicTree, dynamicSlots)
	end

	if
		staticTree.pendingUpdate == 'refit' and (#orphanLeafSlots > 0 or not LinearBVH.tryRefit(staticTree, leafBoxes))
	then
		requestRebuild(staticTree)
	end
	if staticTree.pendingUpdate == 'rebuild' then
		table.clear(recentStaticSlots)
		recentCount = 0
		requestRebuild(recentTree)
		local freeZoneSlots = ZoneShapes.freeZoneSlots
		for _, slot in orphanLeafSlots do
			table.insert(freeZoneSlots, slot)
		end
		table.clear(orphanLeafSlots)
		LinearBVH.build(staticTree, zoneSlotIds, leafBoxes, dynamicSlots)
		if staticTree.count >= RELEASE_SCRATCH_FROM then
			LinearBVH.releaseScratch()
		end
	end
	staticTree.pendingUpdate = 'none'

	if recentTree.pendingUpdate ~= 'none' then
		updateTree(recentTree, recentStaticSlots)
	end

	-- Removed one by one so the table can shrink again; table.clear would keep its largest size for good
	if hasStale then
		for slot, aligned in staleSlots do
			treeExact[slot] = aligned
			staleSlots[slot] = nil
		end
		hasStale = false
	end

	local dynamicAll = dynamicChanges.all
	if ZoneChanges.commit(dynamicChanges, ZoneShapes.dynamicVersion + 1, (dynamicTree.count + 1) // 2) then
		ZoneShapes.dynamicVersion += 1
		ZoneShapes.dynamicChurn = dynamicAll
	else
		ZoneShapes.dynamicChurn = false
	end

	if ZoneChanges.commit(staticChanges, ZoneShapes.staticVersion + 1, staticCount) then
		ZoneShapes.staticVersion += 1
	end
end

return ZoneShapes
