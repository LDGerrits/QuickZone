--!native
--!strict

-- State shared across Core, and the read-only lookups on it.

local Types = require(script.Parent.Parent.Types)

local Registry = {}

Registry.nextZoneId = 1
Registry.nextObserverId = 1
Registry.nextGroupId = 1

Registry.groups = {} :: { [number]: Types.InternalGroup }

Registry.zoneIdToZoneObj = {} :: { [number]: Types.InternalZone }
Registry.autoSyncZones = {} :: { [number]: Types.InternalZone }

Registry.observers = {} :: { [number]: Types.InternalObserver }

Registry.slotObservers = {} :: { [number]: { number } }
Registry.slotSoleObserver = {} :: { [number]: number }
Registry.soleLists = {} :: { [number]: { number } }

local groups = Registry.groups
local slotObservers = Registry.slotObservers
local slotSoleObserver = Registry.slotSoleObserver

function Registry.isAttached(slot: number, observerId: number): boolean
	local sole = slotSoleObserver[slot]
	if sole then
		return sole == observerId
	end
	local attached = slotObservers[slot]
	return attached ~= nil and table.find(attached, observerId) ~= nil
end

function Registry.subscribes(observerId: number, groupId: number): boolean
	local group = groups[groupId]
	return group ~= nil and group.subscribers[observerId] == true
end

return Registry
