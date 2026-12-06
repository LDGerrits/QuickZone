--!strict
--[=[ 
	@class Observer

	Observers are the logical bridge between Groups and Zones.
	They monitor specific groups and trigger events when entities within those 
	groups enter or exit any zones associated with the observer.
]=]

local Players = game:GetService('Players')
local RunService = game:GetService('RunService')

local Config = require(script.Parent.Parent.Config)
local Entities = require(script.Parent.Parent.Core.Entities)
local Occupancy = require(script.Parent.Parent.Core.Occupancy)
local Registry = require(script.Parent.Parent.Core.Registry)
local Scheduler = require(script.Parent.Parent.Core.Scheduler)
local Wiring = require(script.Parent.Parent.Core.Wiring)
local ZoneShapes = require(script.Parent.Parent.Core.ZoneShapes)
local Types = require(script.Parent.Parent.Types)
local Destroyed = require(script.Parent.Parent.Utils.Destroyed)
local Log = require(script.Parent.Parent.Utils.Log)
local Options = require(script.Parent.Parent.Utils.Options)
local Snapshot = require(script.Parent.Parent.Utils.Snapshot)
local Zone = require(script.Parent.Zone)
local Zones = require(script.Parent.Zones)

local isPlayer = Entities.isPlayer
local checkCallback = Log.checkCallback
local leavesAtPoint = ZoneShapes.leavesAtPoint
local leafHitContains = ZoneShapes.leafHitContains
local isAttached = Registry.isAttached

local IS_CLIENT = RunService:IsClient()
local slotObservers = Registry.slotObservers
local queryHits = {} :: { number }

local function isLiveZone(zone: any): boolean
	local class = getmetatable(zone)
	return type(zone) == 'table' and (class == Zone or class == Zones)
end

local function describe(value: any): string
	if value == nil then
		return 'nil'
	elseif typeof(value) == 'Instance' then
		return `the {value.ClassName} '{value.Name}'`
	elseif type(value) == 'table' then
		local class = getmetatable(value)
		if class == Zone then
			return 'a Zone'
		elseif class == Zones then
			return 'a Zones'
		elseif type(value.id) == 'number' then
			if Registry.groups[value.id] == value then
				return 'a Group'
			elseif Registry.observers[value.id] == value then
				return 'an Observer'
			end
		end
		return if value[1] ~= nil then 'an array' else 'a table'
	end
	return `{typeof(value)} {tostring(value)}`
end

local function checkZone(zone: any, where: string?)
	if isLiveZone(zone) then
		return
	end

	local hint = ''
	local kind = describe(zone)
	if kind == 'a Group' then
		hint = ' Groups go in `groups = { ... }`, or observer:subscribe(group).'
	elseif kind == 'an array' then
		hint = ' Pass zones one at a time, or in `zones = { ... }` to Observer.new.'
	elseif typeof(zone) == 'Instance' then
		hint = if (zone :: Instance):IsA('BasePart')
			then ' Make a zone from a part with Zone.fromPart(part).'
			else ' Zone.fromChildren, fromDescendants and fromTag make zones from a container.'
	end
	Log.fatal('Expected a live Zone or Zones%s, got %s.%s', nil, if where then ' at ' .. where else '', kind, hint)
end

local function checkPriority(p: any): number
	if p == nil then
		return 0
	elseif type(p) ~= 'number' or p ~= p then
		Log.fatal('priority must be a number, got %s.', nil, tostring(p))
	end
	return p
end

local function checkUpdateRate(hz: any): number
	if type(hz) ~= 'number' or not (hz > 0) then
		Log.fatal('updateRate must be greater than 0. Use setEnabled(false) to stop an observer.', nil)
	end
	return hz
end

local function checkPrecision(n: any): number
	if type(n) ~= 'number' or not (n >= 0) then
		Log.fatal('precision must be non-negative.', nil)
	end
	return n
end

local function checkGroup(group: any, where: string?)
	local isGroup = type(group) == 'table'
		and type(group.id) == 'number'
		and (Registry.groups[group.id] == group or Destroyed.isDestroyed(group))
	if isGroup then
		return
	end

	local hint = ''
	local kind = describe(group)
	if kind == 'a Zone' or kind == 'a Zones' then
		hint = ' Zones go in `zones = { ... }`, or observer:attach(zone).'
	elseif kind == 'an array' then
		hint = ' Subscribe to one Group at a time, or pass them in `groups = { ... }` to Observer.new.'
	elseif typeof(group) == 'Instance' or kind == 'a table' then
		hint = ' Put entities in a Group with Group.new({ entities = { ... } }) and subscribe to that.'
	end
	Log.fatal('Expected a Group%s, got %s.%s', nil, if where then ' at ' .. where else '', kind, hint)
end

local function checkList(option: string, list: any, expected: string)
	if list ~= nil and (type(list) ~= 'table' or describe(list) ~= 'a table' and describe(list) ~= 'an array') then
		Log.fatal(
			'Observer.new expects `%s` to be an array of %s, got %s. Wrap a single one in braces: %s = { ... }.',
			nil,
			option,
			expected,
			describe(list),
			option
		)
	end
end

local function checkHeldSetter(observer: Types.InternalObserver, method: string)
	if Destroyed.isDead(observer) then
		Log.fatal('Cannot call %s, as the object was destroyed.', nil, method)
	end
end

local Observer = {}
Observer.__index = Observer

local OPTIONS = { 'groups', 'zones', 'priority', 'updateRate', 'precision', 'enabled', 'safety' }

--[=[ 
	Creates an Observer. Observers listen for entities subscribed Groups entering or exiting attached Zones.

	```lua
	local observer = QuickZone.Observer.new({
		groups = { enemyGroup, playerGroup }, -- Immediately subscribe to these groups
		zones = { damageZone }, -- Immediately attach to these zones
		priority = 20, -- The priority value is used to resolve overlaps (defaults to 0)
		updateRate = 20, -- Check at 20Hz (defaults to 30)
		precision = 0.5, -- Ignore movement smaller than 0.5 studs (defaults to 0.1)
		enabled = false, -- Observer will not start processing spatial checks (defaults to true)
		safety = false, -- Call callbacks directly instead of through task.spawn (defaults to true)
	})
	```

	:::warning Safety 
	If safety is set to false, callbacks run directly and must not yield. One that yields holds back every
	update until it resumes, and QuickZone warns about it. Errors are still reported rather than thrown.
	Only set it to false if you do not want the overhead of virtual threads.
	:::

	:::info Resolution Priority
	When an entity is inside multiple zones watched by different observers, 
	higher priority observers take complete control.
	:::

	:::note Dynamic Instantiation
	QuickZone will warn you if an Observer is created without groups or zones. 
	To suppress this warning when building observers dynamically, 
	explicitly pass an empty table (`zones = {}`) or instantiate the observer as disabled (`enabled = false`).
	:::

	@tag Constructor
	@tag Chainable
	@param config { groups: { Types.Group }?, zones: { Types.Zone | Types.Zones }?, priority: number?, updateRate: number?, precision: number?, enabled: boolean?, safety: boolean? }?
	@return Observer
]=]
function Observer.new(config: {
	groups: { Types.Group<any> }?,
	zones: { Types.Zone | Types.Zones }?,
	priority: number?,
	updateRate: number?,
	precision: number?,
	enabled: boolean?,
	safety: boolean?,
}?): Types.Observer
	if config ~= nil then
		local kind = describe(config)
		if type(config) ~= 'table' or (kind ~= 'a table' and kind ~= 'an array') then
			Log.fatal(
				'Observer.new expects a config table like { zones = { zone }, groups = { group } }, got %s.',
				nil,
				kind
			)
		elseif kind == 'an array' then
			Log.fatal(
				'Observer.new expects a config table like { zones = { zone }, groups = { group } }, got an array.',
				nil
			)
		end
		Options.warnUnknown('Observer.new', config, OPTIONS)
	end
	checkList('zones', config and config.zones, 'Zones')
	checkList('groups', config and config.groups, 'Groups')
	local priority = checkPriority(config and config.priority or 0)
	local updateRate = checkUpdateRate(config and config.updateRate or Config.Observer.updateRate)
	local precision = checkPrecision(config and config.precision or Config.Observer.precision)
	local zones = config and config.zones
	local groups = config and config.groups
	for key, zone in (zones or {}) :: { any } do
		checkZone(zone, `zones[{key}]`)
	end
	for key, group in (groups or {}) :: { any } do
		checkGroup(group, `groups[{key}]`)
	end

	local id = Registry.nextObserverId
	Registry.nextObserverId += 1

	local self: Types.InternalObserver = setmetatable({
		id = id,
		phase = 'alive',
		priority = priority,
		updateRate = updateRate,
		precisionSq = precision ^ 2,
		enabled = if config and config.enabled ~= nil then not not config.enabled else true,
		safety = if config and config.safety ~= nil then not not config.safety else Config.Observer.safety,
		staticZoneCount = 0,
		dynamicZoneCount = 0,
		tracked = {},
		enteredCallbacks = {},
		exitedCallbacks = {},
		transitionedCallbacks = {},
		hasAttached = false,
		hasSubscribed = false,
	}, Observer) :: any

	Wiring.addObserver(self)

	for _, zone in (zones or {}) :: { any } do
		self:attach(zone)
	end
	for _, group in (groups or {}) :: { any } do
		self:subscribe(group)
	end

	local missingZones = zones == nil
	local missingGroups = groups == nil

	if missingZones or missingGroups then
		local creationTrace = debug.traceback('', 2)

		task.defer(function()
			if Destroyed.isDestroyed(self) or not self:isEnabled() then
				return
			end

			if missingZones and not self.hasAttached then
				Log.warn('Observer %d has no attached zones. It will not detect spatial queries.', creationTrace, id)
			end
			if missingGroups and not self.hasSubscribed then
				Log.warn('Observer %d has no subscribed groups. It will not track any entities.', creationTrace, id)
			end
		end)
	end

	return self
end

--[=[ 
	Links this observer to the specified group. The observer will only
	track entities that belong to subscribed groups.

	```lua
	observer:subscribe(playerGroup):subscribe(enemyGroup)
	```

	@tag Chainable
	@method subscribe
	@within Observer
	@param group Group -- The group to monitor.
	@return Observer
]=]
function Observer.subscribe(self: Types.InternalObserver, group: Types.InternalGroup): Types.Observer
	checkGroup(group)
	if Destroyed.isDestroyed(group) then
		Log.warn('Group %d is destroyed, so observer %d does not subscribe to it.', nil, group.id, self.id)
		return self
	elseif Destroyed.isDestroyed(self) then
		return self
	end
	self.hasSubscribed = true

	Wiring.subscribe(self.id, group.id)
	return self
end

--[=[ 
	Stops the observer from monitoring the specified group.

	@tag Chainable
	@method unsubscribe
	@within Observer
	@param group Group -- The group to stop monitoring.
	@return Observer
]=]
function Observer.unsubscribe(self: Types.InternalObserver, group: Types.InternalGroup): Types.Observer
	if Destroyed.isDestroyed(group) then
		return self
	end
	checkGroup(group)

	Wiring.unsubscribe(self.id, group.id)
	return self
end

--[=[ 
	Attaches the Observer to a zone. The observer will begin 
	monitoring this area for entity overlaps.

	```lua
	-- You are also able to chain calls
	observer:attach(zone1)
		:attach(zone2)
		:attach(zone3)
	```

	@tag Chainable
	@method attach
	@within Observer
	@param zone Zone | Zones -- The zone to link.
	@return Observer
]=]
function Observer.attach(self: Types.InternalObserver, zone: any)
	checkZone(zone)
	if Destroyed.isDestroyed(self) then
		return self
	end
	self.hasAttached = true

	if getmetatable(zone) == Zones then
		zone:_attachObserver(self)
	elseif not Destroyed.isDestroyed(zone) then
		Wiring.attach(zone.slot, self.id)
	end
	return self
end

--[=[ 
	Detaches the Observer from the zone. Its entities in the zone leave on the next update,
	or move to another of its zones that holds them.

	@tag Chainable
	@method detach
	@within Observer
	@param zone Zone | Zones -- The zone to unlink.
	@return Observer
]=]
function Observer.detach(self: Types.InternalObserver, zone: any)
	if Destroyed.isDestroyed(zone) then
		return self
	end
	checkZone(zone)

	if getmetatable(zone) == Zones then
		zone:_detachObserver(self)
	else
		Wiring.detach(zone.slot, self.id)
	end
	return self
end

--[=[ 
	Enables or disables the observer. When disabled, it fires no events. Its entities are still
	checked each update, so it stays cheap to enable again but costs about as much as an enabled one.

	@tag Chainable
	@method setEnabled
	@within Observer
	@param enabled boolean
	@return Observer
]=]
function Observer.setEnabled(self: Types.InternalObserver, enabled: boolean): Types.Observer
	checkHeldSetter(self, 'setEnabled')
	Wiring.setEnabled(self.id, not not enabled)
	return self
end

--[=[
	Whether to wrap callbacks in task.spawn (safe) or not (unsafe).

	:::warning Safety 
	Unsafe callbacks run directly and must not yield. One that yields holds back every update until it resumes,
	and QuickZone warns about it.
	:::

	@tag Chainable
	@method setSafety
	@within Observer
	@param enabled boolean
	@return Observer
]=]
function Observer.setSafety(self: Types.InternalObserver, enabled: boolean): Types.Observer
	checkHeldSetter(self, 'setSafety')
	self.safety = not not enabled
	return self
end

--[=[ 
	Updates the resolution priority of the observer.

	@tag Chainable
	@method setPriority
	@within Observer
	@param p number
	@return Observer
]=]
function Observer.setPriority(self: Types.InternalObserver, p: number): Types.Observer
	local priority = checkPriority(p)
	checkHeldSetter(self, 'setPriority')
	if self.priority ~= priority then
		self.priority = priority
		Scheduler.recheckAll()
	end
	return self
end

--[=[ 
	Updates the update frequency for this observer, in checks per second. Must be greater than 0;
	use `setEnabled(false)` to stop an observer.

	@tag Chainable
	@method setUpdateRate
	@within Observer
	@param hz number
	@return Observer
]=]
function Observer.setUpdateRate(self: Types.InternalObserver, hz: number): Types.Observer
	local updateRate = checkUpdateRate(hz)
	checkHeldSetter(self, 'setUpdateRate')
	if self.updateRate ~= updateRate then
		self.updateRate = updateRate
		Scheduler.rerouteObserver(self.id)
	end
	return self
end

--[=[ 
	Updates the precision in studs for this observer.

	@tag Chainable
	@method setPrecision
	@within Observer
	@param n number
	@return Observer
]=]
function Observer.setPrecision(self: Types.InternalObserver, n: number): Types.Observer
	local precisionSq = checkPrecision(n) ^ 2
	checkHeldSetter(self, 'setPrecision')
	if self.precisionSq ~= precisionSq then
		self.precisionSq = precisionSq
		Scheduler.rerouteObserver(self.id)
	end
	return self
end

--[=[ 
	Checks if the observer is currently enabled.

	@method isEnabled
	@within Observer
	@return boolean
]=]
function Observer.isEnabled(self: Types.InternalObserver): boolean
	return self.enabled
end

--[=[ 
	Checks if the observer wraps callbacks in task.spawn (safe) or not (unsafe).

	@method isSafe
	@within Observer
	@return boolean
]=]
function Observer.isSafe(self: Types.InternalObserver): boolean
	return self.safety
end

--[=[ 
	Returns the unique internal ID of the observer.

	@method getId
	@within Observer
	@return number
]=]
function Observer.getId(self: Types.InternalObserver): number
	return self.id
end

--[=[ 
	Returns the current resolution priority.

	@method getPriority
	@within Observer
	@return number
]=]
function Observer.getPriority(self: Types.InternalObserver): number
	return self.priority
end

--[=[ 
	Returns the current update frequency for this observer.

	@method getUpdateRate
	@within Observer
	@return number
]=]
function Observer.getUpdateRate(self: Types.InternalObserver): number
	return self.updateRate
end

--[=[ 
	Returns the precision of this observer, in studs.

	@method getPrecision
	@within Observer
	@return number
]=]
function Observer.getPrecision(self: Types.InternalObserver): number
	return math.sqrt(self.precisionSq)
end

local function callsSafely(observerId: number): boolean
	local observer = Registry.observers[observerId]
	return observer == nil or observer.safety
end

local function forPlayers(callback: (Player, Types.Zone, Types.Entity) -> any): (any, Types.Zone, Types.Entity) -> any
	checkCallback(callback)
	return function(reference, zone, entity)
		if isPlayer(reference) then
			return callback(reference, zone, entity)
		end
		return nil
	end
end

local function forLocalPlayer(
	methodName: string,
	callback: (Types.Zone, Types.Entity) -> any
): (any, Types.Zone, Types.Entity) -> any
	checkCallback(callback)
	if not IS_CLIENT then
		Log.fatal('Observer:%s can only be called on the Client.', nil, methodName)
	end
	return function(reference, zone, entity)
		if reference == Players.LocalPlayer then
			return callback(zone, entity)
		end
		return nil
	end
end

local function groupEvent(
	self: Types.InternalObserver,
	callback: (Types.Group, Types.Zone, Types.Entity) -> (),
	onArrive: boolean
): () -> ()
	checkCallback(callback)
	local observerId = self.id
	local fire: Occupancy.OnPresence = function(_, group, zone, entity)
		Occupancy.call(callback, callsSafely(observerId), group, zone, entity)
	end
	local ignore: Occupancy.OnPresence = function() end
	return Occupancy.trackGroupPresence(self, if onArrive then fire else ignore, if onArrive then ignore else fire)
end

local function cleanupStore()
	local cleanups = {} :: { [any]: () -> () }
	local generations = {} :: { [any]: number }
	local nextGeneration = 0
	local store = {}

	function store.enter(key: any): number
		nextGeneration += 1
		generations[key] = nextGeneration
		return nextGeneration
	end

	function store.keepOrRun(key: any, generation: number, cleanup: (() -> ())?)
		if type(cleanup) == 'function' then
			if generations[key] == generation then
				cleanups[key] = cleanup
			else
				cleanup()
			end
		end
	end

	function store.exit(key: any): (() -> ())?
		generations[key] = nil
		local cleanup = cleanups[key]
		cleanups[key] = nil
		return cleanup
	end

	function store.close()
		table.clear(generations)
		for key, cleanup in cleanups do
			cleanups[key] = nil
			task.spawn(cleanup)
		end
	end

	return store
end

--[=[ 
	Observes entities entering and exiting the zone. 
	The callback executes on entry and expects a function to be returned, 
	which is executed on exit.

	```lua
	observer:observe(function(entity, zone)
		print("Entered", entity)
		local highlight = Instance.new("Highlight", entity)

		-- Return cleanup function
		return function()
			print("Exited", entity)
			highlight:Destroy()
		end
	end)
	```

	@method observe
	@within Observer
	@param callback (entity: any, zone: Zone, physicalEntity: Entity) -> (() -> ())?
	@return () -> () -- Disconnect function
]=]
function Observer.observe(
	self: Types.InternalObserver,
	callback: (any, Types.Zone, Types.Entity) -> ...(() -> ())?
): () -> ()
	checkCallback(callback)
	local store = cleanupStore()

	local cleanupEnter = self:onEnter(function(reference, zone, entity: any)
		local generation = store.enter(entity)
		store.keepOrRun(entity, generation, callback(reference, zone, entity))
	end)

	local cleanupExit = self:onExit(function(_, _, entity: any)
		local cleanup = store.exit(entity)
		if cleanup then
			cleanup()
		end
	end)

	local function disconnect()
		cleanupEnter()
		cleanupExit()
		store.close()
	end

	local disconnectDestroy = self:onDestroy(disconnect)

	return function()
		disconnectDestroy()
		disconnect()
	end
end

--[=[ 
	Fires when any entity from a subscribed group enters a zone attached to this observer.

	```lua
	local disconnect = observer:onEnter(function(entity, zone)
		print(entity.Name .. ' entered zone ' .. zone:getId())
	end)
	```

	@tag Event
	@method onEnter
	@within Observer
	@param callback (entity: any, zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onEnter(self: Types.InternalObserver, callback: (any, Types.Zone, Types.Entity) -> ()): () -> ()
	checkCallback(callback)
	return Occupancy.connect(self.enteredCallbacks, callback)
end

--[=[ 
	Fires when an entity exits all zones attached to this observer.

	@tag Event
	@method onExit
	@within Observer
	@param callback (entity: any, zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onExit(self: Types.InternalObserver, callback: (any, Types.Zone, Types.Entity) -> ()): () -> ()
	checkCallback(callback)
	return Occupancy.connect(self.exitedCallbacks, callback)
end

--[=[
	Observes players entering and exiting the zone.
	
	```lua
	observer:observePlayer(function(player, zone)
		print(player.Name .. " entered!")
		
		-- Return cleanup (optional)
		return function()
			print(player.Name .. " left!")
		end
	end)
	```

	@method observePlayer
	@within Observer
	@param callback (player: Player, zone: Zone, physicalEntity: Entity) -> (() -> ())?
	@return () -> () -- Disconnect function
]=]
function Observer.observePlayer(
	self: Types.InternalObserver,
	callback: (Player, Types.Zone, Types.Entity) -> ...(() -> ())?
): () -> ()
	return self:observe(forPlayers(callback))
end

--[=[ 
	Specialized event for Player entities.

	```lua
	observer:onPlayerEnter(function(player, zone)
		print(player.Name .. " entered safe zone " .. zone:getId())
		
		-- Play a sound
		local sound = workspace.Sounds.SafeZoneEnter:Clone()
		sound.Parent = player.Character.PrimaryPart
		sound:Play()
		game.Debris:AddItem(sound, 2)
	end)
	```

	@tag Event
	@method onPlayerEnter
	@within Observer
	@param callback (player: Player, zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onPlayerEnter(
	self: Types.InternalObserver,
	callback: (Player, Types.Zone, Types.Entity) -> ()
): () -> ()
	return self:onEnter(forPlayers(callback))
end

--[=[ 
	A specialized event for Player entities. Fires when a player's character 
	exits all zones attached to this observer.

	@tag Event
	@method onPlayerExit
	@within Observer
	@param callback (player: Player, zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onPlayerExit(
	self: Types.InternalObserver,
	callback: (Player, Types.Zone, Types.Entity) -> ()
): () -> ()
	return self:onExit(forPlayers(callback))
end

--[=[
	Observes the LocalPlayer.

	```lua
	observer:observeLocalPlayer(function(zone)
		local blur = Instance.new("BlurEffect", game.Lighting)
		return function()
			blur:Destroy()
		end
	end)
	```

	@client
	@method observeLocalPlayer
	@within Observer
	@param callback (zone: Zone, physicalEntity: Entity) -> (() -> ())?
	@return () -> () -- Disconnect function
]=]
function Observer.observeLocalPlayer(
	self: Types.InternalObserver,
	callback: (Types.Zone, Types.Entity) -> ...(() -> ())?
): () -> ()
	return self:observe(forLocalPlayer('observeLocalPlayer', callback))
end

--[=[ 
	Specialized event for the LocalPlayer.

	```lua
	observer:onLocalPlayerEnter(function(zone)
		print("You entered zone " .. zone:getId())
		
		local char = player.Character
		if char and char:FindFirstChild("Humanoid") then
			char.Humanoid.WalkSpeed = 24
		end
	end)
	```

	@client
	@tag Event
	@method onLocalPlayerEnter
	@within Observer
	@param callback (zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onLocalPlayerEnter(self: Types.InternalObserver, callback: (Types.Zone, Types.Entity) -> ()): () -> ()
	return self:onEnter(forLocalPlayer('onLocalPlayerEnter', callback))
end

--[=[ 
	A specialized event for the LocalPlayer. Fires when the local player's 
	character exits all zones attached to this observer.

	@client
	@tag Event
	@method onLocalPlayerExit
	@within Observer
	@param callback (zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onLocalPlayerExit(self: Types.InternalObserver, callback: (Types.Zone, Types.Entity) -> ()): () -> ()
	return self:onExit(forLocalPlayer('onLocalPlayerExit', callback))
end

--[=[ 
	Observes a Group's presence within the observer's zones.
	The callback fires when the first entity of a group enters, and the 
	returned cleanup function fires when the last entity of the group leaves.

	```lua
	observer:observeGroup(function(group, zone)
		print("Group " .. group:getId() .. " has arrived!")
		return function()
			print("Group " .. group:getId() .. " has left entirely.")
		end
	end)
	```

	@method observeGroup
	@within Observer
	@param callback (group: Group, zone: Zone, physicalEntity: Entity) -> (() -> ())?
	@return () -> () -- Disconnect function
]=]
function Observer.observeGroup(
	self: Types.InternalObserver,
	callback: (Types.Group, Types.Zone, Types.Entity) -> ...(() -> ())?
): () -> ()
	checkCallback(callback)
	local observerId = self.id
	local store = cleanupStore()

	local disconnectTracker = Occupancy.trackGroupPresence(self, function(groupId, group, zone, entity)
		local generation = store.enter(groupId)
		Occupancy.call(function()
			store.keepOrRun(groupId, generation, callback(group, zone, entity))
		end, callsSafely(observerId))
	end, function(groupId)
		local cleanup = store.exit(groupId)
		if cleanup then
			Occupancy.call(cleanup, callsSafely(observerId))
		end
	end)

	local disconnected = false
	return function()
		if disconnected then
			return
		end
		disconnected = true
		disconnectTracker()
		store.close()
	end
end

--[=[ 
	Fires when the first member of a Group enters any zone attached to this observer.
	Subsequent entries by other members of the same group will not trigger this event
	until the group has completely exited and re-entered.

	@tag Event
	@method onGroupEnter
	@within Observer
	@param callback (group: Group, zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onGroupEnter(
	self: Types.InternalObserver,
	callback: (Types.Group, Types.Zone, Types.Entity) -> ()
): () -> ()
	return groupEvent(self, callback, true)
end

--[=[ 
	Fires when the last remaining member of a Group exits all zones attached to 
	this observer. This is useful for "cleared" states or stopping group-wide effects.

	@tag Event
	@method onGroupExit
	@within Observer
	@param callback (group: Group, zone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onGroupExit(
	self: Types.InternalObserver,
	callback: (Types.Group, Types.Zone, Types.Entity) -> ()
): () -> ()
	return groupEvent(self, callback, false)
end

--[=[ 
	Fires when an entity seamlessly transitions from one attached zone to another 
	overlapping attached zone.

	@tag Event
	@method onTransition
	@within Observer
	@param callback (entity: any, newZone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onTransition(self: Types.InternalObserver, callback: (any, Types.Zone, Types.Entity) -> ()): () -> ()
	checkCallback(callback)
	return Occupancy.connect(self.transitionedCallbacks, callback)
end

--[=[ 
	Specialized event for Player entities transitioning between overlapping zones.
	
	@tag Event
	@method onPlayerTransition
	@within Observer
	@param callback (player: Player, newZone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onPlayerTransition(
	self: Types.InternalObserver,
	callback: (Player, Types.Zone, Types.Entity) -> ()
): () -> ()
	return self:onTransition(forPlayers(callback))
end

--[=[ 
	Specialized event for the LocalPlayer transitioning between overlapping zones.
	
	@client
	@tag Event
	@method onLocalPlayerTransition
	@within Observer
	@param callback (newZone: Zone, physicalEntity: Entity) -> ()
	@return () -> () -- Disconnect function
]=]
function Observer.onLocalPlayerTransition(
	self: Types.InternalObserver,
	callback: (Types.Zone, Types.Entity) -> ()
): () -> ()
	return self:onTransition(forLocalPlayer('onLocalPlayerTransition', callback))
end

local function iterTracked(
	observer: Types.InternalObserver,
	zoneIds: { [number]: true }?,
	playersOnly: boolean
): () -> (any?, Types.Zone?)
	local nextEntity = Snapshot.keys(observer.tracked)
	return function()
		-- A local, as the new type solver forgets an upvalue's refinement inside a loop
		local inZones = zoneIds
		while true do
			local entity, zoneId = nextEntity()
			if entity == nil then
				return nil, nil
			elseif inZones and not inZones[zoneId :: number] then
				continue
			end

			local ref = Entities.referenceOf(entity)
			if playersOnly and not isPlayer(ref) then
				continue
			end
			return ref, Registry.zoneIdToZoneObj[zoneId :: number]
		end
	end
end

local function zoneIdsOf(zone: any): { [number]: true }
	local ids = {}
	if Destroyed.isDead(zone) then
		return ids
	end
	checkZone(zone)
	if getmetatable(zone) == Zones then
		for _, inner in zone:getZones() do
			ids[inner:getId()] = true
		end
	else
		ids[zone:getId()] = true
	end
	return ids
end

--[=[ 
	Checks if a specific point in world space is inside any zone attached to this observer.
	
	@method isPointInside
	@within Observer
	@param position Vector3
	@return boolean
]=]
function Observer.isPointInside(self: Types.InternalObserver, position: Vector3): boolean
	local observerId = self.id

	local hitCount = leavesAtPoint(position, queryHits)
	for i = 1, hitCount do
		local hitId = queryHits[i]

		if isAttached(hitId, observerId) and leafHitContains(hitId, position) then
			return true
		end
	end

	return false
end

--[=[ 
	Returns a list of all tracked entities currently inside zones attached to this observer.

	@method getEntitiesInside
	@within Observer
	@return { any }
]=]
function Observer.getEntitiesInside(self: Types.InternalObserver): { any }
	local results = {}
	for entity in self.tracked do
		table.insert(results, Entities.referenceOf(entity))
	end
	return results
end

--[=[ 
	Returns a list of all players currently inside zones attached to this observer.

	@method getPlayersInside
	@within Observer
	@return { Player }
]=]
function Observer.getPlayersInside(self: Types.InternalObserver): { Player }
	local results = {}
	for entity in self.tracked do
		local ref = Entities.entityToReference[entity]
		if isPlayer(ref) then
			table.insert(results, ref)
		end
	end
	return results
end

--[=[ 
	Returns the list of Zones currently attached to this observer.

	@method getZones
	@within Observer
	@return { Zone }
]=]
function Observer.getZones(self: Types.InternalObserver): { Types.Zone }
	return Snapshot.collect(self:iterZones())
end

--[=[ 
	Returns the list of Groups currently monitored by this observer.
	
	@method getGroups
	@within Observer
	@return { Group }
]=]
function Observer.getGroups(self: Types.InternalObserver): { Types.Group }
	return Snapshot.collect(self:iterGroups())
end

--[=[ 
	Returns the specific Zone this entity is currently tracked under for this Observer.

	@method getZoneOfEntity
	@within Observer
	@param entity Entity -- The entity to get the zone for
	@return Zone?
]=]
function Observer.getZoneOfEntity(self: Types.InternalObserver, entity: any): Types.Zone?
	entity = Entities.entityOf(entity)

	local data = Entities.entityData[entity]
	if not data then
		return nil
	end

	local zoneId = data.activeObserverMemberships[self.id]
	if zoneId then
		return Registry.zoneIdToZoneObj[zoneId]
	end
	return nil
end

--[=[ 
	Returns the specific Zone a player is currently tracked under for this Observer.

	@method getZoneOfPlayer
	@within Observer
	@param player Player -- The player to get the zone for
	@return Zone?
]=]
function Observer.getZoneOfPlayer(self: Types.InternalObserver, player: Player): Types.Zone?
	return self:getZoneOfEntity(player)
end

--[=[ 
	Returns an array of all entities currently inside a specific zone attached to this observer.

	@method getEntitiesInZone
	@within Observer
	@param zone Zone | Zones
	@return { any }
]=]
function Observer.getEntitiesInZone(self: Types.InternalObserver, zone: Types.Zone | Types.Zones): { any }
	return Snapshot.collect(self:iterEntitiesInZone(zone))
end

--[=[ 
	Returns an array of all players currently inside a specific zone attached to this observer.

	@method getPlayersInZone
	@within Observer
	@param zone Zone | Zones
	@return { Player }
]=]
function Observer.getPlayersInZone(self: Types.InternalObserver, zone: Types.Zone | Types.Zones): { Player }
	return Snapshot.collect(self:iterPlayersInZone(zone))
end

--[=[ 
	Returns an iterator for all Zones currently attached to this observer.
	Safe to use while zones are added and removed: those removed before the loop reaches them
	are skipped, those added are not visited. Finishing the loop lets the next one reuse its memory.

	@method iterZones
	@within Observer
	@return () -> Zone?
]=]
function Observer.iterZones(self: Types.InternalObserver): () -> Types.Zone?
	local nextSlot = Snapshot.keys(slotObservers)
	local observerId = self.id

	return function(): Types.Zone?
		while true do
			local slot = nextSlot()
			if not slot then
				return nil
			end

			if not isAttached(slot, observerId) then
				continue
			end

			local zone = Registry.zoneIdToZoneObj[ZoneShapes.zoneSlotIds[slot]]
			if zone then
				return zone
			end
		end
	end
end

--[=[ 
	Returns an iterator for all Groups currently monitored by this observer.
	Safe to use while groups are added and removed: those removed before the loop reaches them
	are skipped, those added are not visited. Finishing the loop lets the next one reuse its memory.

	@method iterGroups
	@within Observer
	@return () -> Group?
]=]
function Observer.iterGroups(self: Types.InternalObserver): () -> Types.Group?
	local nextGroup = Snapshot.keys(Registry.groups)
	local observerId = self.id

	return function(): Types.Group?
		while true do
			local _, group = nextGroup()
			if not group or Registry.subscribes(observerId, group.id) then
				return group
			end
		end
	end
end

--[=[ 
	Iterates over all entities currently inside zones attached to this observer.
	Yields both the Entity and the specific Zone they are in. Safe to use while entities enter and leave,
	also when the loop yields.

	@method iterEntitiesInside
	@within Observer
	@return () -> (Entity?, Zone?)
]=]
function Observer.iterEntitiesInside(self: Types.InternalObserver): () -> (any?, Types.Zone?)
	return iterTracked(self, nil, false)
end

--[=[ 
	Iterates over all players currently inside zones attached to this observer.
	Yields both the Player and the specific Zone they are in. Safe to use while players enter and leave,
	also when the loop yields.

	@method iterPlayersInside
	@within Observer
	@return () -> (Player?, Zone?)
]=]
function Observer.iterPlayersInside(self: Types.InternalObserver): () -> (Player?, Types.Zone?)
	return iterTracked(self, nil, true)
end

--[=[ 
	Iterates over all entities currently inside a specific zone, or any zone of a Zones,
	attached to this observer. Safe to use while entities enter and leave, also when the loop yields.

	@method iterEntitiesInZone
	@within Observer
	@param zone Zone | Zones
	@return () -> Entity?
]=]
function Observer.iterEntitiesInZone(self: Types.InternalObserver, zone: Types.Zone | Types.Zones): () -> Types.Entity?
	local iterate = iterTracked(self, zoneIdsOf(zone), false)
	return function(): Types.Entity?
		return (iterate())
	end
end

--[=[ 
	Iterates over all players currently inside a specific zone, or any zone of a Zones,
	attached to this observer. Safe to use while players enter and leave, also when the loop yields.

	@method iterPlayersInZone
	@within Observer
	@param zone Zone | Zones
	@return () -> Player?
]=]
function Observer.iterPlayersInZone(self: Types.InternalObserver, zone: Types.Zone | Types.Zones): () -> Player?
	local iterate = iterTracked(self, zoneIdsOf(zone), true)
	return function(): Player?
		return (iterate())
	end
end

--[=[ 
	Fires when `destroy()` is called on the observer

	```lua
	local disconnect = myObserver:onDestroy(function()
		print('Observer was destroyed!')
	end)
	```

	@tag Event
	@method onDestroy
	@within Observer
	@param callback () -> ()
	@return () -> () -- Disconnect function
]=]
Observer.onDestroy = Destroyed.connect

--[=[ 
	Cleans up the observer, disables tracking, and unsubscribes it from all groups and zones.
	Destroying it again does nothing. Its other methods raise an error once it is destroyed.
	
	@tag Destructor
	@method destroy
	@within Observer
]=]
function Observer.destroy(self: Types.InternalObserver): ()
	if not Destroyed.begin(self) then
		return
	end

	Destroyed.fireCallbacks(self.onDestroyCallbacks)

	Wiring.removeObserver(self)
	Destroyed.finish(self)
end

return Observer
