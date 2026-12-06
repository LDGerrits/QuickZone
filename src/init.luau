--!strict
-- QuickZone v1.6.0-beta.1
-- https://github.com/LDGerrits/QuickZone
-- MIT License, Copyright (c) 2026 Loek Gerrits
--[=[
	@class QuickZone
	A high-performance, physics-free spatial query library for Roblox.
	Maintain 60 FPS with 1M+ zones.
]=]

local Types = require(script.Types)
local Entities = require(script.Core.Entities)
local Groups = require(script.Core.Groups)
local References = require(script.Core.References)
local Registry = require(script.Core.Registry)
local Scheduler = require(script.Core.Scheduler)
local ZoneShapes = require(script.Core.ZoneShapes)
local Log = require(script.Utils.Log)
local Visualizer = require(script.Visualizer)
local WorldQueries = require(script.Classes.WorldQueries)

local isPlayer = References.isPlayer

local entityOf = References.entityOf

local groups = Registry.groups
local entityToReference = References.entityToReference

export type QuickZone = Types.QuickZone
export type Zone = Types.Zone
export type Zones = Types.Zones
export type Observer<T> = Types.Observer<T>
export type Group<T> = Types.Group<T>
export type Entity = Types.Entity

local QuickZone = {
	Zone = require(script.Classes.Zone) :: Types.ZoneClass,
	Observer = require(script.Classes.Observer) :: Types.ObserverClass,
	Group = require(script.Classes.Group) :: Types.GroupClass,
}

--[=[ 
	Configure the QuickZone settings. 

	```lua
	QuickZone:configure({
		enabled = true,
		autoSyncRate = 10,
		frameBudget = 0.5,
	})
	```

	@tag Chainable
	@method configure
	@within QuickZone
	@param config { enabled: boolean?, autoSyncRate: number?, frameBudget: number? }
	@return QuickZone
]=]
function QuickZone:configure(config: { enabled: boolean?, autoSyncRate: number?, frameBudget: number? }): QuickZone
	if type(config) ~= 'table' then
		Log.fatal('configure expects a config table, got %s.', nil, typeof(config))
	end
	if config.autoSyncRate ~= nil then
		Scheduler.checkAutoSyncRate(config.autoSyncRate)
	end
	if config.frameBudget ~= nil then
		local ms = config.frameBudget
		Scheduler.checkFrameBudget(if type(ms) == 'number' then ms / 1000 else ms)
	end

	if config.enabled ~= nil then
		self:setEnabled(config.enabled)
	end

	if config.autoSyncRate ~= nil then
		self:setAutoSyncRate(config.autoSyncRate)
	end

	if config.frameBudget ~= nil then
		self:setFrameBudget(config.frameBudget)
	end

	return self
end

--[=[ 
	Enables or disables automatic updating. If false, you must call `QuickZone:update(dt)` manually.

	@tag Chainable
	@method setEnabled
	@within QuickZone
	@param enabled boolean
	@return QuickZone
]=]
function QuickZone:setEnabled(enabled: boolean): QuickZone
	Scheduler.setEnabled(not not enabled)
	return self
end

--[=[ 
	Manually processes the spatial queries and trigger callbacks.
	This is only necessary if you disabled automatic updating.

	Called from inside a callback, while an update is running, it does nothing: its work is done by the next update.

	@tag Chainable
	@method update
	@within QuickZone
	@param dt number? -- Seconds since the last update. An update checks the share `updateRate * dt` of the entities, so left out (0) it checks only one per update rate
	@return QuickZone
]=]
function QuickZone:update(dt: number?): QuickZone
	Scheduler.update(dt)
	return self
end

--[=[ 
	Sets the automatic sync rate for zones with references. 
	This controls how often QuickZone checks the reference's position and updates the zone accordingly.

	@tag Chainable
	@method setAutoSyncRate
	@within QuickZone
	@param hz number -- Sync frequency in Hz. Set to 0 to disable auto-syncing.
	@return QuickZone	
]=]
function QuickZone:setAutoSyncRate(hz: number): QuickZone
	Scheduler.setAutoSyncRate(hz)
	return self
end

--[=[ 
	Instantly forces the internal trees to rebuild if any zones have been modified.

	This is only necessary if you have made manual changes to zones or references
	and want to ensure the changes take effect immediately. 
	Otherwise, the Scheduler will automatically rebuild the trees on the next update step.

	@tag Chainable
	@method rebuild
	@within QuickZone
	@return QuickZone
]=]
function QuickZone:rebuild(): QuickZone
	ZoneShapes.rebuildTrees()
	return self
end

--[=[ 
	Set a reference to an entity. If set, the callbacks will now pass the reference instead of the entity.
	
	```lua
	QuickZone:setReference(transformComponent, numberId)

	local entityGroup = QuickZone.Group.new({ entities = { transformComponent } })
	local observer = QuickZone.Observer.new({ groups = { entityGroup } })

	observer:onEnter(function(numberId, zone)
		print(tostring(numberId) .. " entered!")
	end)
	```

	:::info Lifetime
	The reference is forgotten once the entity leaves its last group, so set it again when you add the entity back.
	The `HumanoidRootPart` of a player QuickZone tracks keeps the player as its reference; setting another one is ignored.
	A `Player` cannot be the reference of another entity.
	:::

	@tag Chainable
	@method setReference
	@within QuickZone
	@param entity Entity
	@param reference any?
	@return QuickZone
]=]
function QuickZone:setReference(entity: Entity, reference: any?): QuickZone
	local oldReference = entityToReference[entity]

	if isPlayer(oldReference) then
		if reference ~= oldReference then
			Log.warn("Cannot change the reference of a player's HumanoidRootPart. Ignoring request.", nil)
		end
		return self
	end
	if isPlayer(reference) then
		Log.warn("Cannot use a Player as an entity's reference. Ignoring request.", nil)
		return self
	end
	References.link(entity, reference)
	return self
end

--[=[ 
	Sets the global execution budget for the Scheduler per frame in milliseconds.
	
	The Scheduler will 'dispatch' entity steps until this threshold is reached, 
	at which point it yields until the next frame to prevent render stutter.
	
	Defaults to 1ms.

	```lua
	-- Allow QuickZone to use up to 0.5ms of frame time
	QuickZone:setFrameBudget(0.5)
	```

	@tag Chainable
	@method setFrameBudget
	@within QuickZone
	@param ms number -- Time in milliseconds
	@return QuickZone
]=]
function QuickZone:setFrameBudget(ms: number): QuickZone
	Scheduler.setFrameBudget(if type(ms) == 'number' then ms / 1000 else ms)
	return self
end

--[=[
	Instantly and safely removes the entity from QuickZone. 
	It will be removed from all Groups, resolving any active Observers 
	and firing their `onExit` events. Managed groups (`Group.players`, `Group.fromTag`) keep it,
	and warn once, as they decide their own members.

	Accepts a Player, an entity, or the reference an entity was given with `setReference`.

	@tag Chainable
	@method removeEntity
	@within QuickZone
	@param entity any
	@return QuickZone
]=]
function QuickZone:removeEntity(entity: any): QuickZone
	local asked = {} :: { [any]: true }

	if isPlayer(entity) then
		for _, group in Groups.ofPlayer(entity) do
			asked[group] = true
			group:remove(entity)
		end
	end

	entity = entityOf(entity)

	local groupIds = Entities.groupsOf(entity)
	if not groupIds then
		return self
	end

	local idsToRemove = {}
	for groupId in groupIds do
		table.insert(idsToRemove, groupId)
	end

	local reference = entityToReference[entity]
	local target = if isPlayer(reference) then reference else entity
	for _, groupId in idsToRemove do
		local group = groups[groupId]
		if group and not asked[group] then
			group:remove(target)
		end
	end

	return self
end

--[=[ 
	Enables or disables visual rendering of all registered Zones.
	Static and Dynamic zones are colored differently based on their active status.

	@tag Chainable
	@method visualize
	@within QuickZone
	@param enabled boolean -- Whether to show the debug visuals.
	@return QuickZone
]=]
function QuickZone:visualize(enabled: boolean): QuickZone
	Visualizer.setEnabled(enabled)
	return self
end

for name, method in WorldQueries :: any do
	(QuickZone :: any)[name] = method
end

return QuickZone :: Types.QuickZone
