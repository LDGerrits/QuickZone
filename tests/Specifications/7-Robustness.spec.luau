--!strict
local CollectionService = game:GetService('CollectionService')
local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local ServerScriptService = game:GetService('ServerScriptService')

local TestFolder = ServerScriptService.Test
local TiniestFolder = TestFolder.Tiniest

local Util = require(TestFolder.Util)
local withCleanup = Util.withCleanup

local QuickZone = require(ReplicatedStorage.QuickZone)
local Types = require(ReplicatedStorage.QuickZone.Types)
local Entities = require(ReplicatedStorage.QuickZone.Core.Entities)
local Occupancy = require(ReplicatedStorage.QuickZone.Core.Occupancy)
local Registry = require(ReplicatedStorage.QuickZone.Core.Registry)
local Scheduler = require(ReplicatedStorage.QuickZone.Core.Scheduler)
local ZoneShapes = require(ReplicatedStorage.QuickZone.Core.ZoneShapes)
local Zone = QuickZone.Zone
local Group = QuickZone.Group
local Observer = QuickZone.Observer

type Tiniest = typeof(require(TiniestFolder.tiniest_for_roblox).configure({}))

local NAN = 0 / 0
local INF = math.huge
local AWAY = Vector3.new(0, 5000, 0)

type ZoneConfig = {
	cframe: CFrame,
	size: Vector3,
	shape: Types.ShapeType?,
	reference: (Attachment | BasePart | Bone)?,
	isDynamic: boolean?,
	metadata: any?,
	autoSync: boolean?,
}

local function cube(position: Vector3, size: number?): ZoneConfig
	return { cframe = CFrame.new(position), size = Vector3.one * (size or 10) }
end

local function refuses(text: string, fn: (...any) -> ...any, ...: any): boolean
	local ok, err = pcall(fn, ...)
	return not ok and string.find(tostring(err), text, 1, true) ~= nil
end

return function(Tiniest: Tiniest)
	local Describe = Tiniest.describe
	local Test = Tiniest.test
	local Expect = Tiniest.expect

	local player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()

	Describe('Callbacks that change what fired them', function()
		Test('A disconnect called twice leaves other connections of the same function in place.', function()
			withCleanup(function(track)
				local position = Vector3.new(-47600, 0, 41200)
				local entity = { Position = position }
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local zone = track(Zone.new(cube(position)))
				local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
				local enters, destroys = 0, 0
				local function onEnter()
					enters += 1
				end
				local function onDestroy()
					destroys += 1
				end
				local disconnectEnter = observer:onEnter(onEnter)
				observer:onEnter(onEnter)
				disconnectEnter()
				disconnectEnter()
				local disconnectDestroy = observer:onDestroy(onDestroy)
				observer:onDestroy(onDestroy)
				disconnectDestroy()
				disconnectDestroy()

				QuickZone:update(1)
				observer:destroy()

				Expect(enters).is(1)
				Expect(destroys).is(1)
			end)
		end)

		Test(
			'An observer destroyed by an exit callback still tells every other exit callback, and its group cleanups run.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-41000, 0, 41000)
					local entity = { Position = position }
					local zone = track(Zone.new(cube(position)))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
					local events = {}
					observer:onExit(function()
						table.insert(events, 'destroy')
						observer:destroy()
					end)
					observer:onExit(function()
						table.insert(events, 'exit')
					end)
					observer:observe(function()
						return function()
							table.insert(events, 'observe cleanup')
						end
					end)
					observer:observeGroup(function()
						return function()
							table.insert(events, 'group cleanup')
						end
					end)
					observer:onGroupExit(function()
						table.insert(events, 'group exit')
					end)

					QuickZone:update(1)
					entity.Position = position + AWAY
					QuickZone:update(1)

					Expect(table.concat(events, ', ')).is('destroy, observe cleanup, exit, group cleanup, group exit')
				end)
			end
		)

		Test(
			'A zone destroyed by an enter callback hands the entry on to an overlapping zone, where later callbacks see it.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-41100, 0, 41000)
					local entity = { Position = position + AWAY }
					local zoneA = track(Zone.new(cube(position)))
					local zoneB = track(Zone.new(cube(position)))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer =
						track(Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false }))
					QuickZone:update(1)

					local destroyed: Types.Zone? = nil
					local function name(zone: any): string
						return if zone == destroyed then 'destroyed' else 'other'
					end
					local events = {}
					observer:onEnter(function(_, zone: Types.Zone)
						if not destroyed then
							destroyed = zone
							table.insert(events, 'destroy')
							zone:destroy()
						end
					end)
					observer:onTransition(function(_, zone)
						table.insert(events, `transition {name(zone)}`)
					end)
					observer:onEnter(function(_, zone)
						table.insert(events, `enter {name(zone)}`)
					end)
					observer:observe(function(_, zone)
						table.insert(events, `observe {name(zone)}`)
						return function()
							table.insert(events, 'cleanup')
						end
					end)

					entity.Position = position
					QuickZone:update(1)
					QuickZone:update(1)
					entity.Position = position + AWAY
					QuickZone:update(1)

					Expect(table.concat(events, ', ')).is(
						'destroy, transition other, enter other, observe other, cleanup'
					)
				end)
			end
		)

		Test('A listener that changes the entity during an event decides what later listeners get.', function()
			for _, groupObservers in { 'one observer', 'two observers' } do
				for _, case in { 'remove on enter', 'remove on transition', 'destroy zone on transition' } do
					withCleanup(function(track)
						local position = Vector3.new(-41150, 0, 41000)
						local target = position + Vector3.new(100, 0, 0)
						local entity = { Position = position + AWAY }
						local zoneA = track(Zone.new(cube(position)))
						local zoneB = track(Zone.new(cube(target)))
						local zoneC = track(Zone.new(cube(target)))
						local group = track(Group.new({ entities = { entity }, autoClean = false }))
						local observer =
							track(Observer.new({ zones = { zoneA, zoneB, zoneC }, groups = { group }, safety = false }))
						if groupObservers == 'two observers' then
							local far = track(Zone.new(cube(position - AWAY)))
							track(Observer.new({ zones = { far }, groups = { group }, safety = false }))
						end

						local acting = if case == 'remove on enter' then 'enter' else 'transition'
						local changed: Types.Zone? = nil
						local events = {}
						local function record(event: string, zone: any)
							local which = if zone == zoneA then 'A' elseif zone == changed then 'first' else 'other'
							table.insert(events, `{event} {which}`)
						end
						local function listen(event: string)
							local function connect(callback: Types.ObserverCallback)
								if event == 'enter' then
									observer:onEnter(callback)
								else
									observer:onTransition(callback)
								end
							end
							connect(function(_, zone: any)
								local fromA = zone == zoneA
								local acts = event == acting and not changed and fromA == (case == 'remove on enter')
								if acts then
									changed = zone
								end
								record(event, zone)
								if not acts then
									return
								end
								if case == 'destroy zone on transition' then
									zone:destroy()
								else
									group:remove(entity)
								end
							end)
							connect(function(_, zone)
								record(`later {event}`, zone)
							end)
						end
						listen('enter')
						listen('transition')
						observer:onExit(function(_, zone)
							record('exit', zone)
						end)

						entity.Position = position
						QuickZone:update(1)
						if case ~= 'remove on enter' then
							entity.Position = target
							QuickZone:update(1)
							QuickZone:update(1)
						end

						local expected = if case == 'remove on enter'
							then 'enter A, exit A'
							elseif
								case == 'remove on transition'
							then 'enter A, later enter A, transition first, exit first'
							else 'enter A, later enter A, transition first, transition other, later transition other'
						Expect(`{case}, {groupObservers}: {table.concat(events, ', ')}`).is(
							`{case}, {groupObservers}: {expected}`
						)
					end)
				end
			end
		end)

		Test('A cleanup returned after its entry has ended runs at once, and leaves the newer one in place.', function()
			for _, method in { 'observe', 'observeGroup' } do
				for _, ending in { 'exit', 'disconnect' } do
					withCleanup(function(track)
						local position = Vector3.new(-41175, 0, 41000)
						local entity = { Position = position + AWAY }
						local zone = track(Zone.new(cube(position)))
						local group = track(Group.new({ entities = { entity }, autoClean = false }))
						local observer: any = track(Observer.new({ zones = { zone }, groups = { group } }))
						local events = {}
						local held: thread? = nil
						local entries = 0
						local disconnect = observer[method](observer, function()
							entries += 1
							local entry = entries
							if entry == 1 then
								held = coroutine.running()
								coroutine.yield()
							end
							return function()
								table.insert(events, `cleanup {entry}`)
							end
						end)
						local function moveTo(target: Vector3)
							entity.Position = target
							QuickZone:update(1)
						end

						moveTo(position)
						if ending == 'exit' then
							moveTo(position + AWAY)
							moveTo(position)
						else
							disconnect()
						end
						table.insert(events, 'resume')
						task.spawn(held :: thread)
						table.insert(events, 'leave')
						moveTo(position + AWAY)

						local expected = if ending == 'exit'
							then 'resume, cleanup 1, leave, cleanup 2'
							else 'resume, cleanup 1, leave'
						Expect(`{method}, {ending}: {table.concat(events, ', ')}`).is(`{method}, {ending}: {expected}`)
					end)
				end
			end
		end)

		Test('A group cleanup that disconnects finishes before the next cleanup runs.', function()
			withCleanup(function(track)
				local position = Vector3.new(-41180, 0, 41000)
				local entity = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local first = track(Group.new({ entities = { entity }, autoClean = false }))
				local second = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { first, second } }))
				local events = {}
				local cleanups = 0
				local disconnect: () -> ()
				disconnect = observer:observeGroup(function()
					return function()
						cleanups += 1
						local cleanup = cleanups
						table.insert(events, `start {cleanup}`)
						disconnect()
						table.insert(events, `end {cleanup}`)
					end
				end)
				QuickZone:update(1)

				disconnect()

				Expect(table.concat(events, ', ')).is('start 1, end 1, start 2, end 2')
			end)
		end)

		Test('Callbacks connected while an event fires get the next event, not that one.', function()
			withCleanup(function(track)
				local position = Vector3.new(-41200, 0, 41000)
				local entity = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				local events = {}
				local connected = false
				observer:onEnter(function()
					table.insert(events, 'first')
					if not connected then
						connected = true
						observer:onEnter(function()
							table.insert(events, 'late')
						end)
					end
				end)
				observer:onEnter(function()
					table.insert(events, 'second')
				end)

				QuickZone:update(1)
				entity.Position = position + AWAY
				QuickZone:update(1)
				entity.Position = position
				QuickZone:update(1)

				Expect(table.concat(events, ', ')).is('first, second, first, second, late')
			end)
		end)

		Test('Connecting tens of thousands of callbacks stays fast, and each fires once.', function()
			withCleanup(function(track)
				local position = Vector3.new(-41300, 0, 41000)
				local entity = { Position = position + AWAY }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				QuickZone:update(1)

				local count = 0
				local function onEnter()
					count += 1
				end
				local disconnects = {}
				local start = os.clock()
				for i = 1, 50000 do
					disconnects[i] = observer:onEnter(onEnter)
				end
				local elapsed = os.clock() - start

				entity.Position = position
				QuickZone:update(1)
				local first = count

				for i = 1, 10 do
					disconnects[i]()
				end
				entity.Position = position + AWAY
				QuickZone:update(1)
				entity.Position = position
				QuickZone:update(1)

				Expect(if elapsed < 0.5 then 'fast' else string.format('%.2f s', elapsed)).is('fast')
				Expect(first).is(50000)
				Expect(count - first).is(49990)
			end)
		end)

		Test('Callbacks that disconnect themselves fire once each, also thousands of them on one event.', function()
			withCleanup(function(track)
				local position = Vector3.new(-47000, 0, 41000)
				local entity = { Position = position + AWAY }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				QuickZone:update(1)

				local COUNT = 4000
				local fired = 0
				for _ = 1, COUNT do
					local disconnect
					disconnect = observer:onEnter(function()
						fired += 1
						disconnect()
					end)
				end
				entity.Position = position
				local start = os.clock()
				QuickZone:update(1)
				local elapsed = os.clock() - start
				entity.Position = position + AWAY
				QuickZone:update(1)
				entity.Position = position
				QuickZone:update(1)

				Expect(fired).is(COUNT)
				Expect(#(observer :: any).enteredCallbacks).is(0)
				Expect(if elapsed < 0.05 then 'fast' else string.format('%.0f ms', elapsed * 1000)).is('fast')
			end)
		end)

		Test('Callbacks disconnected during an event are skipped for it, and the rest keep their order.', function()
			withCleanup(function(track)
				local position = Vector3.new(-47050, 0, 41000)
				local entity = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local results = {}
				for _, safety in { false, true } do
					local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = safety }))
					local events: { string } = {}
					local disconnectSecond, disconnectThird
					observer:onEnter(function()
						table.insert(events, 'first')
						disconnectSecond()
					end)
					disconnectSecond = observer:onEnter(function()
						table.insert(events, 'second')
					end)
					disconnectThird = observer:onEnter(function()
						table.insert(events, 'third')
						disconnectThird()
					end)
					observer:onEnter(function()
						table.insert(events, 'fourth')
					end)

					entity.Position = position
					QuickZone:update(1)
					table.insert(events, '|')
					entity.Position = position + AWAY
					QuickZone:update(1)
					entity.Position = position
					QuickZone:update(1)
					observer:destroy()
					entity.Position = position + AWAY
					table.insert(results, table.concat(events, ' '))
				end

				Expect(table.concat(results, ', ')).is(
					'first third fourth | first fourth, first third fourth | first fourth'
				)
			end)
		end)

		Test('An unsafe callback that yields holds updates back with one warning, and they resume after it.', function()
			withCleanup(function(track)
				local position = Vector3.new(-41400, 0, 41000)
				local entity = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				local resumed = false
				observer:onEnter(function()
					task.wait(0.1)
					resumed = true
				end)
				local exits = 0
				observer:onExit(function()
					exits += 1
				end)

				QuickZone:setEnabled(false)
				local ok, err = pcall(function()
					task.spawn(QuickZone.update, QuickZone, 1)
					local warnings = Util.captureWarnings(function()
						QuickZone:update(1)
						QuickZone:update(1)
					end)
					local waited = 0
					while not resumed and waited < 2 do
						waited += task.wait()
					end
					entity.Position = position + AWAY
					QuickZone:update(1)

					Expect(#warnings).is(1)
					Expect(string.find(warnings[1], 'yielded', 1, true) ~= nil).is_true()
					Expect(resumed).is_true()
					Expect(exits).is(1)
				end)
				QuickZone:setEnabled(true)
				if not ok then
					error(err, 0)
				end
			end)
		end)
	end)

	Describe('Zones going away', function()
		Test(
			'An entity in a destroyed zone moves to a zone made, attached or moved there since the last update.',
			function()
				withCleanup(function(track)
					local results = {}
					for i, how in { 'made', 'moved', 'made dynamic' } do
						local position = Vector3.new(-42000 + i * 100, 0, 41000)
						local entity = { Position = position }
						local zoneA = track(Zone.new(cube(position)))
						local far = track(Zone.new(cube(position + AWAY)))
						local group = track(Group.new({ entities = { entity }, autoClean = false }))
						local observer =
							track(Observer.new({ zones = { zoneA, far }, groups = { group }, safety = false }))
						QuickZone:update(1)

						local events = {}
						observer:onEnter(function()
							table.insert(events, 'enter')
						end)
						observer:onExit(function()
							table.insert(events, 'exit')
						end)
						observer:onTransition(function()
							table.insert(events, 'transition')
						end)

						if how == 'made' then
							observer:attach(track(Zone.new(cube(position))))
						elseif how == 'moved' then
							far:setCFrame(CFrame.new(position))
						else
							observer:attach(track(Zone.new({
								cframe = CFrame.new(position),
								size = Vector3.one * 10,
								isDynamic = true,
							})))
						end
						zoneA:destroy()
						QuickZone:update(1)
						table.insert(results, `{how}: {table.concat(events, ' ')}`)
					end

					Expect(table.concat(results, ', ')).is(
						'made: transition, moved: transition, made dynamic: transition'
					)
				end)
			end
		)

		Test(
			'Destroying a Zones whose zones overlap exits once, rather than moving through zones about to go.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-42500, 0, 41000)
					local entity = { Position = position }
					local parts = {}
					for _ = 1, 5 do
						table.insert(
							parts,
							track(Util.createPart({ CFrame = CFrame.new(position), Size = Vector3.one * 10 }))
						)
					end
					local zones = track(Zone.fromParts(parts))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer = track(Observer.new({ zones = { zones }, groups = { group }, safety = false }))
					QuickZone:update(1)

					local events = {}
					observer:onExit(function()
						table.insert(events, 'exit')
					end)
					observer:onTransition(function()
						table.insert(events, 'transition')
					end)
					zones:destroy()

					Expect(table.concat(events, ' ')).is('exit')
					Expect((next(Occupancy.zonesBeingDestroyed))).is(nil)
				end)
			end
		)

		Test('Destroying a Zones moves an entity to a zone of the observer outside it, once.', function()
			withCleanup(function(track)
				local position = Vector3.new(-42600, 0, 41000)
				local entity = { Position = position }
				local parts = {}
				for _ = 1, 3 do
					table.insert(
						parts,
						track(Util.createPart({ CFrame = CFrame.new(position), Size = Vector3.one * 10 }))
					)
				end
				local zones = track(Zone.fromParts(parts))
				local outside = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zones }, groups = { group }, safety = false }))
				QuickZone:update(1)
				observer:attach(outside)
				QuickZone:update(1)
				local before = observer:getZoneOfEntity(entity)

				local events = {}
				observer:onExit(function()
					table.insert(events, 'exit')
				end)
				observer:onTransition(function(_, zone)
					table.insert(events, if zone == outside then 'transition outside' else 'transition inside')
				end)
				zones:destroy()

				Expect(before ~= outside).is_true()
				Expect(table.concat(events, ' ')).is('transition outside')
				Expect(observer:getZoneOfEntity(entity)).is(outside)
			end)
		end)

		Test(
			'Destroying the folder of fromChildren or fromDescendants removes its zones, and their entities exit.',
			function()
				withCleanup(function(track)
					local results = {}
					for i, how in { 'fromChildren', 'fromDescendants' } do
						local position = Vector3.new(-42700 + i * 100, 0, 41000)
						local folder = track(Instance.new('Folder'))
						folder.Parent = workspace
						local holder = folder
						if how == 'fromDescendants' then
							holder = Instance.new('Folder')
							holder.Parent = folder
						end
						Util.createPart({ CFrame = CFrame.new(position), Size = Vector3.one * 10 }).Parent = holder
						local zones = track((Zone :: any)[how](folder))
						local entity = { Position = position }
						local group = track(Group.new({ entities = { entity }, autoClean = false }))
						local observer = track(Observer.new({ zones = { zones }, groups = { group }, safety = false }))
						local exits = 0
						observer:onExit(function()
							exits += 1
						end)
						QuickZone:update(1)
						local inside = #observer:getEntitiesInside()

						folder:Destroy()
						task.wait()
						QuickZone:update(1)
						table.insert(results, `{how}: {inside} in, {#zones:getZones()} zones, {exits} exit`)
					end

					Expect(table.concat(results, ', ')).is(
						'fromChildren: 1 in, 0 zones, 1 exit, fromDescendants: 1 in, 0 zones, 1 exit'
					)
				end)
			end
		)
	end)

	Describe('Values of the wrong type', function()
		Test('onDestroy refuses anything but a function, so destroy still cleans up.', function()
			withCleanup(function(track)
				local zone = track(Zone.new(cube(Vector3.new(-47100, 0, 41000))))
				local zones = track(Zone.fromParts({}))
				local group = track(Group.new())
				local observer = track(Observer.new({ zones = {}, groups = {} }))
				local refused = 0
				for _, object: any in { zone, zones, group, observer } do
					if refuses('function', object.onDestroy, object, 42) then
						refused += 1
					end
				end
				local zoneId, groupId, observerId = zone:getId(), group:getId(), observer:getId()
				zone:destroy()
				zones:destroy()
				group:destroy()
				observer:destroy()

				Expect(refused).is(4)
				Expect(Registry.zoneIdToZoneObj[zoneId]).is(nil)
				Expect(Registry.groups[groupId]).is(nil)
				Expect(Registry.observers[observerId]).is(nil)
			end)
		end)

		Test('Zone setters refuse wrong types and leave the zone as it was, so later changes still apply.', function()
			withCleanup(function(track)
				local position = Vector3.new(-43000, 0, 41000)
				local zone =
					track(Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10, isDynamic = true }))
				local refused = {}
				for _, case in
					{
						{ 'setCFrame', nil :: any },
						{ 'setCFrame', position :: any },
						{ 'setSize', 10 :: any },
						{ 'setSize', nil :: any },
						{ 'setPosition', CFrame.new() :: any },
						{ 'setReference', 'Part' },
					}
				do
					local method = case[1]
					if not pcall((zone :: any)[method], zone, case[2]) then
						table.insert(refused, method)
					end
				end

				local unchanged = zone:getCFrame() == CFrame.new(position)
					and zone:getSize() == Vector3.one * 10
					and zone:getReference() == nil
				local moved = position + Vector3.new(100, 0, 0)
				zone:setCFrame(CFrame.new(moved))
				zone:setSize(Vector3.one * 4)
				QuickZone:rebuild()

				Expect(table.concat(refused, ', ')).is(
					'setCFrame, setCFrame, setSize, setSize, setPosition, setReference'
				)
				Expect(unchanged).is_true()
				Expect(zone:isPointInside(moved + Vector3.new(1.9, 0, 0))).is_true()
				Expect(zone:isPointInside(moved + Vector3.new(2.1, 0, 0))).is(false)
				Expect(table.find(QuickZone:getZonesAtPoint(moved), zone) ~= nil).is_true()
			end)
		end)

		Test('Zone constructors refuse bad input before taking a slot.', function()
			withCleanup(function()
				local position = Vector3.new(-43100, 0, 41000)
				local function used(): number
					return ZoneShapes.zoneSlotCount - #ZoneShapes.freeZoneSlots
				end
				local before = used()
				local zoneCount = #QuickZone:getZones()

				local refusals = {
					refuses(
						'reference',
						Zone.new,
						{ cframe = CFrame.new(position), size = Vector3.one, reference = 'Part' }
					),
					refuses('config', Zone.new, nil),
					refuses('BasePart', Zone.fromPart, nil),
					refuses('BasePart', Zone.fromPart, Instance.new('Folder')),
				}

				Expect(table.find(refusals, false)).is(nil)
				Expect(used()).is(before)
				Expect(#QuickZone:getZones()).is(zoneCount)
			end)
		end)

		Test('Flags given as non-booleans count as true or false, and keep the observers working.', function()
			withCleanup(function(track)
				local position = Vector3.new(-43200, 0, 41000)
				local entity = { Position = position }
				local static = track(Zone.new(cube(position + AWAY)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { static }, groups = { group } }))

				static:setDynamic(nil :: any)
				local dynamic =
					track(Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10, isDynamic = true }))
				observer:attach(dynamic)
				QuickZone:update(1)
				local entered = #observer:getEntitiesInside()

				static:setDynamic(1 :: any)
				local truthy = static:isDynamic()

				observer:setEnabled(nil :: any)
				QuickZone:update(1)
				local disabled = not observer:isEnabled() and #observer:getEntitiesInside() == 0
				observer:setSafety(nil :: any)

				Expect(static:isDynamic() == truthy and truthy).is(true)
				Expect(entered).is(1)
				Expect(disabled).is_true()
				Expect(observer:isSafe()).is(false)
			end)
		end)

		Test('Every callback method refuses what is not a function when it is connected.', function()
			withCleanup(function(track)
				local observer = track(Observer.new({ zones = {}, groups = {} }))
				local accepted = {}
				for _, method in
					{
						'observe',
						'onEnter',
						'onExit',
						'observePlayer',
						'onPlayerEnter',
						'onPlayerExit',
						'observeGroup',
						'onGroupEnter',
						'onGroupExit',
						'onTransition',
						'onPlayerTransition',
						'onDestroy',
					}
				do
					if not refuses('callback', (observer :: any)[method], observer, nil) then
						table.insert(accepted, method)
					end
				end

				Expect(table.concat(accepted, ', ')).is('')
			end)
		end)

		Test('attach and detach take only a Zone or Zones, and refuse an Observer or Group.', function()
			withCleanup(function(track)
				local observer = track(Observer.new({ zones = {}, groups = {} }))
				local other = track(Observer.new({ zones = {}, groups = {} }))
				local group = track(Group.new())

				Expect(refuses('Zone', observer.attach, observer, other)).is_true()
				Expect(refuses('Zone', observer.detach, observer, other)).is_true()
				Expect(refuses('Zone', observer.attach, observer, group)).is_true()
				Expect(refuses('Zone', observer.attach, observer, {})).is_true()
				Expect(refuses('Zone', observer.getEntitiesInZone, observer, other)).is_true()
				Expect(#observer:getZones()).is(0)
				Expect(#other:getZones()).is(0)
			end)
		end)

		Test(
			'Detaching a destroyed zone and unsubscribing a destroyed group do nothing, also from callbacks.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-43300, 0, 41000)
					local entity = { Position = position }
					local zone = track(Zone.new(cube(position)))
					local zones = track(Zone.fromParts({ track(Util.createPart({ CFrame = CFrame.new(position) })) }))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer =
						track(Observer.new({ zones = { zone, zones }, groups = { group }, safety = false }))
					QuickZone:update(1)

					local fromCallback: { boolean } = {}
					observer:onExit(function()
						table.insert(fromCallback, (pcall(observer.unsubscribe, observer, group)))
						table.insert(fromCallback, (pcall(observer.detach, observer, zone)))
					end)
					zone:destroy()
					group:destroy()
					zones:destroy()

					Expect(pcall(observer.detach, observer, zone)).is_true()
					Expect(pcall(observer.detach, observer, zones)).is_true()
					Expect(pcall(observer.unsubscribe, observer, group)).is_true()
					Expect(#fromCallback).is(2)
					Expect(table.find(fromCallback, false)).is(nil)
					local warnings = Util.captureWarnings(function()
						observer:subscribe(group)
					end)
					Expect(#warnings).is(1)
					Expect(#observer:getGroups()).is(0)
				end)
			end
		)

		Test(
			'A zone with an infinite size, like a kill plane, is found by queries and observers everywhere on it.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-43400, -2000, 41000)
					local flat = track(Zone.new({ cframe = CFrame.new(position), size = Vector3.new(INF, 10, INF) }))
					local turned = track(Zone.new({
						cframe = CFrame.new(position - Vector3.new(0, 100, 0)) * CFrame.Angles(0, math.pi / 4, 0),
						size = Vector3.new(INF, 10, INF),
					}))
					local small = track(Zone.new(cube(position + Vector3.new(0, 300, 0))))
					local far = position + Vector3.new(1e5, 0, -1e5)
					local entity = { Position = far }
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer =
						track(Observer.new({ zones = { flat, turned }, groups = { group }, safety = false }))
					QuickZone:update(1)
					local inFlat = observer:getZoneOfEntity(entity) == flat
					entity.Position = far - Vector3.new(0, 100, 0)
					QuickZone:update(1)
					local inTurned = observer:getZoneOfEntity(entity) == turned
					entity.Position = far + Vector3.new(0, 20, 0)
					QuickZone:update(1)

					Expect(inFlat).is_true()
					Expect(inTurned).is_true()
					Expect(observer:getZoneOfEntity(entity)).is(nil)
					Expect(table.find(QuickZone:getZonesAtPoint(far), flat) ~= nil).is_true()
					Expect(table.find(QuickZone:getZonesAtPoint(position + Vector3.new(0, 300, 0)), small) ~= nil).is_true()
					Expect(#QuickZone:getZonesAtPoint(position + Vector3.new(0, 50, 0))).is(0)
				end)
			end
		)

		Test('An infinitely long Cylinder contains the points along its axis.', function()
			withCleanup(function(track)
				local position = Vector3.new(-47200, -2000, 41000)
				local pole = track(Zone.new({
					cframe = CFrame.new(position),
					size = Vector3.new(INF, 10, 10),
					shape = 'Cylinder',
				}))
				local entity = { Position = position + Vector3.new(1e5, 4, 0) }
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { pole }, groups = { group } }))
				QuickZone:update(1)

				Expect(pole:isPointInside(position)).is_true()
				Expect(pole:isPointInside(position - Vector3.new(1e5, 0, 4))).is_true()
				Expect(pole:isPointInside(position + Vector3.new(0, 6, 0))).is(false)
				Expect(observer:getZoneOfEntity(entity)).is(pole)
			end)
		end)

		Test(
			'An infinite zone leaves its tree a finite cost, so the tree is still rebuilt once it degrades.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-47250, -2000, 41000)
					track(
						Zone.new({ cframe = CFrame.new(position), size = Vector3.new(INF, 10, INF), isDynamic = true })
					)
					track(
						Zone.new({ cframe = CFrame.new(position), size = Vector3.new(INF, 0, INF), isDynamic = true })
					)
					for i = 1, 4 do
						track(Zone.new({
							cframe = CFrame.new(position + Vector3.new(i * 30, 50, 0)),
							size = Vector3.one,
							isDynamic = true,
						}))
					end
					QuickZone:update(0)

					Expect(ZoneShapes.dynamicTree.cost < INF).is_true()
				end)
			end
		)

		Test('A kill plane does not slow down queries for the other zones.', function()
			withCleanup(function(track)
				local rng = Random.new(3)
				local origin = Vector3.new(-48000, 0, 48000)
				for _ = 1, 3000 do
					local offset = Vector3.new(rng:NextNumber(0, 3000), rng:NextNumber(0, 100), rng:NextNumber(0, 3000))
					track(Zone.new(cube(origin + offset, 8)))
				end
				local points = {}
				for _ = 1, 3000 do
					table.insert(
						points,
						origin + Vector3.new(rng:NextNumber(0, 3000), rng:NextNumber(0, 100), rng:NextNumber(0, 3000))
					)
				end
				local function fastestQueryTime(): number
					QuickZone:rebuild()
					local best = math.huge
					for _ = 1, 3 do
						local start = os.clock()
						for _, point in points do
							QuickZone:getZonesAtPoint(point)
						end
						best = math.min(best, os.clock() - start)
					end
					return best
				end

				local without = fastestQueryTime()
				track(
					Zone.new({ cframe = CFrame.new(origin - Vector3.new(0, 500, 0)), size = Vector3.new(INF, 10, INF) })
				)
				local with = fastestQueryTime()

				local ratio = with / without
				Expect(if ratio < 3 then 'about as fast' else string.format('%.1f times slower', ratio)).is(
					'about as fast'
				)
			end)
		end)

		Test(
			'Global settings refuse bad values without applying the others, and update takes a missing step.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-43500, 0, 41000)
					local entity = { Position = position + AWAY }
					local zone = track(Zone.new(cube(position)))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))

					local refusals = {
						refuses('autoSyncRate', QuickZone.setAutoSyncRate, QuickZone, NAN),
						refuses('autoSyncRate', QuickZone.setAutoSyncRate, QuickZone, 'fast'),
						refuses('frameBudget', QuickZone.setFrameBudget, QuickZone, 'fast'),
						refuses('frameBudget', QuickZone.setFrameBudget, QuickZone, 0),
						refuses('frameBudget', QuickZone.configure, QuickZone, { enabled = false, frameBudget = -1 }),
						refuses(
							'autoSyncRate',
							QuickZone.configure,
							QuickZone,
							{ enabled = false, autoSyncRate = NAN }
						),
					}
					QuickZone:setAutoSyncRate(-1)
					QuickZone:setAutoSyncRate(30)
					local missingStep = pcall(QuickZone.update, QuickZone, nil)

					entity.Position = position
					local waited = 0
					while #observer:getEntitiesInside() == 0 and waited < 1 do
						waited += task.wait()
					end

					Expect(table.find(refusals, false)).is(nil)
					Expect(missingStep).is_true()
					Expect(#observer:getEntitiesInside()).is(1)
				end)
			end
		)

		Test('Zones:sync follows the parts also when the zones are static.', function()
			withCleanup(function(track)
				local position = Vector3.new(-43600, 0, 41000)
				local part = track(Util.createPart({ CFrame = CFrame.new(position), Size = Vector3.one * 10 }))
				local zones = track(Zone.fromParts({ part }))
				local moved = position + Vector3.new(0, 100, 0)
				part.CFrame = CFrame.new(moved)
				zones:sync()

				Expect(zones:isDynamic()).is(false)
				Expect(zones:isPointInside(moved)).is_true()
				Expect(zones:isPointInside(position)).is(false)
			end)
		end)
	end)

	Describe('Iterators while their tables change', function()
		local function check(
			name: string,
			iterate: () -> () -> any,
			ours: { any },
			remove: (any) -> (),
			grow: () -> ()
		): string
			local isOurs = {}
			for _, item in ours do
				isOurs[item] = true
			end

			local nextItem = iterate()
			local seen = {}
			local first = nextItem()
			if first ~= nil then
				seen[first] = 1
			end
			local removed = {}
			local removedCount = 0
			local function take(item: any)
				removed[item] = true
				removedCount += 1
				remove(item)
			end
			if isOurs[first] then
				take(first)
			end
			for _, item in ours do
				if removedCount >= #ours // 2 then
					break
				elseif not seen[item] and not removed[item] then
					take(item)
				end
			end
			grow()

			local ok, err = pcall(function()
				while true do
					local item = nextItem()
					if item == nil then
						break
					end
					seen[item] = (seen[item] or 0) + 1
				end
			end)
			if not ok then
				return `{name}: {err}`
			end
			for _, item in ours do
				local count = seen[item] or 0
				if removed[item] and count ~= (if item == first then 1 else 0) then
					return `{name}: a removed item came`
				elseif not removed[item] and count ~= 1 then
					return `{name}: an item came {count} times`
				end
			end
			return `{name}: ok`
		end

		local origin = Vector3.new(-44000, 0, 41000)
		local function spot(i: number): Vector3
			return origin + Vector3.new(i * 20, 0, 0)
		end
		local function many(count: number, make: (number) -> ())
			for i = 1, count do
				make(i)
			end
		end

		Test('Group:iterEntities survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local group = track(Group.new({ autoClean = false }))
				local ours = {}
				for i = 1, 8 do
					local entity = { Position = spot(i) }
					group:add(entity)
					table.insert(ours, entity)
				end
				Expect(check(
					'Group:iterEntities',
					function()
						return group:iterEntities()
					end,
					ours,
					function(entity)
						group:remove(entity)
					end,
					function()
						many(300, function(i)
							group:add({ Position = spot(i) })
						end)
					end
				)).is('Group:iterEntities: ok')
			end)
		end)

		Test('QuickZone:iterEntities survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local group = track(Group.new({ autoClean = false }))
				local ours = {}
				for i = 1, 8 do
					local entity = { Position = spot(i) }
					group:add(entity)
					table.insert(ours, entity)
				end
				local entityCount = 0
				for _ in Entities.entityData do
					entityCount += 1
				end
				Expect(check(
					'QuickZone:iterEntities',
					function()
						return QuickZone:iterEntities()
					end,
					ours,
					function(entity)
						QuickZone:removeEntity(entity)
					end,
					function()
						many(math.max(300, entityCount * 2), function(i)
							group:add({ Position = spot(i) })
						end)
					end
				)).is('QuickZone:iterEntities: ok')
			end)
		end)

		Test('QuickZone:iterGroups survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local ours = {}
				for _ = 1, 8 do
					table.insert(ours, track(Group.new()))
				end
				Expect(check(
					'QuickZone:iterGroups',
					function()
						return QuickZone:iterGroups()
					end,
					ours,
					function(group)
						group:destroy()
					end,
					function()
						many(300, function()
							track(Group.new())
						end)
					end
				)).is('QuickZone:iterGroups: ok')
			end)
		end)

		Test('QuickZone:iterZones survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local ours = {}
				for i = 1, 8 do
					table.insert(ours, track(Zone.new(cube(spot(i), 1))))
				end
				Expect(check(
					'QuickZone:iterZones',
					function()
						return QuickZone:iterZones()
					end,
					ours,
					function(zone)
						zone:destroy()
					end,
					function()
						many(300, function(i)
							track(Zone.new(cube(spot(i), 1)))
						end)
					end
				)).is('QuickZone:iterZones: ok')
			end)
		end)

		Test('QuickZone:iterObservers survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local ours = {}
				for _ = 1, 8 do
					table.insert(ours, track(Observer.new({ zones = {}, groups = {} })))
				end
				Expect(check(
					'QuickZone:iterObservers',
					function()
						return QuickZone:iterObservers()
					end,
					ours,
					function(observer)
						observer:destroy()
					end,
					function()
						many(300, function()
							track(Observer.new({ zones = {}, groups = {} }))
						end)
					end
				)).is('QuickZone:iterObservers: ok')
			end)
		end)

		Test('QuickZone:iterGroupsOfEntity survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local entity = { Position = spot(1) }
				local ours = {}
				for _ = 1, 8 do
					table.insert(ours, track(Group.new({ entities = { entity }, autoClean = false })))
				end
				Expect(check(
					'QuickZone:iterGroupsOfEntity',
					function()
						return QuickZone:iterGroupsOfEntity(entity)
					end,
					ours,
					function(group)
						group:remove(entity)
					end,
					function()
						many(300, function()
							track(Group.new({ entities = { entity }, autoClean = false }))
						end)
					end
				)).is('QuickZone:iterGroupsOfEntity: ok')
			end)
		end)

		Test('QuickZone:iterZonesOfEntity survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local position = spot(40)
				local entity = { Position = position }
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local ours = {}
				for _ = 1, 8 do
					local zone = track(Zone.new(cube(position)))
					table.insert(ours, zone)
					track(Observer.new({ zones = { zone }, groups = { group } }))
				end
				QuickZone:update(1)
				Expect(check(
					'QuickZone:iterZonesOfEntity',
					function()
						return QuickZone:iterZonesOfEntity(entity)
					end,
					ours,
					function(zone)
						zone:destroy()
					end,
					function()
						many(100, function()
							track(Observer.new({ zones = { track(Zone.new(cube(position))) }, groups = { group } }))
						end)
						QuickZone:update(1)
					end
				)).is('QuickZone:iterZonesOfEntity: ok')
			end)
		end)

		Test('Observer:iterZones survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local observer = track(Observer.new({ zones = {}, groups = {} }))
				local ours = {}
				for i = 1, 8 do
					local zone = track(Zone.new(cube(spot(i), 1)))
					observer:attach(zone)
					table.insert(ours, zone)
				end
				Expect(check(
					'Observer:iterZones',
					function()
						return observer:iterZones()
					end,
					ours,
					function(zone)
						observer:detach(zone)
					end,
					function()
						many(300, function(i)
							observer:attach(track(Zone.new(cube(spot(i), 1))))
						end)
					end
				)).is('Observer:iterZones: ok')
			end)
		end)

		Test('Observer:iterGroups survives its table shrinking and growing during the loop.', function()
			withCleanup(function(track)
				local observer = track(Observer.new({ zones = {}, groups = {} }))
				local ours = {}
				for _ = 1, 8 do
					local group = track(Group.new())
					observer:subscribe(group)
					table.insert(ours, group)
				end
				Expect(check(
					'Observer:iterGroups',
					function()
						return observer:iterGroups()
					end,
					ours,
					function(group)
						group:destroy()
					end,
					function()
						many(300, function()
							observer:subscribe(track(Group.new()))
						end)
					end
				)).is('Observer:iterGroups: ok')
			end)
		end)

		for _, method in { 'iterZones', 'iterReferences' } do
			Test(`Zones:{method} survives its table shrinking and growing during the loop.`, function()
				withCleanup(function(track)
					local folder = track(Instance.new('Folder'))
					folder.Parent = workspace
					for i = 1, 8 do
						Util.createPart({ CFrame = CFrame.new(spot(i)) }).Parent = folder
					end
					local zones = track(Zone.fromChildren(folder))
					local ours = if method == 'iterZones' then zones:getZones() else zones:getReferences()
					Expect(check(
						`Zones:{method}`,
						function()
							return (zones :: any)[method](zones)
						end,
						ours,
						function(item)
							local part = if method == 'iterZones' then item:getReference() else item
							part:Destroy()
							Util.flush()
						end,
						function()
							many(300, function(i)
								Util.createPart({ CFrame = CFrame.new(spot(i)) }).Parent = folder
							end)
							Util.flush()
						end
					)).is(`Zones:{method}: ok`)
				end)
			end)
		end
	end)

	Describe('Entities that are also references', function()
		Test("An entity that is another entity's reference is found and removed as itself.", function()
			withCleanup(function(track)
				local position = Vector3.new(-45000, 0, 41000)
				local npc = { Position = position }
				local hitbox = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local npcs = track(Group.new({ entities = { npc }, autoClean = false }))
				local hitboxes = track(Group.new({ entities = { hitbox }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { npcs } }))
				QuickZone:setReference(hitbox, npc)
				QuickZone:update(1)

				local groupsOfNpc = QuickZone:getGroupsOfEntity(npc)
				local iterated = {}
				for group in QuickZone:iterGroupsOfEntity(npc) do
					table.insert(iterated, group)
				end

				Expect(npcs:contains(npc)).is_true()
				Expect(hitboxes:contains(npc)).is(false)
				Expect(#groupsOfNpc == 1 and groupsOfNpc[1] == npcs).is_true()
				Expect(#iterated == 1 and iterated[1] == npcs).is_true()
				Expect(observer:getZoneOfEntity(npc)).is(zone)
				Expect(QuickZone:getZonesOfEntity(npc)[1]).is(zone)
				Expect(QuickZone:iterZonesOfEntity(npc)()).is(zone)
				Expect(QuickZone:getEntityOfReference(npc)).is(hitbox)

				QuickZone:removeEntity(npc)
				Expect(#npcs:getEntities()).is(0)
				Expect(#hitboxes:getEntities()).is(1)
				Expect(hitboxes:getEntities()[1]).is(npc)
			end)
		end)

		Test(
			"A tag group adds the tagged instance itself, also when it is another entity's reference, and lets it go.",
			function()
				withCleanup(function(track)
					local position = Vector3.new(-45100, 0, 41000)
					local npc = track(Util.createPart({ CFrame = CFrame.new(position) }))
					local hitbox = track(Util.createPart({ CFrame = CFrame.new(position) }))
					track(Group.new({ entities = { hitbox }, autoClean = false }))
					QuickZone:setReference(hitbox, npc)
					local tag = `QuickZoneRobustness{math.random(1e9)}`
					local tagged = track(Group.fromTag(tag))

					CollectionService:AddTag(npc, tag)
					task.wait()
					local added = tagged:contains(npc) and not tagged:contains(hitbox)
					CollectionService:RemoveTag(npc, tag)
					task.wait()

					Expect(added).is_true()
					Expect(#tagged:getEntities()).is(0)
				end)
			end
		)

		Test('remove takes the same entity contains finds.', function()
			withCleanup(function(track)
				local position = Vector3.new(-47350, 0, 41000)
				local npc = { Position = position }
				local hitbox = { Position = position }
				local marked = { Position = position }
				local marker = {}
				local npcs = track(Group.new({ entities = { npc }, autoClean = false }))
				local hitboxes = track(Group.new({ entities = { hitbox, marked }, autoClean = false }))
				QuickZone:setReference(hitbox, npc)
				QuickZone:setReference(marked, marker)

				local containedNpc = hitboxes:contains(npc)
				hitboxes:remove(npc)
				local keptHitbox = hitboxes:contains(hitbox)
				local containedMarker = hitboxes:contains(marker)
				hitboxes:remove(marker)

				Expect(containedNpc).is(false)
				Expect(keptHitbox).is_true()
				Expect(containedMarker).is_true()
				Expect(hitboxes:contains(marked)).is(false)
				Expect(npcs:contains(npc)).is_true()
			end)
		end)

		Test('Adding nil to a group reports it and adds nothing.', function()
			withCleanup(function(track)
				local group = track(Group.new())
				Expect(pcall(group.add, group, nil)).is_true()
				Expect(pcall(group.addBulk, group, { nil, nil })).is_true()
				Expect(#group:getEntities()).is(0)
			end)
		end)
	end)

	Describe('Observers resolve priorities and rates at the extremes', function()
		Test('Infinite and negative priorities take entities in order.', function()
			withCleanup(function(track)
				local position = Vector3.new(-45200, 0, 41000)
				local entity = { Position = position }
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local zone = track(Zone.new(cube(position)))
				local observers = {}
				for _, priority in { -INF, -5, 0, 1e300, INF } do
					table.insert(
						observers,
						track(Observer.new({ zones = { zone }, groups = { group }, priority = priority }))
					)
				end
				local winners = {}
				for i = #observers, 1, -1 do
					QuickZone:update(1)
					for j = 1, i do
						if observers[j]:getZoneOfEntity(entity) then
							table.insert(winners, j)
						end
					end
					observers[i]:destroy()
				end

				Expect(table.concat(winners, ' ')).is('5 4 3 2 1')
			end)
		end)

		Test("An observer an entity lost earlier in the tick doesn't take it from a lower-priority one.", function()
			withCleanup(function(track)
				local position = Vector3.new(-47300, 0, 41000)
				local rateOfNoOtherTest = 37.25
				local trigger = { Position = position + AWAY }
				local entity = { Position = position + Vector3.new(100, 0, 0) }
				local triggers = track(Group.new({ entities = { trigger }, autoClean = false }))
				local low = track(Group.new({ autoClean = false }))
				local high = track(Group.new({ autoClean = false }))
				local function observer(at: Vector3, priority: number, group: any)
					local zone = track(Zone.new(cube(position + at)))
					return track(Observer.new({
						zones = { zone },
						groups = { group },
						priority = priority,
						updateRate = rateOfNoOtherTest,
						safety = false,
					}))
				end
				local triggerObserver = observer(Vector3.zero, 0, triggers)
				QuickZone:update(1)
				low:add(entity)
				high:add(entity)
				local lowObserver = observer(Vector3.new(100, 0, 0), 0, low)
				observer(Vector3.new(108, 0, 0), 10, high)
				QuickZone:update(1)

				local events = {}
				lowObserver:onExit(function()
					table.insert(events, 'exit')
				end)
				lowObserver:onEnter(function()
					table.insert(events, 'enter')
				end)
				triggerObserver:onEnter(function()
					high:remove(entity)
				end)
				trigger.Position = position
				entity.Position = position + Vector3.new(104, 0, 0)
				QuickZone:update(1)
				QuickZone:update(1)

				Expect(Scheduler.buckets[rateOfNoOtherTest][1]).is(trigger)
				Expect(table.concat(events, ' ')).is('')
				Expect(lowObserver:getZoneOfEntity(entity) ~= nil).is_true()
			end)
		end)

		Test('An entity watched at two rates is checked at the higher one.', function()
			withCleanup(function(track)
				local position = Vector3.new(-45300, 0, 41000)
				local entity = { Position = position + AWAY }
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local zone = track(Zone.new(cube(position)))
				local slow = track(Observer.new({ zones = { zone }, groups = { group }, updateRate = 1 }))
				track(Observer.new({ zones = { zone }, groups = { group }, updateRate = 60, priority = -1 }))
				QuickZone:update(1)

				entity.Position = position
				QuickZone:update(1 / 60)
				Expect(slow:getZoneOfEntity(entity)).is(zone)
			end)
		end)

		Test('Taking an entity out of its bucket twice leaves the other entities in it.', function()
			withCleanup(function(track)
				local rateOfNoOtherTest = 41.5
				local position = Vector3.new(-45350, 0, 41000)
				local first = { Position = position }
				local second = { Position = position }
				local group = track(Group.new({ entities = { first, second }, autoClean = false }))
				local zone = track(Zone.new(cube(position)))
				track(Observer.new({ zones = { zone }, groups = { group }, updateRate = rateOfNoOtherTest }))
				QuickZone:update(1)

				local data = Entities.entityData[first]
				Scheduler.leaveBucket(first, data)
				Scheduler.leaveBucket(first, data)

				local bucket = Scheduler.buckets[rateOfNoOtherTest]
				Expect(data.bucketIndex).is(0)
				Expect(#bucket).is(1)
				Expect(bucket[1]).is(second)
				Expect(Entities.entityData[second].bucketIndex).is(1)
			end)
		end)
	end)

	Describe('Zones moving between trees from callbacks', function()
		Test(
			'A zone made dynamic and rebuilt from a callback in the middle of a tick is found by later entities.',
			function()
				withCleanup(function(track)
					local rateOfNoOtherTest = 38.75
					local position = Vector3.new(-45400, 0, 41000)
					local target = position + Vector3.new(100, 0, 0)
					local a = { Position = position + AWAY }
					local b = { Position = position + AWAY }
					local zone = track(Zone.new(cube(position)))
					local keepStatic = track(Zone.new(cube(position + Vector3.new(0, 500, 0))))
					local trigger = track(Zone.new(cube(target)))
					local group = track(Group.new({ entities = { a, b }, autoClean = false }))
					local watcher = track(Observer.new({
						zones = { zone, keepStatic },
						groups = { group },
						updateRate = rateOfNoOtherTest,
					}))
					local switcher = track(Observer.new({
						zones = { trigger },
						groups = { group },
						updateRate = rateOfNoOtherTest,
						safety = false,
					}))
					QuickZone:update(1)

					switcher:onEnter(function()
						if not zone:isDynamic() then
							zone:setDynamic(true)
							QuickZone:rebuild()
						end
					end)
					local bucket = Scheduler.buckets[rateOfNoOtherTest] :: { { Position: Vector3 } }
					bucket[1].Position = target
					bucket[2].Position = position
					for _ = 1, 3 do
						QuickZone:update(1)
					end

					Expect(#watcher:getEntitiesInside()).is(1)
				end)
			end
		)
	end)

	Describe('Shapes against the engine', function()
		Test('Every part shape holds the points the engine says the part holds.', function()
			withCleanup(function(track)
				local rng = Random.new(31)
				local specs: { { any } } = {
					{ 'Block', 'Part', Enum.PartType.Block },
					{ 'Ball', 'Part', Enum.PartType.Ball },
					{ 'Cylinder', 'Part', Enum.PartType.Cylinder },
					{ 'Wedge', 'Part', Enum.PartType.Wedge },
					{ 'CornerWedge', 'Part', Enum.PartType.CornerWedge },
					{ 'WedgePart', 'WedgePart' },
					{ 'CornerWedgePart', 'CornerWedgePart' },
				}
				local results = {}
				for s, spec in specs do
					local mismatch: string? = nil
					local checked = 0
					for trial = 1, 3 do
						local properties: { [string]: any } = {
							Size = Vector3.new(rng:NextNumber(2, 20), rng:NextNumber(2, 20), rng:NextNumber(2, 20)),
							CFrame = CFrame.new(-46000 + s * 100, 200, 41000 + trial * 50) * CFrame.fromOrientation(
								rng:NextNumber(-3, 3),
								rng:NextNumber(-3, 3),
								rng:NextNumber(-3, 3)
							),
						}
						if spec[3] then
							properties.Shape = spec[3]
						end
						local part = track(Util.create({ className = spec[2], properties = properties })) :: BasePart
						local zone = track(Zone.fromPart(part))

						local function engineHolds(point: Vector3): boolean
							return (part:GetClosestPointOnSurface(point) - point).Magnitude < 1e-4
						end
						for _ = 1, 200 do
							local offset = Vector3.new(
								rng:NextNumber(-0.6, 0.6),
								rng:NextNumber(-0.6, 0.6),
								rng:NextNumber(-0.6, 0.6)
							)
							local point = part.CFrame * (offset * part.Size)
							local holds = engineHolds(point)
							-- Skipped within 0.02 studs of the surface, where float error may decide
							local clear = true
							for _, step in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do
								for _, sign in { 0.02, -0.02 } do
									clear = clear and engineHolds(point + step * sign) == holds
								end
							end
							if clear then
								checked += 1
								if zone:isPointInside(point) ~= holds then
									mismatch = mismatch or `{offset * part.Size} in {part.Size}, engine says {holds}`
								end
							end
						end
					end
					table.insert(
						results,
						`{spec[1]}: {mismatch or 'agrees'}{if checked < 300 then ' (too few points)' else ''}`
					)
				end

				Expect(table.concat(results, '\n')).is(table.concat({
					'Block: agrees',
					'Ball: agrees',
					'Cylinder: agrees',
					'Wedge: agrees',
					'CornerWedge: agrees',
					'WedgePart: agrees',
					'CornerWedgePart: agrees',
				}, '\n'))
			end)
		end)
	end)

	Describe('Queries see an object until its destroy ends', function()
		Test('iterZonesAtPoint finds a zone while it is destroyed, as getZonesAtPoint does.', function()
			withCleanup(function(track)
				local position = Vector3.new(-48000, 0, 41000)
				local zone = track(Zone.new(cube(position)))
				QuickZone:rebuild()
				local listed, iterated = false, false
				zone:onDestroy(function()
					listed = table.find(QuickZone:getZonesAtPoint(position), zone) ~= nil
					for found in QuickZone:iterZonesAtPoint(position) do
						iterated = iterated or found == zone
					end
				end)
				zone:destroy()

				Expect(listed).is_true()
				Expect(iterated).is_true()
			end)
		end)

		Test(
			'getEntitiesInZone lists the entities still in a zone being destroyed, as getZoneOfEntity does.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-48100, 0, 41000)
					local first = { Position = position }
					local second = { Position = position }
					local zone = track(Zone.new(cube(position)))
					local group = track(Group.new({ entities = { first, second }, autoClean = false }))
					local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
					QuickZone:update(1)
					local seen = {}
					observer:onExit(function(entity)
						local other = if entity == first then second else first
						local inside = observer:getZoneOfEntity(other) == zone
						local listed = table.find(observer:getEntitiesInZone(zone), other) ~= nil
						table.insert(seen, `{inside} {listed}`)
					end)
					zone:destroy()

					Expect(table.concat(seen, ', ')).is('true true, false false')
				end)
			end
		)

		Test("A zone's onDestroy callbacks run once its entities have exited.", function()
			withCleanup(function(track)
				local position = Vector3.new(-48700, 0, 41000)
				local entity = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				QuickZone:update(1)
				local order = {}
				observer:onExit(function()
					table.insert(order, 'exit')
				end)
				zone:onDestroy(function()
					table.insert(order, `destroy {observer:getZoneOfEntity(entity)}`)
				end)
				zone:destroy()

				Expect(table.concat(order, ', ')).is('exit, destroy nil')
			end)
		end)
	end)

	Describe('Objects being destroyed take on nothing new', function()
		Test('A zone takes in no entity from an update its own onDestroy callback runs.', function()
			withCleanup(function(track)
				local position = Vector3.new(-48800, 0, 41000)
				local entity = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				QuickZone:update(1)
				local entered = 0
				observer:onEnter(function()
					entered += 1
				end)
				group:add(entity)
				zone:onDestroy(function()
					QuickZone:update(1)
				end)
				zone:destroy()

				Expect(entered).is(0)
			end)
		end)

		Test('A Zones that an exit callback attaches to during its destroy keeps no hook on the observer.', function()
			withCleanup(function(track)
				local position = Vector3.new(-48200, 0, 41000)
				local part = track(Util.createPart({ Position = position, Size = Vector3.one * 10 }))
				local zones = track(Zone.fromParts({ part }))
				local entity = { Position = position }
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local watcher = track(Observer.new({ zones = { zones }, groups = { group } }))
				local latecomer = track(Observer.new({}))
				QuickZone:update(1)
				watcher:onExit(function()
					latecomer:attach(zones)
				end)

				local errors = Util.captureErrors(function()
					zones:destroy()
					latecomer:destroy()
				end)

				Expect(table.concat(errors, '\n')).is('')
			end)
		end)

		Test('An observer attaching to a Zones from its own onDestroy is not kept by the Zones.', function()
			withCleanup(function(track)
				local part = track(Util.createPart({ Position = Vector3.new(-48300, 0, 41000) }))
				local zones = track(Zone.fromParts({ part }))
				local observer = track(Observer.new({}))
				observer:onDestroy(function()
					observer:attach(zones)
				end)

				local errors = Util.captureErrors(function()
					observer:destroy()
					zones:getZones()[1]:destroy()
				end)

				Expect(table.concat(errors, '\n')).is('')
			end)
		end)

		Test('An observer subscribing a group from its own onDestroy does not see the group enter.', function()
			withCleanup(function(track)
				local position = Vector3.new(-48400, 0, 41000)
				local entity = { Position = position }
				local first = track(Group.new({ entities = { entity }, autoClean = false }))
				local second = track(Group.new({ entities = { entity }, autoClean = false }))
				local zone = track(Zone.new(cube(position)))
				local observer = track(Observer.new({ zones = { zone }, groups = { first } }))
				local entered = {}
				observer:onGroupEnter(function(group)
					table.insert(entered, if group == first then 'first' else 'second')
				end)
				QuickZone:update(1)
				observer:onDestroy(function()
					observer:subscribe(second)
				end)
				observer:destroy()

				Expect(table.concat(entered, ', ')).is('first')
			end)
		end)
	end)

	Describe('Players', function()
		local function waitForCharacter(): Model
			local character = player.Character
			while not (character and character:FindFirstChild('HumanoidRootPart')) do
				character = player.CharacterAdded:Wait()
				task.wait()
			end
			return character :: Model
		end

		Test('A HumanoidRootPart replaced by a new one added first keeps the player in its groups.', function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local group = track(Group.new({ entities = { player } }))
				local old = character:FindFirstChild('HumanoidRootPart') :: BasePart
				local before = group:contains(player)

				local new = old:Clone()
				new.Parent = character
				old:Destroy()
				task.wait()

				Expect(before).is_true()
				Expect(group:contains(player)).is_true()
				Expect(QuickZone:getEntityOfReference(player)).is(new)
				Expect(group:getEntities()[1]).is(player)
			end)
			player:LoadCharacterAsync()
		end)

		Test('An exit callback adding the player to a group while its part goes leaves that part out.', function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart
				local first = track(Group.new({ entities = { player }, autoClean = false }))
				local second = track(Group.new({ autoClean = false }))
				local zone = track(Zone.new(cube(hrp.Position, 50)))
				local observer = track(Observer.new({ zones = { zone }, groups = { first }, safety = false }))
				QuickZone:update(1)
				local wasInside = observer:getZoneOfPlayer(player) == zone
				observer:onExit(function(reference)
					if reference == player then
						second:add(player)
					end
				end)

				hrp.Parent = nil
				task.wait()
				local secondWhileGone = #second:getEntities()
				local groupsOfOld = #QuickZone:getGroupsOfEntity(hrp)

				player:LoadCharacterAsync()
				waitForCharacter()
				task.wait()

				Expect(wasInside).is_true()
				Expect(secondWhileGone).is(0)
				Expect(groupsOfOld).is(0)
				Expect(second:contains(player)).is_true()
				Expect(first:contains(player)).is_true()
			end)
		end)

		Test(
			'An exit callback adding the player back to a group that drops its part keeps the player in it.',
			function()
				for _, how in { 'clear', 'remove part' } do
					withCleanup(function(track)
						local character = waitForCharacter()
						local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart
						local group = track(Group.new({ entities = { player }, autoClean = false }))
						local zone = track(Zone.new(cube(hrp.Position, 50)))
						local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
						QuickZone:update(1)
						local wasInside = observer:getZoneOfPlayer(player) == zone
						local exits = 0
						observer:onExit(function(reference)
							if reference == player then
								exits += 1
								if exits == 1 then
									group:add(player)
								end
							end
						end)

						if how == 'clear' then
							group:clear()
						else
							group:remove(hrp)
						end
						QuickZone:update(1)

						Expect(wasInside).is_true()
						Expect(exits).is(1)
						Expect(group:contains(player)).is_true()
						Expect(group:getEntities()[1]).is(player)
						Expect(observer:getZoneOfPlayer(player)).is(zone)

						player:LoadCharacterAsync()
						local newHrp = waitForCharacter():FindFirstChild('HumanoidRootPart') :: BasePart
						task.wait()
						Expect(newHrp ~= hrp).is_true()
						Expect(QuickZone:getEntityOfReference(player)).is(newHrp)
						Expect(table.find(QuickZone:getGroupsOfEntity(newHrp), group) ~= nil).is_true()
						Expect(#group:getEntities()).is(1)
					end)
				end
			end
		)

		Test('Player transitions fire only for entities whose reference is the player.', function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart
				local position = Vector3.new(-47400, 0, 41000)
				local hitbox = { Position = position }
				local group = track(Group.new({ entities = { hitbox }, autoClean = false }))
				QuickZone:setReference(hitbox, hrp)
				local first = track(Zone.new(cube(position)))
				local second = track(Zone.new(cube(position + Vector3.new(8, 0, 0))))
				local observer = track(Observer.new({ zones = { first, second }, groups = { group }, safety = false }))
				local events = {}
				observer:onTransition(function(reference: Instance)
					table.insert(events, if reference == hrp then 'transition' else 'other')
				end)
				observer:onPlayerEnter(function()
					table.insert(events, 'player enter')
				end)
				observer:onPlayerTransition(function()
					table.insert(events, 'player transition')
				end)
				QuickZone:update(1)
				hitbox.Position = position + Vector3.new(12, 0, 0)
				QuickZone:update(1)

				Expect(table.concat(events, ', ')).is('transition')
			end)
		end)

		Test('A player without a character is still a member of the groups it was added to.', function()
			withCleanup(function(track)
				local character = waitForCharacter()
				track(Group.new({ entities = { player }, autoClean = false }))
				local group = track(Group.new({ autoClean = false }))
				character.Parent = nil
				task.wait()
				local away = QuickZone:getEntityOfReference(player)
				group:add(player)
				local contained = group:contains(player)
				local groups = QuickZone:getGroupsOfEntity(player)
				local iterated = {}
				for found in QuickZone:iterGroupsOfEntity(player) do
					table.insert(iterated, found)
				end
				character.Parent = workspace
				task.wait()

				Expect(away).is(nil)
				Expect(contained).is_true()
				Expect(table.find(groups, group) ~= nil).is_true()
				Expect(table.find(iterated, group) ~= nil).is_true()
				Expect(group:contains(player)).is_true()
			end)
		end)

		Test(
			'iterGroupsOfEntity finds the group of a player without a character while the group is destroyed.',
			function()
				withCleanup(function(track)
					local character = waitForCharacter()
					track(Group.new({ entities = { player }, autoClean = false }))
					local group = track(Group.new({ autoClean = false }))
					character.Parent = nil
					task.wait()
					group:add(player)
					local listed, iterated = false, false
					group:onDestroy(function()
						listed = table.find(QuickZone:getGroupsOfEntity(player), group) ~= nil
						for found in QuickZone:iterGroupsOfEntity(player) do
							iterated = iterated or found == group
						end
					end)
					group:destroy()
					character.Parent = workspace
					task.wait()

					Expect(listed).is_true()
					Expect(iterated).is_true()
				end)
			end
		)

		Test('A character that is not in the world is not tracked until it is.', function()
			withCleanup(function(track)
				waitForCharacter()
				local players = track(Group.players())
				local model = Instance.new('Model')
				local root = Instance.new('Part')
				root.Name = 'HumanoidRootPart'
				root.Anchored = true
				root.Parent = model

				player.Character = model
				task.wait()
				task.wait()
				local before = players:contains(root)
				local resolved = QuickZone:getEntityOfReference(player)
				model.Parent = workspace
				task.wait()
				local after = players:contains(root)
				model.Parent = nil
				task.wait()
				local removed = players:contains(root)
				player:LoadCharacterAsync()
				waitForCharacter()
				model:Destroy()

				Expect(before).is(false)
				Expect(resolved).is(nil)
				Expect(after).is(true)
				Expect(removed).is(false)
			end)
		end)

		Test('A character parked outside the workspace leaves its zones until it is back.', function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart
				local players = track(Group.players())
				task.wait()
				local zone = track(Zone.new(cube(hrp.Position, 2000)))
				local observer = track(Observer.new({ zones = { zone }, groups = { players }, safety = false }))
				local enters, exits = 0, 0
				observer:onPlayerEnter(function()
					enters += 1
				end)
				observer:onPlayerExit(function()
					exits += 1
				end)
				QuickZone:update(1)

				local seen = {}
				for _, storage in { game:GetService('ReplicatedStorage'), game:GetService('ServerStorage') } do
					character.Parent = storage
					task.wait()
					QuickZone:update(1)
					table.insert(seen, `{players:contains(player)} {players:contains(hrp)} {enters} {exits}`)
					character.Parent = workspace
					task.wait()
					QuickZone:update(1)
					table.insert(seen, `{players:contains(hrp)} {enters} {exits}`)
				end

				Expect(table.concat(seen, ', ')).is('true false 1 1, true 2 1, true false 2 2, true 3 2')
			end)
		end)

		Test('A root in a group of its own leaves as what it entered as when its player is parked.', function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart
				track(Group.players())
				task.wait()
				local direct = track(Group.new({ entities = { hrp }, autoClean = false }))
				local zone = track(Zone.new(cube(hrp.Position, 2000)))
				local observer = track(Observer.new({ zones = { zone }, groups = { direct }, safety = false }))
				local events = {}
				observer:onEnter(function(reference)
					table.insert(events, `enter {if reference == player then 'player' else 'part'}`)
				end)
				observer:onExit(function(reference)
					table.insert(events, `exit {if reference == player then 'player' else 'part'}`)
				end)
				QuickZone:update(1)

				character.Parent = game:GetService('ReplicatedStorage')
				task.wait()
				QuickZone:update(1)
				character.Parent = workspace
				task.wait()
				QuickZone:update(1)

				Expect(table.concat(events, ', ')).is('enter player, exit player, enter part, exit part, enter player')
			end)
		end)

		Test('A root also added to a group directly still reports its player when it is replaced.', function()
			withCleanup(function(track)
				local hrp = waitForCharacter():FindFirstChild('HumanoidRootPart') :: BasePart
				track(Group.players())
				-- Deferred signals bring the part in a step later
				task.wait()
				local direct = track(Group.new({ entities = { hrp } }))
				local zone = track(Zone.new(cube(hrp.Position, 2000)))
				local observer = track(Observer.new({ zones = { zone }, groups = { direct }, safety = false }))
				local enters, exits = 0, 0
				observer:onPlayerEnter(function()
					enters += 1
				end)
				observer:onPlayerExit(function()
					exits += 1
				end)
				QuickZone:update(1)

				player:LoadCharacterAsync()
				waitForCharacter()
				task.wait()
				task.wait()
				QuickZone:update(1)

				Expect(enters).is(1)
				Expect(exits).is(1)
				Expect(QuickZone:getReferenceOfEntity(hrp)).is(hrp)
				Expect(#direct:getEntities()).is(0)
			end)
		end)

		Test('A replaced root left in a group is a plain part there, not a second copy of its player.', function()
			withCleanup(function(track)
				local hrp = waitForCharacter():FindFirstChild('HumanoidRootPart') :: BasePart
				local position = hrp.Position
				track(Group.players())
				task.wait()
				local direct = track(Group.new({ entities = { hrp }, autoClean = false }))
				local zone = track(Zone.new(cube(position, 2000)))
				local observer = track(Observer.new({ zones = { zone }, groups = { direct }, safety = false }))
				local playerExits = 0
				observer:onPlayerExit(function()
					playerExits += 1
				end)
				QuickZone:update(1)

				player:LoadCharacterAsync()
				waitForCharacter()
				task.wait()
				task.wait()
				QuickZone:update(1)

				Expect(playerExits).is(1)
				Expect(QuickZone:getReferenceOfEntity(hrp)).is(hrp)
				Expect(#observer:getPlayersInside()).is(0)
				QuickZone:removeEntity(hrp)
				Expect(#direct:getEntities()).is(0)
			end)
		end)

		Test('A character taken out and put back at once keeps its player in an autoClean group.', function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local group = track(Group.new())
				group:add(player)
				task.wait()

				character.Parent = nil
				character.Parent = workspace
				task.wait()
				task.wait()

				Expect(group:contains(player)).is(true)
				Expect(#group:getEntities()).is(1)
			end)
		end)

		Test('removeEntity on a player in a managed group warns once and keeps it there.', function()
			withCleanup(function(track)
				waitForCharacter()
				local players = track(Group.players())
				local manual = track(Group.new({ entities = { player } }))
				task.wait()
				local warnings = Util.captureWarnings(function()
					QuickZone:removeEntity(player)
				end)
				local managed = 0
				for _, message in warnings do
					if string.find(message, 'Managed Group', 1, true) then
						managed += 1
					end
				end

				Expect(managed).is(1)
				Expect(players:contains(player)).is_true()
				Expect(manual:contains(player)).is(false)
			end)
		end)

		Test("setReference on a player's part keeps the player as its reference and warns.", function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart
				local group = track(Group.new({ entities = { player }, autoClean = false }))
				local warnings = Util.captureWarnings(function()
					QuickZone:setReference(hrp, 'hitbox')
					QuickZone:setReference(hrp, nil)
				end)

				Expect(#warnings).is(2)
				Expect(QuickZone:getReferenceOfEntity(hrp)).is(player)
				Expect(QuickZone:getEntityOfReference('hitbox')).is(nil)
				Expect(group:getEntities()[1]).is(player)
			end)
		end)

		Test("Removing a player's part from a group removes the player, so its next character stays out.", function()
			withCleanup(function(track)
				local character = waitForCharacter()
				local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart
				local group = track(Group.new({ entities = { player }, autoClean = false }))
				group:remove(hrp)
				local contained = group:contains(player)
				player:LoadCharacterAsync()
				waitForCharacter()
				task.wait()

				Expect(contained).is(false)
				Expect(group:contains(player)).is(false)
				Expect(#group:getEntities()).is(0)
			end)
		end)

		Test('A player removed from its last group is not followed into its next character.', function()
			withCleanup(function(track)
				waitForCharacter()
				local group = track(Group.new({ entities = { player }, autoClean = false }))
				group:remove(player)
				player:LoadCharacterAsync()
				local character = waitForCharacter()
				task.wait()
				local hrp = character:FindFirstChild('HumanoidRootPart') :: BasePart

				Expect(QuickZone:getEntityOfReference(player)).is(nil)
				Expect(QuickZone:getReferenceOfEntity(hrp)).is(hrp)
			end)
		end)
	end)

	Describe('Instance changes made from callbacks', function()
		Test(
			'Groups and containers follow parts a callback unparents, untags or adds, once the update is over.',
			function()
				withCleanup(function(track)
					local position = Vector3.new(-49000, 0, 41000)
					local tag = 'QZ_CALLBACK_CHANGES'
					local tagged = Util.createPart({ Position = position })
					tagged.Parent = workspace
					tagged:AddTag(tag)
					local plain = Util.createPart({ Position = position })
					plain.Parent = workspace
					track(tagged)
					track(plain)
					local folder = track(Instance.new('Folder'))
					folder.Parent = workspace
					local containerZones = track(Zone.fromChildren(folder))
					local byTag = track(Group.fromTag(tag))
					local clean = track(Group.new({ entities = { plain } }))
					local zone = track(Zone.new(cube(position)))
					local observer =
						track(Observer.new({ zones = { zone }, groups = { byTag, clean }, safety = false }))
					Util.flush()

					local added: BasePart? = nil
					local did = false
					observer:onEnter(function()
						if did then
							return
						end
						did = true
						plain.Parent = nil
						tagged:RemoveTag(tag)
						added = Util.createPart({ Position = position });
						(added :: BasePart).Parent = folder
					end)
					QuickZone:update(1)
					Util.flush()
					QuickZone:update(1)

					Expect(did).is(true)
					Expect(clean:contains(plain)).is(false)
					Expect(byTag:contains(tagged)).is(false)
					Expect(#containerZones:getZones()).is(1)
					Expect(containerZones:getZones()[1]:getReference()).is(added)
					Expect(#observer:getEntitiesInside()).is(0)
				end)
			end
		)
	end)

	Describe('Timing', function()
		Test('A few entities are checked at their update rate, not once every update.', function()
			local checksAtRatesOfNoOtherTest = { [7.5] = 8, [48.5] = 49 }
			for rate, checks in checksAtRatesOfNoOtherTest do
				withCleanup(function(track)
					local position = Vector3.new(-48700, 0, 41000)
					local reads = 0
					local entity: any = setmetatable({}, {
						__index = function(_, key): any
							if key == 'Position' then
								reads += 1
								return position
							end
							return nil
						end,
					})
					local zone = track(Zone.new(cube(position + AWAY)))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					track(Observer.new({ zones = { zone }, groups = { group }, updateRate = rate, safety = false }))

					reads = 0
					for _ = 1, 64 do
						QuickZone:update(1 / 64)
					end

					Expect(`{rate}: {reads}`).is(`{rate}: {checks}`)
				end)
			end
		end)

		Test('A frame budget that cuts updates short does not slow a bucket it skips below its rate.', function()
			withCleanup(function(track)
				local position = Vector3.new(-48750, 0, 41000)
				local zone = track(Zone.new(cube(position + AWAY)))
				local reads = {}
				local ratesOfNoOtherTest = { 9.5, 11.5 }
				for i, rate in ratesOfNoOtherTest do
					reads[i] = 0
					local entity: any = setmetatable({}, {
						__index = function(_, key): any
							if key == 'Position' then
								reads[i] += 1
								return position
							end
							return nil
						end,
					})
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					track(Observer.new({ zones = { zone }, groups = { group }, updateRate = rate, safety = false }))
				end

				QuickZone:setFrameBudget(1e-6)
				reads[1], reads[2] = 0, 0
				for _ = 1, 64 do
					QuickZone:update(1 / 64)
				end
				QuickZone:setFrameBudget(1)

				Expect(if reads[1] >= 9 and reads[2] >= 11 then 'kept' else `{reads[1]}, {reads[2]}`).is('kept')
			end)
		end)

		Test('Auto-sync keeps its rate when updates fall a little short of the interval.', function()
			withCleanup(function(track)
				local position = Vector3.new(-48800, 0, 41000)
				local part = Instance.new('Part')
				part.Anchored = true
				part.Position = position
				part.Parent = workspace
				track(part)
				local zone = track(Zone.fromPart(part, { autoSync = true }))
				QuickZone:setAutoSyncRate(64)

				local syncs = 0
				local last = zone:getCFrame()
				for i = 1, 64 do
					part.Position = position + Vector3.new(i, 0, 0)
					QuickZone:update(1 / 64 - 1 / 4096)
					if zone:getCFrame() ~= last then
						last = zone:getCFrame()
						syncs += 1
					end
				end
				QuickZone:setAutoSyncRate(30)

				Expect(syncs >= 62).is_true()
			end)
		end)

		Test('setReference with a Player warns and changes nothing.', function()
			withCleanup(function(track)
				local entity = { Position = Vector3.new(-48900, 0, 41000) }
				track(Group.new({ entities = { entity }, autoClean = false }))

				local warnings = Util.captureWarnings(function()
					QuickZone:setReference(entity, player)
				end)

				Expect(table.concat(warnings, ' | ')).is(
					"Cannot use a Player as an entity's reference. Ignoring request."
				)
				Expect(QuickZone:getReferenceOfEntity(entity) == entity).is_true()
			end)
		end)
	end)

	Describe('Destroyed objects', function()
		Test('A setter held from before an observer was destroyed still raises.', function()
			local observer: any = Observer.new({ zones = {}, groups = {} })
			local setters: { [string]: any } = {
				setEnabled = observer.setEnabled,
				setSafety = observer.setSafety,
				setPriority = observer.setPriority,
				setUpdateRate = observer.setUpdateRate,
				setPrecision = observer.setPrecision,
			}
			observer:destroy()

			for name, setter in setters do
				Expect(`{name} {refuses('as the object was destroyed', setter, observer, 1)}`).is(`{name} true`)
			end
		end)

		Test('Calling another method on a destroyed object says it was destroyed.', function()
			local zone = Zone.new({ cframe = CFrame.new(-48600, 0, 41000), size = Vector3.one * 4 })
			zone:destroy()

			local ok, err = pcall(function()
				zone:getPosition()
			end)

			Expect(ok).is(false)
			Expect(string.find(tostring(err), 'destroyed', 1, true) ~= nil).is_true()
		end)

		Test('A managed group refuses every change and warns each time.', function()
			withCleanup(function(track)
				local players = track(Group.players())
				local part = track(Util.createPart({ Position = Vector3.new(-48600, 0, 41000) }))
				local warnings = Util.captureWarnings(function()
					players:add(part)
					players:addBulk({ part })
					players:remove(player)
					players:removeBulk({ player })
					players:clear()
					players:setAutoClean(true)
				end)
				local refused = 0
				for _, message in warnings do
					if string.find(message, 'Managed Group', 1, true) then
						refused += 1
					end
				end

				Expect(refused).is(6)
				Expect(players:contains(part)).is(false)
			end)
		end)

		Test('A zone without a reference syncs nothing, without warning.', function()
			withCleanup(function(track)
				local zone = track(Zone.new({ cframe = CFrame.new(-48600, 0, 41000), size = Vector3.one * 4 }))
				local zones = track(Zone.fromParts({}))
				local warnings = Util.captureWarnings(function()
					zone:setAutoSync(true)
					zone:sync()
					zones:sync()
				end)

				Expect(#warnings).is(0)
				Expect(zone:getPosition()).is(Vector3.new(-48600, 0, 41000))
			end)
		end)
	end)

	Describe('Review of 1.6.0', function()
		Test("Updates go on after a tick's thread is killed inside an unsafe callback.", function()
			withCleanup(function(track)
				local position = Vector3.new(-48800, 0, 41000)
				local first = { Position = position }
				local second = { Position = position + AWAY }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { first, second }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				local stall = true
				local disconnects = {}
				for i = 1, 3 do
					disconnects[i] = observer:onEnter(function()
						if stall then
							task.wait(0.1)
						end
					end)
				end

				QuickZone:setEnabled(false)
				local ok, err = pcall(function()
					local thread = task.spawn(QuickZone.update, QuickZone, 1)
					task.cancel(thread)
					stall = false
					disconnects[1]()
					second.Position = position
					local warnings = Util.captureWarnings(function()
						QuickZone:update(1)
						QuickZone:update(1)
					end)
					disconnects[2]()

					Expect(#warnings).is(0)
					Expect(observer:getZoneOfEntity(second)).is(zone)
					Expect(#(observer :: any).enteredCallbacks).is(1)
				end)
				QuickZone:setEnabled(true)
				if not ok then
					error(err, 0)
				end
			end)
		end)

		Test('An entity leaves a block with a scaled CFrame as soon as it is outside it.', function()
			withCleanup(function(track)
				local position = Vector3.new(-49000, 0, 41000)
				local entity = { Position = position }
				local scaled = CFrame.new(position.X, position.Y, position.Z, 4, 0, 0, 0, 4, 0, 0, 0, 4)
				local zone = track(Zone.new({ cframe = scaled, size = Vector3.one * 8 }))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))

				QuickZone:update(1)
				entity.Position = position + Vector3.new(0.2, 0, 0)
				QuickZone:update(1)
				local inside = observer:getZoneOfEntity(entity)
				entity.Position = position + Vector3.new(1.5, 0, 0)
				QuickZone:update(1)

				Expect(inside).is(zone)
				Expect(zone:isPointInside(entity.Position)).is(false)
				Expect(observer:getZoneOfEntity(entity)).is(nil)
			end)
		end)

		Test('Observers and point queries find every point of a zone with short or skewed axes.', function()
			withCleanup(function(track)
				local position = Vector3.new(-49400, 0, 41000)
				local rotation = CFrame.Angles(0.3, 0.5, 0.7)
				local cases = {
					{
						cframe = CFrame.new(position.X, position.Y, position.Z, 0.5, 0, 0, 0, 0.5, 0, 0, 0, 0.5),
						shape = 'Block',
						offset = Vector3.new(1.8, 0, 0),
					},
					{
						cframe = CFrame.fromMatrix(position, Vector3.xAxis, Vector3.new(0.6, 0.8, 0), Vector3.zAxis),
						shape = 'Block',
						offset = Vector3.new(0, 1.2, 0),
					},
					{
						cframe = CFrame.new(position.X, position.Y, position.Z, 0.5, 0, 0, 0, 0.5, 0, 0, 0, 0.5)
							* rotation,
						shape = 'Ball',
						offset = Vector3.new(0.9, 0, 0),
					},
					{
						cframe = CFrame.new(position.X, position.Y, position.Z, 2, 0, 0, 0, 2, 0, 0, 0, 2) * rotation,
						shape = 'Ball',
						offset = Vector3.new(0.9, 0, 0),
					},
				}
				for i, case in cases do
					local entity = { Position = case.cframe.Position + case.offset + Vector3.new(0, 0, i * 50) }
					local zone = track(Zone.new({
						cframe = case.cframe + Vector3.new(0, 0, i * 50),
						size = Vector3.one * 2,
						shape = case.shape :: any,
					}))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))

					QuickZone:update(1)

					Expect(zone:isPointInside(entity.Position)).is(true)
					Expect(observer:getZoneOfEntity(entity)).is(zone)
					Expect(table.find(QuickZone:getZonesAtPoint(entity.Position), zone)).never_is(nil)
				end
			end)
		end)

		Test('An entity near a block with skewed axes is checked before it can reach the block.', function()
			withCleanup(function(track)
				local position = Vector3.new(-49600, 0, 41000)
				local right = Vector3.new(0.64, -0.6, 0.48)
				local up = Vector3.new(-0.07, -0.45, -0.89)
				local back = Vector3.new(-0.45, 0.77, -0.45)
				local cframe = CFrame.new(
					position.X,
					position.Y,
					position.Z,
					right.X,
					up.X,
					back.X,
					right.Y,
					up.Y,
					back.Y,
					right.Z,
					up.Z,
					back.Z
				)
				local start = position + Vector3.new(13.65, -7.03, 1.73)
				local goal = position + Vector3.new(6.5, 1.07, -3.66)
				local entity = { Position = start }
				local zone = track(Zone.new({
					cframe = cframe,
					size = Vector3.new(4.28, 5.92, 3.54),
				}))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))

				QuickZone:update(1)
				entity.Position = start + Vector3.new(0.2, 0, 0)
				QuickZone:update(1)
				local outside = observer:getZoneOfEntity(entity)
				entity.Position = goal
				QuickZone:update(1)

				Expect(outside).is(nil)
				Expect(zone:isPointInside(goal)).is(true)
				Expect(observer:getZoneOfEntity(entity)).is(zone)
			end)
		end)

		Test(
			'An entity near a block whose axes are nearly square to each other is checked before it can reach it.',
			function()
				withCleanup(function(track)
					-- Near the origin, where floats resolve the 2e-3 studs this turns on
					local position = Vector3.new(-1500, 500, -1500)
					local skew = 9.9e-5
					local alpha = math.sqrt(1 - skew)
					local common = 2 * alpha / 3 + (math.sqrt(alpha * alpha + 3 * skew) - alpha) / 3
					local right = Vector3.new(common - alpha, common, common)
					local up = Vector3.new(common, common - alpha, common)
					local back = Vector3.new(common, common, common - alpha)
					local cframe = CFrame.new(
						position.X,
						position.Y,
						position.Z,
						right.X,
						up.X,
						back.X,
						right.Y,
						up.Y,
						back.Y,
						right.Z,
						up.Z,
						back.Z
					)
					local corner = (up:Cross(back) + back:Cross(right) + right:Cross(up)) / right:Dot(up:Cross(back))
					local start = position + corner * 132
					local goal = position + corner * (100 - 1e-4)
					local entity = { Position = start + Vector3.new(0.2, 0, 0) }
					local zone = track(Zone.new({ cframe = cframe, size = Vector3.one * 200 }))
					local group = track(Group.new({ entities = { entity }, autoClean = false }))
					local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))

					QuickZone:update(1)
					entity.Position = start
					QuickZone:update(1)
					local outside = observer:getZoneOfEntity(entity)
					entity.Position = goal
					QuickZone:update(1)

					Expect(outside).is(nil)
					Expect(zone:isPointInside(goal)).is(true)
					Expect(observer:getZoneOfEntity(entity)).is(zone)
				end)
			end
		)

		Test('Zones:add leaves a dynamic, auto-synced zone as it is in a static container.', function()
			withCleanup(function(track)
				local position = Vector3.new(-49200, 0, 41000)
				local part = track(Util.createPart({ Position = position }))
				local zones = track(Zone.fromParts({}))
				local zone = track(Zone.fromPart(part, { isDynamic = true, autoSync = true }))
				local late = track(Zone.new(cube(position)));
				(zones :: any):add(zone)
				zones:setDynamic(true);
				(zones :: any):add(late)

				part.Position = position + AWAY
				QuickZone:update(1)

				Expect(zone:isDynamic()).is_true()
				Expect(zone:getPosition()).is(part.Position)
				Expect(late:isDynamic()).is_true()
			end)
		end)
		Test("Every observer catches up after a tick's thread is killed between two of them.", function()
			withCleanup(function(track)
				local position = Vector3.new(-49800, 0, 41000)
				local entity = { Position = position }
				local zone = track(Zone.new(cube(position)))
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local first = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				local second = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))
				local stall = true
				local function stallOnce()
					if stall then
						stall = false
						task.wait(0.1)
					end
				end
				first:onEnter(stallOnce)
				second:onEnter(stallOnce)

				QuickZone:setEnabled(false)
				local ok, err = pcall(function()
					local thread = task.spawn(QuickZone.update, QuickZone, 1)
					task.cancel(thread)
					QuickZone:update(1)
					QuickZone:update(1)

					Expect(first:getZoneOfEntity(entity)).is(zone)
					Expect(second:getZoneOfEntity(entity)).is(zone)
				end)
				QuickZone:setEnabled(true)
				if not ok then
					error(err, 0)
				end
			end)
		end)

		Test('A block whose CFrame repeats an axis is not trusted by its box alone.', function()
			withCleanup(function(track)
				local position = Vector3.new(-50000, 0, 41000)
				local degenerate = CFrame.new(position.X, position.Y, position.Z, 1, 1, 0, 0, 0, 0, 0, 0, 1)
				local zone = track(Zone.new({ cframe = degenerate, size = Vector3.one * 4 }))
				local far = position + Vector3.new(0, 0, 1000)
				local entity = { Position = far }
				local group = track(Group.new({ entities = { entity }, autoClean = false }))
				local observer = track(Observer.new({ zones = { zone }, groups = { group }, safety = false }))

				QuickZone:update(1)

				Expect(zone:isPointInside(far)).never_is_true()
				Expect(observer:getZoneOfEntity(entity)).is(nil)
				Expect(table.find(QuickZone:getZonesAtPoint(far), zone)).is(nil)
			end)
		end)
	end)

	Describe('Setup mistakes', function()
		local function errorOf(fn: () -> ()): string
			local ok, err = pcall(fn :: () -> ...any)
			return if ok then '' else tostring(err)
		end

		Test('A single zone or group where an array belongs is explained, not reported as a stray value.', function()
			withCleanup(function(track)
				local zone = track(Zone.new(cube(Vector3.new(-48000, 0, 40000))))
				local group = track(Group.new())

				local zonesMessage = errorOf(function()
					Observer.new({ zones = zone :: any })
				end)
				Expect(string.find(zonesMessage, 'array of Zones, got a Zone', 1, true) ~= nil).is(true)
				Expect(string.find(zonesMessage, 'zones = { ... }', 1, true) ~= nil).is(true)

				local groupsMessage = errorOf(function()
					Observer.new({ groups = group :: any })
				end)
				Expect(string.find(groupsMessage, 'array of Groups, got a Group', 1, true) ~= nil).is(true)
			end)
		end)

		Test('A wrong element names its position and what it is.', function()
			withCleanup(function(track)
				local zone = track(Zone.new(cube(Vector3.new(-48000, 0, 40000))))
				local group = track(Group.new())
				local part = track(Util.createPart())

				local swapped = errorOf(function()
					Observer.new({ zones = { zone, group :: any } })
				end)
				Expect(string.find(swapped, 'at zones[2], got a Group', 1, true) ~= nil).is(true)
				Expect(string.find(swapped, 'groups = { ... }', 1, true) ~= nil).is(true)

				local raw = errorOf(function()
					Observer.new({ zones = { part :: any } })
				end)
				Expect(string.find(raw, 'Zone.fromPart(part)', 1, true) ~= nil).is(true)

				local zoneAsGroup = errorOf(function()
					Observer.new({ groups = { zone :: any } })
				end)
				Expect(string.find(zoneAsGroup, 'Expected a Group at groups[1], got a Zone', 1, true) ~= nil).is(true)

				local observer = track(Observer.new({ zones = {}, groups = {} }))
				Expect(string.find(
					errorOf(function()
						observer:attach(group :: any)
					end),
					'got a Group',
					1,
					true
				) ~= nil).is(true)
				Expect(string.find(
					errorOf(function()
						observer:subscribe(zone :: any)
					end),
					'got a Zone',
					1,
					true
				) ~= nil).is(true)
			end)
		end)

		Test('Observer.new refuses a config that is not a table of options.', function()
			withCleanup(function(track)
				local zone = track(Zone.new(cube(Vector3.new(-48000, 0, 40000))))
				Expect(string.find(
					errorOf(function()
						Observer.new(zone :: any)
					end),
					'expects a config table',
					1,
					true
				) ~= nil).is(true)
				Expect(string.find(
					errorOf(function()
						Observer.new({ zone } :: any)
					end),
					'got an array',
					1,
					true
				) ~= nil).is(true)
			end)
		end)

		Test('Unknown options warn with the likely spelling and are otherwise ignored.', function()
			withCleanup(function(track)
				local zone = track(Zone.new(cube(Vector3.new(-48000, 0, 40000))))
				local group = track(Group.new())
				local created: { any } = {}
				local warnings = Util.captureWarnings(function()
					table.insert(
						created,
						Observer.new({ zone = { zone }, group = { group }, updaterate = 5, priorty = 1 } :: any)
					)
					table.insert(created, Group.new({ entity = {}, autoclean = true } :: any))
					table.insert(
						created,
						Zone.new({ cframe = CFrame.new(), size = Vector3.one, isdynamic = true } :: any)
					)
					table.insert(created, Zone.fromParts({}, { metadat = 1 } :: any))
				end)
				for _, object in created do
					track(object)
				end

				local text = table.concat(warnings, '\n')
				for _, expected in
					{
						"Observer.new ignores the unknown option 'zone'. Did you mean 'zones'?",
						"Observer.new ignores the unknown option 'group'. Did you mean 'groups'?",
						"Observer.new ignores the unknown option 'updaterate'. Did you mean 'updateRate'?",
						"Observer.new ignores the unknown option 'priorty'. Its options are: groups, zones, priority,",
						"Group.new ignores the unknown option 'autoclean'. Did you mean 'autoClean'?",
						"Zone.new ignores the unknown option 'isdynamic'. Did you mean 'isDynamic'?",
						"Zone.fromParts ignores the unknown option 'metadat'. Its options are: isDynamic, metadata, autoSync.",
					}
				do
					Expect(string.find(text, expected, 1, true) ~= nil).is(true)
				end
				Expect(created[1]:getZones()).is_a('table')
			end)
		end)

		Test('Each unknown option warns once, however many objects are made with it.', function()
			withCleanup(function(track)
				local warnings = Util.captureWarnings(function()
					for _ = 1, 5 do
						track(Group.new({ unknownOnlyHere = true } :: any))
					end
				end)
				Expect(#warnings).is(1)
			end)
		end)

		Test('Each call site of an unknown option is told once.', function()
			withCleanup(function(track)
				local warnings = Util.captureWarnings(function()
					track(Group.new({ unknownSiteA = true } :: any))
					track(Group.new({ unknownSiteA = true } :: any))
				end)
				Expect(#warnings).is(2)
			end)
		end)

		Test('An array given as options does not hide the other unknown options.', function()
			withCleanup(function(track)
				local part = track(Util.createPart())
				local short: any, long: any = { part }, { part, part }
				short.entites, long.entites = {}, {}
				local warnings = Util.captureWarnings(function()
					for _, config in { short, long } do
						track(Group.new(config))
					end
				end)
				local text = table.concat(warnings, '\n')
				Expect(
					string.find(text, "unknown option 'entites'. Its options are: entities, autoClean.", 1, true) ~= nil
				).is(true)
				Expect(#warnings).is(2)
			end)
		end)

		Test('False for zones, groups or entities means none, as before.', function()
			withCleanup(function(track)
				track(Observer.new({ zones = false :: any, groups = false :: any }))
				track(Group.new({ entities = false :: any }))
			end)
		end)

		Test('A destroyed zone is called destroyed.', function()
			withCleanup(function()
				local zone = Zone.new(cube(Vector3.new(-48000, 0, 40000)))
				zone:destroy()
				local message = errorOf(function()
					Observer.new({ zones = { zone } })
				end)
				Expect(string.find(message, 'at zones[1], got a destroyed object', 1, true) ~= nil).is(true)
			end)
		end)

		Test('A false config counts as no config.', function()
			withCleanup(function(track)
				local warnings = Util.captureWarnings(function()
					track(Group.new(false :: any))
					track(Observer.new(false :: any))
				end)
				Expect(#warnings).is(0)
			end)
		end)

		Test('Correct options never warn.', function()
			withCleanup(function(track)
				local zone = track(Zone.new(cube(Vector3.new(-48000, 0, 40000))))
				local group = track(Group.new())
				local warnings = Util.captureWarnings(function()
					track(Observer.new({
						zones = { zone },
						groups = { group },
						priority = 1,
						updateRate = 10,
						precision = 0.5,
						enabled = true,
						safety = false,
					}))
					track(Group.new({ entities = {}, autoClean = false }))
					track(Zone.fromParts({}, { isDynamic = true, metadata = 1, autoSync = false }))
				end)
				Expect(#warnings).is(0)
			end)
		end)

		Test('A group config that is an array, or entities that are not, explain what to write.', function()
			withCleanup(function(track)
				local part = track(Util.createPart())
				local warnings = Util.captureWarnings(function()
					track(Group.new({ part } :: any))
				end)
				Expect(string.find(table.concat(warnings, '\n'), 'ignores the entries of an array', 1, true) ~= nil).is(
					true
				)

				Expect(string.find(
					errorOf(function()
						Group.new({ entities = part :: any })
					end),
					'expects an array of entities',
					1,
					true
				) ~= nil).is(true)

				local group = track(Group.new())
				Expect(string.find(
					errorOf(function()
						group:addBulk(part :: any)
					end),
					'group:add(entity)',
					1,
					true
				) ~= nil).is(true)
				Expect(string.find(
					errorOf(function()
						Zone.fromParts(part :: any)
					end),
					'Zone.fromPart(part)',
					1,
					true
				) ~= nil).is(true)
			end)
		end)
	end)
end
