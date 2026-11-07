--!strict

local Types = require(script.Parent.Parent.Types)
local LinearBVH = require(script.Parent.Parent.Utils.LinearBVH)
local ZoneChanges = require(script.Parent.ZoneChanges)

local State = {
	nextZoneId = 1,
	zoneSlotCount = 0,
	freeZoneSlots = {} :: { number },
	zoneSlotIds = {} :: { [number]: number },
	nextObserverId = 1,
	nextGroupId = 1,

	staticSlots = {} :: { [number]: true },
	dynamicSlots = {} :: { [number]: true },

	shapeCFrames = {} :: { [number]: CFrame },
	shapeHalfSizes = {} :: { [number]: Vector3 },
	shapeExtents = {} :: { [number]: Vector3 },
	shapeTypes = {} :: { [number]: number },
	shapeParts = {} :: { [number]: BasePart },

	shapePositions = {} :: { [number]: Vector3 },
	shapeRights = {} :: { [number]: Vector3 },
	shapeUps = {} :: { [number]: Vector3 },
	shapeBacks = {} :: { [number]: Vector3 },
	shapeBoundsMin = {} :: { [number]: Vector3 },
	shapeBoundsMax = {} :: { [number]: Vector3 },
	shapeAxisAligned = {} :: { [number]: boolean },
	treeExact = {} :: { [number]: boolean },
	staleSlots = {} :: { [number]: true },

	staticChanges = ZoneChanges.new(),
	dynamicChanges = ZoneChanges.new(),

	staticTree = LinearBVH.new(),
	dynamicTree = LinearBVH.new(),
	staticVersion = 0,
	dynamicVersion = 0,
	logicVersion = 0,

	groups = {} :: { [number]: Types.InternalGroup },
	groupToObservers = {} :: { [number]: { [number]: boolean } },
	groupEntityCleanups = {} :: { [number]: { [any]: RBXScriptConnection } },
	entityToGroups = {} :: { [Types.Entity]: { [number]: boolean } },
	entityData = {} :: { [Types.Entity]: Types.EntityData },
	entityToObservers = {} :: { [Types.Entity]: { [number]: boolean } },
	entityToReference = (setmetatable({}, { __mode = 'k' }) :: any) :: { [Types.Entity]: any },
	referenceToEntity = (setmetatable({}, { __mode = 'v' }) :: any) :: { [any]: Types.Entity },

	dirtyProfiles = {} :: { [Types.Entity]: boolean },
	dirtyTopology = {} :: { [Types.Entity]: boolean },
	bucketList = {} :: { number },
	buckets = {} :: { [number]: { Types.Entity } },

	observerTrackingEntities = {} :: { [number]: { [Types.Entity]: number } },
	observerPriorityMap = {} :: { [number]: number },
	observerEnteredCallbacks = {} :: { [number]: { (any, Types.Zone, Types.Entity) -> () } },
	observerExitedCallbacks = {} :: { [number]: { (any, Types.Zone, Types.Entity) -> () } },
	observerTransitionedCallbacks = {} :: { [number]: { (any, Types.Zone, Types.Entity) -> () } },
	observerGroupTrackers = {} :: { [number]: { (entity: any, destroyedGroupId: number?) -> () } },
	observerEnabled = {} :: { [number]: boolean },
	observerSafety = {} :: { [number]: boolean },
	observerUpdateRate = {} :: { [number]: number },
	observerPrecisionSq = {} :: { [number]: number },
	observerDynamicCount = {} :: { [number]: number },
	observerStaticCount = {} :: { [number]: number },

	autoSyncZones = {} :: { [number]: Types.InternalZone },
	zoneAttachedObservers = {} :: { [number]: { number } },
	zoneSoleObserver = {} :: { [number]: number },
	zoneOccupants = {} :: { [number]: number },
	zoneIdToZoneObj = {} :: { [number]: Types.InternalZone },
	zonesBeingDestroyed = {} :: { [number]: true },
	zoneSlotToZoneObj = {} :: { [number]: Types.InternalZone },
	observerIdToObserverObj = {} :: { [number]: Types.InternalObserver },
}

return State
