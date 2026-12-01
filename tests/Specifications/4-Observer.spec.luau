--!strict
local Players = game:GetService('Players')
local CollectionService = game:GetService('CollectionService')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local ServerScriptService = game:GetService('ServerScriptService')

local TestFolder = ServerScriptService.Test
local TiniestFolder = TestFolder.Tiniest

local Util = require(TestFolder.Util)

local QuickZone = require(ReplicatedStorage.QuickZone)
local Destroyed = require(ReplicatedStorage.QuickZone.Utils.Destroyed)
local Links = require(ReplicatedStorage.QuickZone.Core.Links)
local Memberships = require(ReplicatedStorage.QuickZone.Core.Memberships)
local Registry = require(ReplicatedStorage.QuickZone.Core.Registry)
local Routing = require(ReplicatedStorage.QuickZone.Core.Routing)
local ZoneShapes = require(ReplicatedStorage.QuickZone.Core.ZoneShapes)
local Zone = QuickZone.Zone
local Group = QuickZone.Group
local Observer = QuickZone.Observer

type Tiniest = typeof(require(TiniestFolder.tiniest_for_roblox).configure({}))

return function(Tiniest: Tiniest)
	local Describe = Tiniest.describe
	local Test = Tiniest.test
	local Expect = Tiniest.expect
	local CreatePart = Util.createPart
	local CreateParts = Util.createParts

	local player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
	local character = player.Character or player.CharacterAdded:Wait()

	Describe('Observer.new', function()
		Test('Each config field is properly set up.', function()
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({
				zones = { zone },
				groups = { group },
				priority = 5,
				updateRate = 30,
				precision = 0.5,
				enabled = false,
				safety = false,
			})

			Expect(#observer:getZones()).is(1)
			Expect(#observer:getGroups()).is(1)
			Expect(observer:getPriority()).is(5)
			Expect(observer:getUpdateRate()).is(30)
			Expect(observer:getPrecision()).is(0.5)
			Expect(observer:isEnabled()).never_is_true()
			Expect(observer:isSafe()).never_is_true()

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Defaults enabled to true and priority to 0.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new()
			local observer = Observer.new({ zones = { zone }, groups = { group } })

			Expect(observer:isEnabled()).is_true()
			Expect(observer:getPriority()).is(0)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:subscribe', function()
		Test('Subscribed group appears once.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new()
			local observer = Observer.new({ zones = { zone } })

			Expect(observer:subscribe(group)).is(observer)
			Expect(#observer:getGroups()).is(1)
			Expect(observer:getGroups()[1]).is(group)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)

		Test('Subscribing re-evaluates entities already inside an attached zone.', function()
			local enters = 0
			local lastEntity
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, safety = false })

			observer:onEnter(function(e)
				enters += 1
				lastEntity = e
			end)

			Expect(enters).is(0)

			observer:subscribe(group)
			QuickZone:update(1 / 10)

			Expect(enters).is(1)
			Expect(lastEntity).is(part)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test(
			'Subscribing re-evaluates entities that stand still and are already tracked by another observer.',
			function()
				local position = Vector3.new(-8000, 0, 8000)
				local entity = { Position = position }
				local group = Group.new({ entities = { entity }, autoClean = false })
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
				local elsewhere =
					Zone.new({ cframe = CFrame.new(position + Vector3.new(100, 0, 0)), size = Vector3.one * 10 })
				local tracker = Observer.new({ zones = { elsewhere }, groups = { group }, safety = false })
				local observer = Observer.new({ zones = { zone }, groups = {}, safety = false })
				QuickZone:update(1)
				QuickZone:update(1)

				local entered
				observer:onEnter(function(_, enteredZone)
					entered = enteredZone
				end)
				observer:subscribe(group)
				QuickZone:update(1)

				Expect(entered).is(zone)
				Expect(observer:getZoneOfEntity(entity)).is(zone)

				observer:destroy()
				tracker:destroy()
				group:destroy()
				zone:destroy()
				elsewhere:destroy()
			end
		)
	end)

	Describe('Observer:unsubscribe', function()
		Test('Unsubscribed group no longer appears.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new()
			local observer = Observer.new({ zones = { zone }, groups = { group } })

			Expect(observer:unsubscribe(group)).is(observer)
			Expect(#observer:getGroups()).is(0)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)

		Test('Exit fires for entities only tracked via the unsubscribed group.', function()
			local exits = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)

			Expect(exits).is(0)

			observer:unsubscribe(group)

			Expect(exits).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:attach', function()
		Test('Attached zone appears once.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local observer = Observer.new()

			Expect(observer:attach(zone)).is(observer)
			Expect(#observer:getZones()).is(1)
			Expect(observer:getZones()[1]).is(zone)

			observer:destroy()
			zone:destroy()
		end)

		Test('Inner zones added trigger onEnter for entities inside them.', function()
			local fires = 0
			local seenZone: QuickZone.Zone?
			local tag = 'QZ_FROM_TAG'
			local part = CreatePart()
			local entity = CreatePart({ CFrame = CFrame.new(500, 0, 0) })
			local zones = Zone.fromTag(tag)
			local group = Group.new({ entities = { entity } })
			local observer = Observer.new({ groups = { group }, safety = false })

			observer:attach(zones)
			observer:onEnter(function(_, z)
				fires += 1
				seenZone = z
			end)

			Expect(fires).is(0)

			part.CFrame = CFrame.new(500, 0, 0)
			CollectionService:AddTag(part, tag)
			task.wait()
			QuickZone:update(1 / 10)

			Expect(fires).is(1)
			Expect(seenZone).exists()
			Expect(zones:contains(seenZone :: QuickZone.Zone)).is_true()

			observer:destroy()
			group:destroy()
			zones:destroy()
			part:Destroy()
			entity:Destroy()
		end)

		Test('Attaching re-evaluates overlapping entities from already-subscribed groups.', function()
			local enters = 0
			local lastZone
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ groups = { group }, safety = false })

			observer:onEnter(function(_, z)
				enters += 1
				lastZone = z
			end)
			QuickZone:update(1 / 10)

			Expect(enters).is(0)

			observer:attach(zone)
			QuickZone:update(1 / 10)

			Expect(enters).is(1)
			Expect(lastZone).is(zone)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:detach', function()
		Test('Detached zone no longer appears in the list.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone } })

			Expect(observer:detach(zone)).is(observer)
			Expect(#observer:getZones()).is(0)
			observer:destroy()
			zone:destroy()
		end)

		Test('Detaching the only attached zone fires onExit for its entities.', function()
			local exits = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)

			Expect(exits).is(0)

			observer:detach(zone)
			QuickZone:update(1 / 10)

			Expect(exits).is(1)
			Expect(#observer:getEntitiesInside()).is(0)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:observe', function()
		Test('Enter runs the callback, exit runs the cleanup returned.', function()
			local entered, cleaned = 0, 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:observe(function()
				entered += 1
				return function()
					cleaned += 1
				end
			end)
			QuickZone:update(1 / 10)

			Expect(entered).is(1)
			Expect(cleaned).is(0)

			part.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(cleaned).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Disconnect runs cleanups for entities inside.', function()
			local cleaned = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			local disconnect = observer:observe(function()
				return function()
					cleaned += 1
				end
			end)

			QuickZone:update(1 / 10)

			Expect(cleaned).is(0)

			disconnect()

			Expect(cleaned).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Observer cleans up when a tagged container is destroyed.', function()
			local tag = 'QZ_FROM_TAG_OBSERVE_DESTROY'
			local model = Instance.new('Model')
			local part = CreatePart({ CFrame = CFrame.identity, Size = Vector3.one * 10 })

			part.Parent = model
			model.Parent = workspace
			CollectionService:AddTag(model, tag)

			local zones = Zone.fromTag(tag)
			local entity = CreatePart({ CFrame = CFrame.identity })
			local group = Group.new({ entities = { entity } })
			local observer = Observer.new({ zones = { zones }, groups = { group }, safety = false })

			local cleanedUp = false
			observer:observe(function()
				return function()
					cleanedUp = true
				end
			end)

			QuickZone:update(1 / 10)
			Expect(#observer:getEntitiesInside()).is(1)

			model:Destroy()
			task.wait()
			QuickZone:update(1 / 10)

			Expect(cleanedUp).is_true()
			Expect(#observer:getEntitiesInside()).is(0)

			observer:destroy()
			group:destroy()
			zones:destroy()
			entity:Destroy()
		end)
	end)

	Describe('Observer:onEnter', function()
		Test('Callback fires once when an entity enters an attached zone.', function()
			local enters = 0
			local lastEntity, lastZone
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onEnter(function(e, z)
				enters += 1
				lastEntity = e
				lastZone = z
			end)
			QuickZone:update(1 / 10)

			Expect(enters).is(1)
			Expect(lastEntity).is(part)
			Expect(lastZone).is(zone)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Calling the disconnect function prevents future onEnter callbacks.', function()
			local enters = 0
			local part = CreatePart({ CFrame = CFrame.new(100, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onEnter(function()
				enters += 1
			end)()
			part.CFrame = CFrame.identity
			QuickZone:update(1 / 10)

			Expect(enters).is(0)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Every connected callback fires for a single entry event.', function()
			local order = {}
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onEnter(function()
				table.insert(order, 'A')
			end)
			observer:onEnter(function()
				table.insert(order, 'B')
			end)
			observer:onEnter(function()
				table.insert(order, 'C')
			end)
			QuickZone:update(1 / 10)

			Expect(#order).is(3)
			Expect(order).has_value('A')
			Expect(order).has_value('B')
			Expect(order).has_value('C')

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Callback receives the mapped reference, not the raw entity, when one is set.', function()
			local firstArgs = {}
			local id = 'QZ_ON_ENTER_REF'
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new()
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			QuickZone:setReference(part, id)
			group:add(part)
			observer:onEnter(function(e)
				table.insert(firstArgs, e)
			end)
			QuickZone:update(1 / 10)

			Expect(#firstArgs).is(1)
			Expect(firstArgs[1]).is(id)

			QuickZone:setReference(part, nil)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Observer can safely destroy itself from inside its own onEnter callback.', function()
			local entered = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onEnter(function()
				entered += 1
				observer:destroy()
			end)
			QuickZone:update(1 / 10)

			Expect(entered).is(1)

			QuickZone:update(1 / 10)
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:onExit', function()
		Test('Callback fires when the entity leaves every attached zone.', function()
			local exits = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)

			Expect(exits).is(0)

			part.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(exits).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Calling the disconnect function prevents future onExit callbacks.', function()
			local exits = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function()
				exits += 1
			end)()
			part.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(exits).is(0)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Destroying a subscribed group fires onExit for every entity tracked through it.', function()
			local exited = {}
			local parts = CreateParts(3)
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = parts })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function(e)
				table.insert(exited, e)
			end)
			QuickZone:update(1 / 10)
			group:destroy()

			Expect(#exited).is(#parts)
			for _, part in parts do
				Expect(exited).has_value(part)
			end

			observer:destroy()
			zone:destroy()
			for _, part in parts do
				part:Destroy()
			end
		end)

		Test('Destroying an attached zone fires onExit for every entity tracked inside it.', function()
			local exits = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)
			zone:destroy()

			Expect(exits).is(1)

			observer:destroy()
			group:destroy()
			part:Destroy()
		end)

		Test('Destroying a zone exits exactly the entities in it, for each observer that placed them there.', function()
			local origin = Vector3.new(4000, 0, -4000)
			local away = origin + Vector3.new(100, 0, 0)
			local stays = { Position = origin }
			local joins = { Position = away }
			local leaves = { Position = origin }
			local elsewhere = { Position = away }
			local group = Group.new({ entities = { stays, joins, leaves, elsewhere }, autoClean = false })

			local zone = Zone.new({ cframe = CFrame.new(origin), size = Vector3.one * 10 })
			local other = Zone.new({ cframe = CFrame.new(away), size = Vector3.one * 10 })
			local observers = {
				Observer.new({ zones = { zone, other }, groups = { group }, safety = false }),
				Observer.new({ zones = { zone }, groups = { group }, safety = false }),
				Observer.new({ zones = { zone }, groups = { group }, safety = false }),
			}
			QuickZone:update(1)

			-- One entity joins, one leaves, and the third observer detaches
			joins.Position = origin
			leaves.Position = away
			observers[3]:detach(zone)
			QuickZone:update(1)

			local exited = { {}, {}, {} }
			local disconnects = {}
			for index, observer in observers do
				disconnects[index] = observer:onExit(function(entity, exitedZone)
					exited[index][entity] = exitedZone
				end)
			end
			zone:destroy()
			for _, disconnect in disconnects do
				disconnect()
			end

			for index = 1, 2 do
				Expect(exited[index][stays]).is(zone)
				Expect(exited[index][joins]).is(zone)
				Expect(exited[index][leaves]).is(nil)
				Expect(exited[index][elsewhere]).is(nil)
			end
			Expect((next(exited[3]))).is(nil)
			Expect(observers[1]:getZoneOfEntity(leaves)).is(other)
			Expect(observers[1]:getZoneOfEntity(elsewhere)).is(other)
			Expect(observers[2]:getZoneOfEntity(stays)).is(nil)

			for _, observer in observers do
				observer:destroy()
			end
			group:destroy()
			other:destroy()
		end)
	end)

	Describe('Observer:observePlayer', function()
		Test('Enter receives the player reference as the first argument.', function()
			local enterPlayer
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 20 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			character:PivotTo(CFrame.new(500, 0, 0))
			observer:observePlayer(function(p)
				enterPlayer = p
				return nil
			end)
			character:PivotTo(CFrame.identity)
			QuickZone:update(1 / 10)

			Expect(enterPlayer).is(player)
			observer:destroy()
			group:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:onPlayerEnter', function()
		Test('Callback fires when the player enters the zone.', function()
			local fired = 0
			local seenPlayer, seenZone
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 20 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			character:PivotTo(CFrame.new(500, 0, 0))
			observer:onPlayerEnter(function(p, z)
				fired += 1
				seenPlayer = p
				seenZone = z
			end)
			character:PivotTo(CFrame.identity)
			QuickZone:update(1 / 10)

			Expect(fired).is(1)
			Expect(seenPlayer).is(player)
			Expect(seenZone).is(zone)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:onPlayerExit', function()
		Test('Callback fires with the player when they leave every attached zone.', function()
			local fired = 0
			local seenPlayer
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 20 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			character:PivotTo(CFrame.identity)
			observer:onPlayerExit(function(p)
				fired += 1
				seenPlayer = p
			end)
			QuickZone:update(1 / 10)

			Expect(fired).is(0)

			character:PivotTo(CFrame.new(500, 0, 0))
			QuickZone:update(1 / 10)

			Expect(fired).is(1)
			Expect(seenPlayer).is(player)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:observeGroup', function()
		Test('Cleanup is deferred until the last member of the group leaves.', function()
			local entered, cleaned = 0, 0
			local partA = CreatePart({ CFrame = CFrame.new(-3, 0, 0) })
			local partB = CreatePart({ CFrame = CFrame.new(3, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { partA, partB } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:observeGroup(function()
				entered += 1
				return function()
					cleaned += 1
				end
			end)
			QuickZone:update(1 / 10)

			Expect(entered).is(1)

			partA.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(cleaned).is(0)

			partB.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(cleaned).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			partA:Destroy()
			partB:Destroy()
		end)
	end)

	Describe('Observer:onGroupEnter', function()
		Test('Fires once when the first member enters and not again until a full exit and re-entry.', function()
			local fires = 0
			local partA = CreatePart({ CFrame = CFrame.new(-3, 0, 0) })
			local partB = CreatePart({ CFrame = CFrame.new(100, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { partA, partB } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onGroupEnter(function()
				fires += 1
			end)
			QuickZone:update(1 / 10)

			Expect(fires).is(1)

			partB.CFrame = CFrame.new(3, 0, 0)
			QuickZone:update(1 / 10)

			Expect(fires).is(1)

			partA.CFrame = CFrame.new(100, 0, 0)
			partB.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)
			partA.CFrame = CFrame.new(-3, 0, 0)
			QuickZone:update(1 / 10)

			Expect(fires).is(2)

			observer:destroy()
			group:destroy()
			zone:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Multi-group entry fires once per subscribed group.', function()
			local fires = {}
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local groupA = Group.new({ entities = { part } })
			local groupB = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { groupA, groupB }, safety = false })

			observer:onGroupEnter(function(g)
				table.insert(fires, g)
			end)
			QuickZone:update(1 / 10)

			Expect(#fires).is(2)
			Expect(fires).has_value(groupA)
			Expect(fires).has_value(groupB)

			observer:destroy()
			groupA:destroy()
			groupB:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:onGroupExit', function()
		Test('Fires only when the last member leaves, with partial exits silent.', function()
			local fires = 0
			local partA = CreatePart({ CFrame = CFrame.new(-3, 0, 0) })
			local partB = CreatePart({ CFrame = CFrame.new(3, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { partA, partB } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onGroupExit(function()
				fires += 1
			end)
			QuickZone:update(1 / 10)

			Expect(fires).is(0)

			partA.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(fires).is(0)

			partB.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(fires).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Multi-group exit fires once per subscribed group.', function()
			local fires = {}
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local groupA = Group.new({ entities = { part } })
			local groupB = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { groupA, groupB }, safety = false })

			observer:onGroupExit(function(g)
				table.insert(fires, g)
			end)
			QuickZone:update(1 / 10)

			Expect(#fires).is(0)

			part.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(#fires).is(2)
			Expect(fires).has_value(groupA)
			Expect(fires).has_value(groupB)

			observer:destroy()
			groupA:destroy()
			groupB:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:onTransition', function()
		Test('Fires when an entity crosses from one attached zone into an overlapping one.', function()
			local transitions = 0
			local zoneA = Zone.new({ cframe = CFrame.new(-3, 0, 0), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(3, 0, 0), size = Vector3.one * 10 })
			local part = CreatePart({ CFrame = CFrame.new(-6, 0, 0) })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			observer:onTransition(function()
				transitions += 1
			end)
			-- Enter zoneA alone first, so the overlap keeps it
			QuickZone:update(1 / 10)
			part.CFrame = CFrame.new(0, 0, 0)
			QuickZone:update(1 / 10)
			part.CFrame = CFrame.new(6, 0, 0)
			QuickZone:update(1 / 10)

			Expect(transitions).is(1)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			part:Destroy()
		end)

		Test('Calling the disconnect function prevents future callbacks.', function()
			local transitions = 0
			local zoneA = Zone.new({ cframe = CFrame.new(-3, 0, 0), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(3, 0, 0), size = Vector3.one * 10 })
			local part = CreatePart({ CFrame = CFrame.new(-6, 0, 0) })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			observer:onTransition(function()
				transitions += 1
			end)()
			part.CFrame = CFrame.new(0, 0, 0)
			QuickZone:update(1 / 10)
			part.CFrame = CFrame.new(6, 0, 0)
			QuickZone:update(1 / 10)

			Expect(transitions).is(0)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer with overlapping Mesh zones', function()
		Test('Moving around the union of two overlapping parts never exits or re-enters it.', function()
			local rotation = CFrame.Angles(0.3, 1.1, 0.7)
			local partA: MeshPart = Util.create({
				className = 'MeshPart',
				properties = { CFrame = CFrame.new(50, 20, 50) * rotation, Size = Vector3.one * 20 },
			})
			local partB: MeshPart = Util.create({
				className = 'MeshPart',
				properties = { CFrame = partA.CFrame * CFrame.new(12, 0, 0), Size = Vector3.one * 20 },
			})
			local zoneA = Zone.fromPart(partA)
			local zoneB = Zone.fromPart(partB)
			local entity = CreatePart({ CFrame = partA.CFrame })
			local group = Group.new({ entities = { entity } })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })
			local rng = Random.new(1)
			local enters, exits = 0, 0

			observer:onEnter(function()
				enters += 1
			end)
			observer:onExit(function()
				exits += 1
			end)

			for _ = 1, 200 do
				local localPoint =
					Vector3.new(rng:NextNumber(-9.5, 21.5), rng:NextNumber(-9.5, 9.5), rng:NextNumber(-9.5, 9.5))
				entity.CFrame = partA.CFrame * CFrame.new(localPoint)
				QuickZone:update(1 / 10)
			end

			Expect(enters).is(1)
			Expect(exits).is(0)
			Expect(observer:getEntitiesInside()).has_value(entity)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			entity:Destroy()
			partA:Destroy()
			partB:Destroy()
		end)
	end)

	Describe('Observer:onPlayerTransition', function()
		Test('Callback fires when the player crosses between zones.', function()
			local seenPlayer, seenZone
			local zoneA = Zone.new({ cframe = CFrame.new(-3, 0, 0), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(3, 0, 0), size = Vector3.one * 10 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			character:PivotTo(CFrame.new(-6, 0, 0))
			observer:onPlayerTransition(function(p, z)
				seenPlayer = p
				seenZone = z
			end)
			character:PivotTo(CFrame.identity)
			QuickZone:update(1 / 10)
			character:PivotTo(CFrame.new(6, 0, 0))
			QuickZone:update(1 / 10)

			Expect(seenPlayer).is(player)
			Expect(seenZone).is(zoneB)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Observer:setEnabled', function()
		Test('Toggle is reflected in isEnabled both ways.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone } })

			Expect(observer:isEnabled()).is_true()
			Expect(observer:setEnabled(false)).is(observer)
			Expect(observer:isEnabled()).never_is_true()

			observer:setEnabled(true)

			Expect(observer:isEnabled()).is_true()
			observer:destroy()
			zone:destroy()
		end)

		Test('Disabling fires onExit for every tracked entity.', function()
			local exits = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)
			observer:setEnabled(false)

			Expect(exits).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Re-enabling fires onEnter for entities still inside attached zones.', function()
			local enters = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, enabled = false, safety = false })

			observer:onEnter(function()
				enters += 1
			end)
			observer:setEnabled(true)
			QuickZone:update(1 / 10)

			Expect(enters).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:setPriority', function()
		Test('Higher priority observer claims the entity, lower priority never sees onEnter.', function()
			local lowFires, highFires = 0, 0
			local part = CreatePart()
			local zoneA = Zone.new({ cframe = CFrame.new(-2, 0, 0), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(2, 0, 0), size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local low = Observer.new({ zones = { zoneA }, groups = { group }, priority = 0, safety = false })
			local high = Observer.new({ zones = { zoneB }, groups = { group }, priority = 10, safety = false })

			low:onEnter(function()
				lowFires += 1
			end)
			high:onEnter(function()
				highFires += 1
			end)
			QuickZone:update(1 / 10)

			Expect(highFires).is(1)
			Expect(lowFires).is(0)

			high:destroy()
			low:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			part:Destroy()
		end)

		Test('Lower priority observer takes over once the entity leaves the higher priority zone.', function()
			local lowFires, highFires = 0, 0
			local lowExits, highExits = 0, 0
			local part = CreatePart({ CFrame = CFrame.new(0, 0, 0) })
			local zoneLow = Zone.new({ cframe = CFrame.new(-3, 0, 0), size = Vector3.one * 10 })
			local zoneHigh = Zone.new({ cframe = CFrame.new(3, 0, 0), size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local low = Observer.new({ zones = { zoneLow }, groups = { group }, priority = 0, safety = false })
			local high = Observer.new({ zones = { zoneHigh }, groups = { group }, priority = 10, safety = false })

			Expect(zoneLow:isPointInside(Vector3.zero)).is_true()
			Expect(zoneHigh:isPointInside(Vector3.zero)).is_true()

			low:onEnter(function()
				lowFires += 1
			end)
			low:onExit(function()
				lowExits += 1
			end)
			high:onEnter(function()
				highFires += 1
			end)
			high:onExit(function()
				highExits += 1
			end)
			QuickZone:update(1 / 10)

			Expect(highFires).is(1)
			Expect(lowFires).is(0)

			part.CFrame = CFrame.new(-7, 0, 0)
			QuickZone:update(1 / 10)

			Expect(highExits).is(1)
			Expect(lowFires).is(1)
			Expect(lowExits).is(0)

			high:destroy()
			low:destroy()
			group:destroy()
			zoneLow:destroy()
			zoneHigh:destroy()
			part:Destroy()
		end)

		Test('Swapping priorities at runtime re-resolves overlap ownership on the next update.', function()
			local aFires, aExits, bFires, bExits = 0, 0, 0, 0
			local part = CreatePart({ CFrame = CFrame.new(0, 0, 0) })
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observerA = Observer.new({ zones = { zoneA }, groups = { group }, priority = 0, safety = false })
			local observerB = Observer.new({ zones = { zoneB }, groups = { group }, priority = 10, safety = false })

			observerA:onEnter(function()
				aFires += 1
			end)
			observerA:onExit(function()
				aExits += 1
			end)
			observerB:onEnter(function()
				bFires += 1
			end)
			observerB:onExit(function()
				bExits += 1
			end)
			QuickZone:update(1 / 10)

			Expect(bFires).is(1)
			Expect(aFires).is(0)
			Expect(observerA:setPriority(20)).is(observerA)

			observerB:setPriority(0)
			QuickZone:update(1 / 10)

			Expect(bExits).is(1)
			Expect(aFires).is(1)

			observerA:destroy()
			observerB:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:setUpdateRate', function()
		Test('A higher rate checks more of its entities each tick.', function()
			local position = Vector3.new(8000, 0, 8000)
			local entities = {}
			for i = 1, 10 do
				entities[i] = { Position = position }
			end
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local group = Group.new({ entities = entities, autoClean = false })
			local observer = Observer.new({ zones = { zone }, groups = { group }, updateRate = 1.5, safety = false })
			QuickZone:setFrameBudget(1000)

			-- 1.5 checks a second over a sixtieth of a second covers one of the ten. Rates no other test uses, so
			-- no other entity shares their bucket
			QuickZone:update(1 / 60)
			local slow = #observer:getEntitiesInside()
			Expect(observer:setUpdateRate(777)).is(observer)
			QuickZone:update(1 / 60)
			local fast = #observer:getEntitiesInside()
			QuickZone:setFrameBudget(1)

			Expect(slow).is(1)
			Expect(observer:getUpdateRate()).is(777)
			Expect(fast).is(10)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)

		Test('Setting the same rate, precision or priority from a callback holds back no entries.', function()
			local position = Vector3.new(8200, 0, 8200)
			local entities = {}
			for i = 1, 20 do
				entities[i] = { Position = position }
			end
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local group = Group.new({ entities = entities, autoClean = false })
			local observer = Observer.new({ zones = { zone }, groups = { group }, updateRate = 60, safety = false })
			observer:onEnter(function()
				observer:setUpdateRate(60):setPrecision(observer:getPrecision()):setPriority(0)
			end)
			QuickZone:setFrameBudget(1000)

			QuickZone:update(1 / 60)
			QuickZone:setFrameBudget(1)
			local inside = #observer:getEntitiesInside()

			observer:destroy()
			group:destroy()
			zone:destroy()
			Expect(inside).is(20)
		end)

		Test('A rate of 0 or below is refused, and the rate stays.', function()
			local observer = Observer.new({ zones = {}, groups = {}, updateRate = 20 })

			Expect((pcall(observer.setUpdateRate, observer, 0))).is(false)
			Expect((pcall(observer.setUpdateRate, observer, -5))).is(false)
			Expect((pcall(function()
				return Observer.new({ zones = {}, groups = {}, updateRate = 0 })
			end))).is(false)
			Expect(observer:getUpdateRate()).is(20)

			observer:destroy()
		end)
	end)

	Describe('Observer:setPrecision', function()
		Test('A move smaller than the precision threshold is ignored and does not trigger re-evaluation.', function()
			local exits = 0
			local part = CreatePart({ CFrame = CFrame.new(3, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, precision = 5, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)
			part.CFrame = CFrame.new(5.1, 0, 0)
			QuickZone:update(1 / 10)

			Expect(exits).is(0)

			part.CFrame = CFrame.new(9, 0, 0)
			QuickZone:update(1 / 10)

			Expect(exits).is(1)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Raising the precision threshold at runtime immediately starts ignoring small moves.', function()
			local exits = 0
			local part = CreatePart({ CFrame = CFrame.new(3, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, precision = 0.5, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)

			Expect(observer:setPrecision(5)).is(observer)

			part.CFrame = CFrame.new(5.1, 0, 0)
			QuickZone:update(1 / 10)

			Expect(exits).is(0)

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('The tighter precision applies when two observers share an entity.', function()
			local laxExits, tightExits = 0, 0
			local part = CreatePart({ CFrame = CFrame.new(3, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local lax = Observer.new({ zones = { zone }, groups = { group }, precision = 5, safety = false })
			local tight = Observer.new({ zones = { zone }, groups = { group }, precision = 0.5, safety = false })

			lax:onExit(function()
				laxExits += 1
			end)
			tight:onExit(function()
				tightExits += 1
			end)
			QuickZone:update(1 / 10)
			part.CFrame = CFrame.new(5.5, 0, 0)
			QuickZone:update(1 / 10)

			Expect(laxExits).is(1)
			Expect(tightExits).is(1)

			tight:destroy()
			lax:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:isPointInside', function()
		Test('Returns true if the point is inside at least one attached zone.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone } })

			QuickZone:rebuild()

			Expect(observer:isPointInside(Vector3.zero)).is_true()
			Expect(observer:isPointInside(Vector3.new(100, 0, 0))).never_is_true()
			observer:destroy()
			zone:destroy()
		end)

		Test('Detaching the zone that covered a point makes that point report outside.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone } })

			QuickZone:rebuild()

			Expect(observer:isPointInside(Vector3.zero)).is_true()

			observer:detach(zone)

			Expect(observer:isPointInside(Vector3.zero)).never_is_true()
			observer:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:getId', function()
		Test('Two observers have different IDs.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local observerA = Observer.new({ zones = { zone } })
			local observerB = Observer.new({ zones = { zone } })

			Expect(observerA:getId()).is_a('number')
			Expect(observerA:getId()).never_is(observerB:getId())

			observerA:destroy()
			observerB:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:getEntitiesInside', function()
		Test('Return contains every entity tracked inside any attached zone.', function()
			local inside
			local partA = CreatePart({ CFrame = CFrame.new(-3, 0, 0) })
			local partB = CreatePart({ CFrame = CFrame.new(3, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { partA, partB } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			QuickZone:update(1 / 10)
			inside = observer:getEntitiesInside()

			Expect(#inside).is(2)
			Expect(inside).has_value(partA)
			Expect(inside).has_value(partB)

			observer:destroy()
			group:destroy()
			zone:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Tracks entities correctly after a tagged part streams out and back in.', function()
			local tag = 'QZ_STREAM_OUT_IN'
			local part = CreatePart({ Size = Vector3.one * 10 })
			local entity = { Position = Vector3.zero }
			local zones, group, observer

			CollectionService:AddTag(part, tag)
			zones = Zone.fromTag(tag)
			group = Group.new({ entities = { entity } })
			observer = Observer.new({ zones = { zones }, groups = { group } })
			task.wait()
			QuickZone:update(1 / 10)

			Expect(#observer:getEntitiesInside()).is(1)

			-- Streaming out
			part.Parent = nil
			task.wait()
			QuickZone:update(1 / 10)

			Expect(#observer:getEntitiesInside()).is(0)

			-- Streaming in
			part.Parent = workspace
			task.wait()
			QuickZone:update(1 / 10)

			Expect(#observer:getEntitiesInside()).is(1)

			CollectionService:RemoveTag(part, tag)

			observer:destroy()
			group:destroy()
			zones:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer:getPlayersInside', function()
		Test('Return contains the player while inside, and is empty after they leave.', function()
			local inside
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 20 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			character:PivotTo(CFrame.identity)
			QuickZone:update(1 / 10)
			inside = observer:getPlayersInside()

			Expect(#inside).is(1)
			Expect(inside).has_value(player)

			character:PivotTo(CFrame.new(500, 0, 0))
			QuickZone:update(1 / 10)

			Expect(#observer:getPlayersInside()).is(0)
			observer:destroy()
			group:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:getZones', function()
		Test('Every attached zone appears in the return once.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(20, 0, 0), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zoneA, zoneB } })
			local zones = observer:getZones()

			Expect(#zones).is(2)
			Expect(zones).has_value(zoneA)
			Expect(zones).has_value(zoneB)

			observer:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Observer:getGroups', function()
		Test('Every subscribed group appears in the return once.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local groupA = Group.new()
			local groupB = Group.new()
			local observer = Observer.new({ zones = { zone }, groups = { groupA, groupB } })
			local groups = observer:getGroups()

			Expect(#groups).is(2)
			Expect(groups).has_value(groupA)
			Expect(groups).has_value(groupB)

			observer:destroy()
			groupA:destroy()
			groupB:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:getZoneOfEntity', function()
		Test('Returns the single zone the observer attributes the entity to.', function()
			local part = CreatePart({ CFrame = CFrame.new(20, 0, 0) })
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(20, 0, 0), size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			QuickZone:update(1 / 10)

			Expect(observer:getZoneOfEntity(part)).is(zoneB)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			part:Destroy()
		end)

		Test('Returns nil for an entity outside every attached zone.', function()
			local part = CreatePart({ CFrame = CFrame.new(100, 0, 0) })
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			Expect(observer:getZoneOfEntity(part)).never_exists()

			observer:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Sticks to the first zone the entity entered even when it later overlaps a second one.', function()
			local part = CreatePart({ CFrame = CFrame.new(-4, 0, 0) })
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(3, 0, 0), size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			QuickZone:update(1 / 10)

			Expect(observer:getZoneOfEntity(part)).is(zoneA)

			part.CFrame = CFrame.identity
			QuickZone:update(1 / 10)

			Expect(observer:getZoneOfEntity(part)).is(zoneA)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			part:Destroy()
		end)

		Test(
			'Attributes each entity to a zone containing it, keeping its zone while it still fits, as everything moves.',
			function()
				local rng = Random.new(930)
				local origin = Vector3.new(6000, 0, -4000)
				local zones: { QuickZone.Zone } = {}
				for i = 1, 160 do
					table.insert(zones, Zone.new(Util.randomZoneConfig(rng, origin, 50, i % 2 == 0)))
				end

				local entities = {}
				for i = 1, 80 do
					entities[i] = { Position = origin + Util.randomOffset(rng, 55) }
				end

				local group = Group.new({ entities = entities, autoClean = false })
				local observer = Observer.new({
					zones = zones :: { QuickZone.Zone | QuickZone.Zones },
					groups = { group },
					precision = 0,
					safety = false,
				})
				local previousZones = {}

				-- Every entity is evaluated in one tick
				QuickZone:setFrameBudget(1000)

				local function checkEntities()
					QuickZone:update(1)
					for i, entity in entities do
						local zone = observer:getZoneOfEntity(entity)
						local containing = {}
						for _, candidate in zones do
							if candidate:isPointInside(entity.Position) then
								containing[candidate] = true
							end
						end

						if zone then
							Expect(containing[zone]).is(true)
						else
							Expect((next(containing))).is(nil)
						end

						local previous = previousZones[i]
						if previous and containing[previous] then
							Expect(zone).is(previous)
						end
						previousZones[i] = zone
					end
				end

				checkEntities()

				for _ = 1, 4 do
					for _, entity in entities do
						entity.Position += Util.randomOffset(rng, 3)
					end
					for _, zone in zones do
						if zone:isDynamic() then
							zone:setCFrame(zone:getCFrame() + Util.randomOffset(rng, 2))
						end
					end
					checkEntities()
				end

				for _, zone in zones do
					if zone:isDynamic() then
						zone:setCFrame(Util.randomCFrame(rng, origin, 50))
					end
				end
				checkEntities()

				for _, entity in entities do
					entity.Position = origin + Util.randomOffset(rng, 55)
				end
				for i = 1, 20 do
					zones[i * 2 - 1]:setCFrame(Util.randomCFrame(rng, origin, 50))
				end
				checkEntities()

				QuickZone:setFrameBudget(1)
				observer:destroy()
				group:destroy()
				for _, zone in zones do
					zone:destroy()
				end
			end
		)

		Test(
			'Keeps entities that stand still in the right zone as zones move, reshape, appear, disappear and are detached.',
			function()
				local rng = Random.new(1207)
				local origin = Vector3.new(-6000, 0, 6000)

				local entities = {}
				for i = 1, 120 do
					entities[i] = { Position = origin + Util.randomOffset(rng, 55) }
				end
				local group = Group.new({ entities = entities, autoClean = false })

				-- Equal priority, some zones are shared
				local observers = {
					Observer.new({ groups = { group }, precision = 1, safety = false }),
					Observer.new({ groups = { group }, precision = 1, safety = false }),
				}
				local watched = { {}, {} } :: { { [any]: boolean } }
				local allZones = {} :: { [any]: boolean }

				local function addZone(isDynamic: boolean)
					local zone = Zone.new(Util.randomZoneConfig(rng, origin, 50, isDynamic))
					allZones[zone] = true
					local which = rng:NextInteger(1, 3)
					for index = 1, 2 do
						if which == 3 or which == index then
							observers[index]:attach(zone)
							watched[index][zone] = true
						end
					end
					return zone
				end

				local function randomZones(count: number): { any }
					local list: { QuickZone.Zone } = {}
					for zone in allZones do
						table.insert(list, zone)
					end
					table.sort(list, function(a: QuickZone.Zone, b: QuickZone.Zone)
						return a:getId() < b:getId()
					end)
					local picked = {}
					for _ = 1, math.min(count, #list) do
						table.insert(picked, table.remove(list, rng:NextInteger(1, #list)))
					end
					return picked
				end

				for i = 1, 160 do
					addZone(i % 2 == 0)
				end

				-- Every entity is evaluated in one tick
				QuickZone:setFrameBudget(1000)
				local previousZones = { {}, {} }

				local function checkEntities()
					QuickZone:update(1)
					for index, observer in observers do
						for i, entity in entities do
							local zone = observer:getZoneOfEntity(entity)
							local containing = {}
							for candidate in watched[index] do
								if candidate:isPointInside(entity.Position) then
									containing[candidate] = true
								end
							end

							if zone then
								Expect(containing[zone]).is(true)
							else
								Expect((next(containing))).is(nil)
							end

							local previous = previousZones[index][i]
							if previous and containing[previous] then
								Expect(zone).is(previous)
							end
							previousZones[index][i] = zone
						end
					end
				end

				checkEntities()

				-- Moved a little, teleported, resized and reshaped
				for _ = 1, 3 do
					for _, zone in randomZones(12) do
						zone:setCFrame(zone:getCFrame() + Util.randomOffset(rng, 4))
					end
					for _, zone in randomZones(6) do
						zone:setCFrame(Util.randomCFrame(rng, origin, 50))
					end
					for _, zone in randomZones(4) do
						zone:setPosition(origin + Util.randomOffset(rng, 50))
					end
					for _, zone in randomZones(4) do
						zone:setSize(Util.randomSize(rng, zone:getShape()))
					end
					for _, zone in randomZones(3) do
						local shape = ({ 'Block', 'Ball', 'Cylinder', 'Wedge', 'CornerWedge' })[rng:NextInteger(1, 5)]
						zone:setShape(shape)
						zone:setSize(Util.randomSize(rng, shape))
					end
					checkEntities()
				end

				-- Moved away and back within one frame
				for _, zone in randomZones(10) do
					local cframe = zone:getCFrame()
					zone:setCFrame(cframe + Vector3.new(500, 0, 0))
					zone:setCFrame(cframe)
				end
				checkEntities()

				-- Added and destroyed
				for i = 1, 20 do
					addZone(i % 2 == 0)
				end
				checkEntities()
				for _, zone in randomZones(25) do
					allZones[zone] = nil
					watched[1][zone] = nil
					watched[2][zone] = nil
					zone:destroy()
				end
				checkEntities()

				-- Detached from one observer, attached to the other
				for _, zone in randomZones(15) do
					if watched[1][zone] then
						observers[1]:detach(zone)
						watched[1][zone] = nil
					elseif not watched[2][zone] then
						observers[2]:attach(zone)
						watched[2][zone] = true
					end
				end
				checkEntities()

				-- Moved between the static and dynamic trees
				for _, zone in randomZones(12) do
					zone:setDynamic(not zone:isDynamic())
				end
				checkEntities()

				-- Several rebuilds between ticks
				for rebuilds = 1, 40 do
					for _, zone in randomZones(if rebuilds <= 3 then 12 else 2) do
						zone:setCFrame(Util.randomCFrame(rng, origin, 50))
					end
					QuickZone:rebuild()
					if rebuilds == 3 or rebuilds == 40 then
						checkEntities()
					end
				end

				QuickZone:setFrameBudget(1)
				for _, observer in observers do
					observer:destroy()
				end
				group:destroy()
				for zone in allZones do
					zone:destroy()
				end
			end
		)

		Test('Tells the entity about a new zone created where a destroyed zone it was left in stood.', function()
			local position = Vector3.new(-5000, 0, -5000)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local observer = Observer.new({ groups = { group }, safety = false })

			local zoneA = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			observer:attach(zoneA)
			QuickZone:update(1)
			Expect(observer:getZoneOfEntity(entity)).is(zoneA)

			-- zoneA is destroyed before the entity is evaluated again
			observer:detach(zoneA)
			zoneA:destroy()
			QuickZone:rebuild()

			local reported = {}
			observer:onEnter(function(_, zone)
				table.insert(reported, zone)
			end)
			observer:onTransition(function(_, zone)
				table.insert(reported, zone)
			end)

			local zoneB = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			observer:attach(zoneB)
			QuickZone:update(1)

			Expect(observer:getZoneOfEntity(entity)).is(zoneB)
			Expect(#reported).is(1)
			Expect(reported[1]).is(zoneB)

			observer:destroy()
			group:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Zone geometry changes', function()
		Test('An entity that stands still notices every kind of zone geometry change.', function()
			local far = Vector3.new(0, 500, 0)
			local cases: { { name: string, setup: (Vector3) -> (any, BasePart?), change: (any, BasePart?, Vector3) -> () } } =
				{
					{
						name = 'setCFrame',
						setup = function(p)
							return Zone.new({ cframe = CFrame.new(p + far), size = Vector3.one * 10 }), nil
						end,
						change = function(zone, _, p)
							zone:setCFrame(CFrame.new(p))
						end,
					},
					{
						name = 'setPosition',
						setup = function(p)
							return Zone.new({ cframe = CFrame.new(p + far), size = Vector3.one * 10 }), nil
						end,
						change = function(zone, _, p)
							zone:setPosition(p)
						end,
					},
					{
						name = 'setSize',
						setup = function(p)
							return Zone.new({ cframe = CFrame.new(p + Vector3.xAxis * 20), size = Vector3.one * 10 }),
								nil
						end,
						change = function(zone)
							zone:setSize(Vector3.one * 50)
						end,
					},
					{
						name = 'setShape',
						setup = function(p)
							return Zone.new({
								cframe = CFrame.new(p + Vector3.one * 4),
								size = Vector3.one * 10,
								shape = 'Ball',
							}),
								nil
						end,
						change = function(zone)
							zone:setShape('Block')
						end,
					},
					{
						name = 'setDynamic',
						setup = function(p)
							return Zone.new({ cframe = CFrame.new(p + far), size = Vector3.one * 10 }), nil
						end,
						change = function(zone, _, p)
							zone:setDynamic(true)
							zone:setCFrame(CFrame.new(p))
						end,
					},
					{
						name = 'sync',
						setup = function(p)
							local part = CreatePart({ CFrame = CFrame.new(p + far), Size = Vector3.one * 10 })
							return Zone.fromPart(part), part
						end,
						change = function(zone, part, p)
							(part :: BasePart).CFrame = CFrame.new(p)
							zone:sync()
						end,
					},
					{
						name = 'autoSync move',
						setup = function(p)
							local part = CreatePart({ CFrame = CFrame.new(p + far), Size = Vector3.one * 10 })
							return Zone.fromPart(part, { isDynamic = true, autoSync = true }), part
						end,
						change = function(_, part, p)
							(part :: BasePart).CFrame = CFrame.new(p)
						end,
					},
					{
						name = 'autoSync size',
						setup = function(p)
							local part =
								CreatePart({ CFrame = CFrame.new(p + Vector3.xAxis * 20), Size = Vector3.one * 10 })
							return Zone.fromPart(part, { isDynamic = true, autoSync = true }), part
						end,
						change = function(_, part)
							(part :: BasePart).Size = Vector3.one * 50
							task.wait() -- Deferred property signals
						end,
					},
					{
						name = 'autoSync shape',
						setup = function(p)
							local part =
								CreatePart({ CFrame = CFrame.new(p + Vector3.one * 4), Size = Vector3.one * 10 });
							(part :: Part).Shape = Enum.PartType.Ball
							return Zone.fromPart(part, { isDynamic = true, autoSync = true }), part
						end,
						change = function(_, part)
							(part :: Part).Shape = Enum.PartType.Block
							task.wait() -- Deferred property signals
						end,
					},
				}

			for i, case in cases do
				local position = Vector3.new(12000, 0, 12000 + i * 200)
				local entity = { Position = position }
				local group = Group.new({ entities = { entity }, autoClean = false })
				local zone, part = case.setup(position)
				local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
				QuickZone:update(1)
				QuickZone:update(1)
				local before = observer:getZoneOfEntity(entity)

				case.change(zone, part, position)
				QuickZone:update(1)
				local after = observer:getZoneOfEntity(entity)
				local found = table.find(QuickZone:getZonesAtPoint(position), zone) ~= nil

				observer:destroy()
				group:destroy()
				zone:destroy()
				if part then
					part:Destroy()
				end

				Expect(`{case.name}: {before == zone}, {after == zone}, {found}`).is(`{case.name}: false, true, true`)
			end
		end)
	end)

	Describe('Observer:getZoneOfPlayer', function()
		Test('Returns the current zone for a player inside, and nil outside.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(20, 0, 0), size = Vector3.one * 10 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			character:PivotTo(CFrame.new(20, 0, 0))
			QuickZone:update(1 / 10)

			Expect(observer:getZoneOfPlayer(player)).is(zoneB)

			character:PivotTo(CFrame.new(500, 0, 0))
			QuickZone:update(1 / 10)

			Expect(observer:getZoneOfPlayer(player)).never_exists()

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Observer:getEntitiesInZone', function()
		Test('Each zone returns only its own entities, with no cross-zone leakage.', function()
			local inA, inB
			local partA = CreatePart({ CFrame = CFrame.new(0, 0, 0) })
			local partB = CreatePart({ CFrame = CFrame.new(20, 0, 0) })
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(20, 0, 0), size = Vector3.one * 10 })
			local group = Group.new({ entities = { partA, partB } })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			QuickZone:update(1 / 10)
			inA = observer:getEntitiesInZone(zoneA)
			inB = observer:getEntitiesInZone(zoneB)

			Expect(#inA).is(1)
			Expect(inA).has_value(partA)
			Expect(#inB).is(1)
			Expect(inB).has_value(partB)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			partA:Destroy()
			partB:Destroy()
		end)
	end)

	Describe('Observer:getPlayersInZone', function()
		Test('A zone containing a player returns the player, with other zones returning empty.', function()
			local inA, inB
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(100, 0, 0), size = Vector3.one * 10 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			character:PivotTo(CFrame.identity)
			QuickZone:update(1 / 10)
			inA = observer:getPlayersInZone(zoneA)
			inB = observer:getPlayersInZone(zoneB)

			Expect(#inA).is(1)
			Expect(inA).has_value(player)
			Expect(#inB).is(0)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Observer:iterZones', function()
		Test('Every attached zone is yielded once.', function()
			local count = 0
			local seen: { [any]: number } = {}
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(20, 0, 0), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zoneA, zoneB } })

			for zone in observer:iterZones() do
				count += 1
				seen[zone] = (seen[zone] or 0) + 1
			end

			Expect(count).is(2)
			Expect(seen[zoneA]).is(1)
			Expect(seen[zoneB]).is(1)

			observer:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Observer:iterGroups', function()
		Test('Every subscribed group is yielded once.', function()
			local count = 0
			local seen: { [any]: number } = {}
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local groupA = Group.new()
			local groupB = Group.new()
			local observer = Observer.new({ zones = { zone }, groups = { groupA, groupB } })

			for group in observer:iterGroups() do
				count += 1
				seen[group] = (seen[group] or 0) + 1
			end

			Expect(count).is(2)
			Expect(seen[groupA]).is(1)
			Expect(seen[groupB]).is(1)

			observer:destroy()
			groupA:destroy()
			groupB:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:iterEntitiesInside', function()
		Test('Each tracked entity is yielded with the zone the observer attributes it to.', function()
			local count = 0
			local seenZone = {}
			local partA = CreatePart({ CFrame = CFrame.new(0, 0, 0) })
			local partB = CreatePart({ CFrame = CFrame.new(20, 0, 0) })
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(20, 0, 0), size = Vector3.one * 10 })
			local group = Group.new({ entities = { partA, partB } })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			QuickZone:update(1 / 10)
			for entity, zone in observer:iterEntitiesInside() do
				count += 1
				seenZone[entity] = zone
			end

			Expect(count).is(2)
			Expect(seenZone[partA]).is(zoneA)
			Expect(seenZone[partB]).is(zoneB)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
			partA:Destroy()
			partB:Destroy()
		end)
	end)

	Describe('Observer:iterPlayersInside', function()
		Test('Yields the player paired with the zone they are attributed to.', function()
			local count = 0
			local seenPlayer, seenZone
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 20 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			character:PivotTo(CFrame.identity)
			QuickZone:update(1 / 10)
			for p, z in observer:iterPlayersInside() do
				count += 1
				seenPlayer = p
				seenZone = z
			end

			Expect(count).is(1)
			Expect(seenPlayer).is(player)
			Expect(seenZone).is(zone)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)
	end)

	Describe('Observer:iterEntitiesInZone', function()
		Test(
			'Only entities attributed to the given zone are yielded, with entities from other zones absent.',
			function()
				local count = 0
				local seen: { [any]: number } = {}
				local partA = CreatePart({ CFrame = CFrame.new(0, 0, 0) })
				local partB = CreatePart({ CFrame = CFrame.new(20, 0, 0) })
				local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
				local zoneB = Zone.new({ cframe = CFrame.new(20, 0, 0), size = Vector3.one * 10 })
				local group = Group.new({ entities = { partA, partB } })
				local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

				QuickZone:update(1 / 10)
				for entity in observer:iterEntitiesInZone(zoneA) do
					count += 1
					seen[entity] = (seen[entity] or 0) + 1
				end

				Expect(count).is(1)
				Expect(seen[partA]).is(1)
				Expect(seen[partB]).never_exists()

				observer:destroy()
				group:destroy()
				zoneA:destroy()
				zoneB:destroy()
				partA:Destroy()
				partB:Destroy()
			end
		)
	end)

	Describe('Observer:iterPlayersInZone', function()
		Test('A zone containing a player yields them, with other zones yielding nothing.', function()
			local countA, countB = 0, 0
			local seenA
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(100, 0, 0), size = Vector3.one * 10 })
			local group = Group.players()
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = { group }, safety = false })

			character:PivotTo(CFrame.identity)
			QuickZone:update(1 / 10)
			for p in observer:iterPlayersInZone(zoneA) do
				countA += 1
				seenA = p
			end
			for _ in observer:iterPlayersInZone(zoneB) do
				countB += 1
			end

			Expect(countA).is(1)
			Expect(seenA).is(player)
			Expect(countB).is(0)

			observer:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Observer:onDestroy', function()
		Test('Connected callbacks fire on destroy, calling the disconnect function unbinds them.', function()
			local firedA, firedB = 0, 0
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone } })

			observer:onDestroy(function()
				firedA += 1
			end)
			observer:onDestroy(function()
				firedB += 1
			end)()

			observer:destroy()
			Expect(firedA).is(1)
			Expect(firedB).is(0)
			zone:destroy()
		end)
	end)

	Describe('Observer:destroy', function()
		Test('Destroying the observer fires onExit for every tracked entity.', function()
			local exits = 0
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observer:onExit(function()
				exits += 1
			end)
			QuickZone:update(1 / 10)
			observer:destroy()

			Expect(exits).is(1)
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)

		Test('Observer keeps tracking the shared entity after destroying another observer.', function()
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			local group = Group.new({ entities = { part } })
			local observerA = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			local observerB = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			observerA:onEnter(function()
				observerB:destroy()
			end)
			QuickZone:update(1 / 10)

			Expect(observerA:getEntitiesInside()).has_value(part)
			Expect(observerA:getZoneOfEntity(part)).is(zone)

			observerA:destroy()
			group:destroy()
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Observer handoffs', function()
		local function setup(position: Vector3)
			local entity = { Position = position }
			local zoneHigh = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local zoneLow = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			return entity, zoneHigh, zoneLow
		end

		Test('Unsubscribing a higher priority observer hands entities that stand still to a lower one.', function()
			local entity, zoneHigh, zoneLow = setup(Vector3.new(-9000, 0, 9000))
			local group = Group.new({ entities = { entity }, autoClean = false })
			local high = Observer.new({ zones = { zoneHigh }, groups = { group }, priority = 2, safety = false })
			local low = Observer.new({ zones = { zoneLow }, groups = { group }, priority = 1, safety = false })
			QuickZone:update(1)
			QuickZone:update(1)
			Expect(high:getZoneOfEntity(entity)).is(zoneHigh)
			Expect(low:getZoneOfEntity(entity)).is(nil)

			high:unsubscribe(group)
			QuickZone:update(1)

			Expect(low:getZoneOfEntity(entity)).is(zoneLow)

			high:destroy()
			low:destroy()
			group:destroy()
			zoneHigh:destroy()
			zoneLow:destroy()
		end)

		Test(
			'Removing an entity from a higher priority group hands it to a lower one while it stands still.',
			function()
				local entity, zoneHigh, zoneLow = setup(Vector3.new(-9000, 0, 9100))
				local groupHigh = Group.new({ entities = { entity }, autoClean = false })
				local groupLow = Group.new({ entities = { entity }, autoClean = false })
				local high =
					Observer.new({ zones = { zoneHigh }, groups = { groupHigh }, priority = 2, safety = false })
				local low = Observer.new({ zones = { zoneLow }, groups = { groupLow }, priority = 1, safety = false })
				QuickZone:update(1)
				QuickZone:update(1)
				Expect(high:getZoneOfEntity(entity)).is(zoneHigh)

				groupHigh:remove(entity)
				QuickZone:update(1)

				Expect(low:getZoneOfEntity(entity)).is(zoneLow)

				high:destroy()
				low:destroy()
				groupHigh:destroy()
				groupLow:destroy()
				zoneHigh:destroy()
				zoneLow:destroy()
			end
		)
	end)

	Describe('Observer callbacks that change state', function()
		local function setup(position: Vector3)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observers = {
				Observer.new({ zones = { zone }, groups = { group }, safety = false }),
				Observer.new({ zones = { zone }, groups = { group }, safety = false }),
			}
			return entity, group, zone, observers
		end

		Test('An entity removed by one observer is not entered by another in the same tick.', function()
			local _, group, zone, observers = setup(Vector3.new(9000, 0, 9000))
			local enters = 0
			for _, observer in observers do
				observer:onEnter(function(entered)
					enters += 1
					QuickZone:removeEntity(entered)
				end)
			end
			QuickZone:update(1)

			Expect(enters).is(1)
			for _, observer in observers do
				Expect(#observer:getEntitiesInside()).is(0)
			end

			for _, observer in observers do
				observer:destroy()
			end
			group:destroy()
			zone:destroy()
		end)

		Test('A zone destroyed by one observer is not entered by another in the same tick.', function()
			local entity, group, zone, observers = setup(Vector3.new(9000, 0, 9100))
			local enteredZones = {}
			local destroyed = false
			for _, observer in observers do
				observer:onEnter(function(_, enteredZone)
					table.insert(enteredZones, enteredZone or false)
					if not destroyed then
						destroyed = true
						zone:destroy()
					end
				end)
			end
			QuickZone:update(1)
			QuickZone:update(1)

			Expect(#enteredZones).is(1)
			Expect(enteredZones[1]).is(zone)
			for _, observer in observers do
				Expect(observer:getZoneOfEntity(entity)).is(nil)
			end

			for _, observer in observers do
				observer:destroy()
			end
			group:destroy()
		end)

		Test("An observer changed by another observer's callback is not entered in the same tick.", function()
			local changes: { [string]: (any, any, any, any) -> () } = {
				disable = function(observer)
					observer:setEnabled(false)
				end,
				unsubscribe = function(observer, group)
					observer:unsubscribe(group)
				end,
				remove = function(_, group, entity)
					group:remove(entity)
				end,
				detach = function(observer, _, _, zone)
					observer:detach(zone)
				end,
			}

			local x = 0
			for name, change in changes do
				x += 100
				local position = Vector3.new(9000 + x, 0, 9800)
				local entity = { Position = position }
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
				local groups = {
					Group.new({ entities = { entity }, autoClean = false }),
					Group.new({ entities = { entity }, autoClean = false }),
				}
				local observers = {
					Observer.new({ zones = { zone }, groups = { groups[1] }, safety = false }),
					Observer.new({ zones = { zone }, groups = { groups[2] }, safety = false }),
				}
				local enters, exits = 0, 0
				for i, observer in observers do
					local other = 3 - i
					observer:onEnter(function()
						enters += 1
						change(observers[other], groups[other], entity, zone)
					end)
					observer:onExit(function()
						exits += 1
					end)
				end
				QuickZone:update(1)
				QuickZone:update(1)

				for _, observer in observers do
					observer:destroy()
				end
				for _, group in groups do
					group:destroy()
				end
				zone:destroy()

				Expect(`{name}: {enters} enter(s), {exits} exit(s)`).is(`{name}: 1 enter(s), 1 exit(s)`)
			end
		end)

		Test('An observer changed in a way that keeps it watching still enters in the same tick.', function()
			local entity, group, zone, observers = setup(Vector3.new(9000, 0, 9900))
			local extraGroup = Group.new({ autoClean = false })
			local enters = 0
			for i, observer in observers do
				local other = observers[3 - i]
				observer:onEnter(function()
					enters += 1
					other:setPrecision(0.2)
					extraGroup:add(entity)
				end)
			end
			QuickZone:update(1)

			for _, observer in observers do
				observer:destroy()
			end
			extraGroup:destroy()
			group:destroy()
			zone:destroy()

			Expect(enters).is(2)
		end)

		Test("An entity whose groups another entity's callback changed is not entered in the same tick.", function()
			local changes: { [string]: (any, any, any) -> () } = {
				unsubscribe = function(observer, watched)
					observer:unsubscribe(watched)
				end,
				remove = function(_, watched, entity)
					watched:remove(entity)
				end,
			}

			local x = 0
			for name, change in changes do
				x += 100
				local position = Vector3.new(9000 + x, 0, 9850)
				local entities = { { Position = position }, { Position = position } }
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
				local watched = {
					Group.new({ entities = { entities[1] }, autoClean = false }),
					Group.new({ entities = { entities[2] }, autoClean = false }),
				}
				-- Keeps both entities tracked when they leave their watched group
				local unwatched = Group.new({ entities = entities, autoClean = false })
				local observer = Observer.new({ zones = { zone }, groups = watched, safety = false })
				local enters = 0
				observer:onEnter(function(entity)
					enters += 1
					local other = if entity == entities[1] then 2 else 1
					change(observer, watched[other], entities[other])
				end)
				QuickZone:update(1)
				QuickZone:update(1)

				observer:destroy()
				for _, group in watched do
					group:destroy()
				end
				unwatched:destroy()
				zone:destroy()

				Expect(`{name}: {enters} enter(s)`).is(`{name}: 1 enter(s)`)
			end
		end)

		Test('Later callbacks never see an entity enter after an earlier callback made it leave.', function()
			local results = {}
			for _, safety in { false, true } do
				local position = Vector3.new(9000, 0, if safety then 10350 else 10300)
				local entity = { Position = position }
				local group = Group.new({ entities = { entity }, autoClean = false })
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
				local observer = Observer.new({ zones = { zone }, groups = { group }, safety = safety })
				-- Picked up on entry
				observer:onEnter(function()
					zone:destroy()
				end)
				local inside = 0
				observer:observe(function()
					inside += 1
					return function()
						inside -= 1
					end
				end)
				QuickZone:update(1)
				table.insert(results, `safety {safety}: {inside} inside`)

				observer:destroy()
				group:destroy()
			end

			Expect(table.concat(results, ', ')).is('safety false: 0 inside, safety true: 0 inside')
		end)

		Test(
			'An entity standing still enters an observer that a callback subscribed to its group earlier in the tick.',
			function()
				local position = Vector3.new(9000, 0, 10400)
				local entities = { { Position = position }, { Position = position + Vector3.xAxis } }
				local groups = {
					Group.new({ entities = { entities[1] }, autoClean = false }),
					Group.new({ entities = { entities[2] }, autoClean = false }),
				}
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
				local first = Observer.new({ zones = { zone }, groups = groups, safety = false })
				local second = Observer.new({ zones = { zone }, safety = false })

				-- Whichever entity is checked first subscribes the second observer to the other's group
				local other: number?
				first:onEnter(function(entity)
					if not other then
						local index = if entity == entities[1] then 2 else 1
						other = index
						second:subscribe(groups[index])
					end
				end)
				QuickZone:update(1)
				QuickZone:update(1)
				local zoneOfOther = second:getZoneOfEntity(entities[other :: number])

				first:destroy()
				second:destroy()
				for _, group in groups do
					group:destroy()
				end
				zone:destroy()

				Expect(zoneOfOther).is(zone)
			end
		)

		Test('An unsafe exit callback that errors does not break other observers.', function()
			local start, finish = Vector3.new(9000, 0, 10000), Vector3.new(9000, 0, 10100)
			local entity = { Position = start }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local zoneA = Zone.new({ cframe = CFrame.new(start), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(finish), size = Vector3.one * 10 })
			local failing = Observer.new({ zones = { zoneA }, groups = { group }, safety = false })
			local other = Observer.new({ zones = { zoneB }, groups = { group }, safety = false })
			QuickZone:update(1)
			Expect(failing:getZoneOfEntity(entity)).is(zoneA)

			local exitRan = false
			failing:onExit(function()
				exitRan = true
				error('exit failed')
			end)
			entity.Position = finish
			pcall(QuickZone.update, QuickZone, 1)
			QuickZone:update(1)
			local entered = other:getZoneOfEntity(entity)

			-- Leaving must still exit the other observer
			entity.Position = Vector3.new(9000, 0, 10200)
			QuickZone:update(1)
			local left = other:getZoneOfEntity(entity)

			failing:destroy()
			other:destroy()
			group:destroy()
			zoneA:destroy()
			zoneB:destroy()

			Expect(exitRan).is(true)
			Expect(entered).is(zoneB)
			Expect(left).is(nil)
		end)
	end)

	Describe('Observer teardown', function()
		Test('Destroying a zone just detached from an observer exits its entities with that zone.', function()
			local position = Vector3.new(9000, 0, 9200)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			QuickZone:update(1)
			Expect(observer:getZoneOfEntity(entity)).is(zone)

			local exitedZone: any = 'none'
			observer:onExit(function(_, exited)
				exitedZone = exited
			end)
			observer:detach(zone)
			zone:destroy()
			QuickZone:update(1)

			Expect(exitedZone).is(zone)
			Expect(#observer:getEntitiesInside()).is(0)

			observer:destroy()
			group:destroy()
		end)

		Test('A zone is fully destroyed even when an unsafe exit callback errors.', function()
			local position = Vector3.new(9000, 0, 9500)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			QuickZone:update(1)
			Expect(observer:getZoneOfEntity(entity)).is(zone)

			local exitRan = false
			observer:onExit(function()
				exitRan = true
				error('exit failed')
			end)
			local id = zone:getId()
			local destroy = zone.destroy
			pcall(destroy, zone)
			pcall(destroy, zone)
			QuickZone:rebuild()

			local alive = Registry.zoneIdToZoneObj[id] ~= nil
			local found = table.find(QuickZone:getZonesAtPoint(position), zone) ~= nil

			observer:destroy()
			group:destroy()

			Expect(exitRan).is(true)
			Expect(alive).is(false)
			Expect(found).is(false)
		end)

		Test('Destroying an observer leaves no attachment state on its zones.', function()
			local zone = Zone.new({ cframe = CFrame.new(9000, 0, 9300), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = {} })
			observer:destroy()

			Expect(Links.slotObservers[(zone :: any).slot]).is(nil)
			zone:destroy()
		end)

		Test('Zones attached to one observer share its observer list.', function()
			local zoneA = Zone.new({ cframe = CFrame.new(9000, 0, 9500), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(9100, 0, 9500), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zoneA, zoneB }, groups = {} })

			local listA = Links.slotObservers[(zoneA :: any).slot]
			local listB = Links.slotObservers[(zoneB :: any).slot]
			Expect(listA ~= nil and rawequal(listA, listB)).is(true)

			observer:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)

		Test("A second observer on one zone leaves the first observer's other zones alone.", function()
			local positionA = Vector3.new(9000, 0, 9600)
			local positionB = Vector3.new(9100, 0, 9600)
			local zoneA = Zone.new({ cframe = CFrame.new(positionA), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(positionB), size = Vector3.one * 10 })
			local first = Observer.new({ zones = { zoneA, zoneB }, groups = {} })
			local second = Observer.new({ zones = { zoneA }, groups = {} })
			QuickZone:rebuild()

			local secondSeesB = second:isPointInside(positionB)
			local firstSeesA = first:isPointInside(positionA)
			second:detach(zoneA)
			local secondSeesAAfter = second:isPointInside(positionA)
			local firstSeesAAfter = first:isPointInside(positionA)

			Expect(secondSeesB).is(false)
			Expect(firstSeesA).is(true)
			Expect(secondSeesAAfter).is(false)
			Expect(firstSeesAAfter).is(true)

			first:destroy()
			second:destroy()
			zoneA:destroy()
			zoneB:destroy()
		end)

		Test('Attaching an attached zone or detaching an unattached one records no zone change.', function()
			local zone = Zone.new({ cframe = CFrame.new(9000, 0, 9400), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = {} })
			local other = Observer.new({ zones = {}, groups = {} })
			QuickZone:rebuild()
			local version = ZoneShapes.staticVersion

			observer:attach(zone)
			other:detach(zone)
			QuickZone:rebuild()

			Expect(ZoneShapes.staticVersion).is(version)

			observer:destroy()
			other:destroy()
			zone:destroy()
		end)
	end)

	Describe('Removal from callbacks', function()
		local function place(index: number): Vector3
			return Vector3.new(12000 + index * 100, 0, 12000)
		end

		Test('Removing an entity whose exit callback removes it from its other groups does not error.', function()
			local position = place(1)
			local entity = { Position = position }
			local groupA = Group.new({ entities = { entity }, autoClean = false })
			local groupB = Group.new({ entities = { entity }, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = { groupA }, safety = false })
			QuickZone:update(1)
			Expect(observer:getZoneOfEntity(entity)).is(zone)

			observer:onExit(function(exited)
				QuickZone:removeEntity(exited)
			end)
			local ok, err = pcall(function()
				groupA:remove(entity)
			end)

			Expect(if ok then true else err).is(true)
			Expect(table.find(QuickZone:getEntities(), entity)).is(nil)
			Expect(groupB:contains(entity)).is(false)

			observer:destroy()
			groupA:destroy()
			groupB:destroy()
			zone:destroy()
		end)

		Test('Destroying a group whose exit callbacks remove its entities from other groups finishes.', function()
			local position = place(2)
			local entities = { { Position = position }, { Position = position } }
			local groupA = Group.new({ entities = entities, autoClean = false })
			local groupB = Group.new({ entities = entities, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = { groupA }, safety = false })
			QuickZone:update(1)

			observer:onExit(function(exited)
				QuickZone:removeEntity(exited)
			end)
			local ok, err = pcall(function()
				groupA:destroy()
			end)

			Expect(if ok then true else err).is(true)
			Expect(table.find(QuickZone:getGroups(), groupA)).is(nil)

			observer:destroy()
			groupB:destroy()
			zone:destroy()
		end)

		Test('Unsubscribing exits every entity even when exit callbacks remove entities from the group.', function()
			local position = place(3)
			local entities = {}
			for i = 1, 4 do
				entities[i] = { Position = position + Vector3.new(i, 0, 0) }
			end
			local group = Group.new({ entities = entities, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 20 })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			QuickZone:update(1)
			Expect(#observer:getEntitiesInside()).is(4)

			local exited = {}
			observer:onExit(function(entity)
				exited[entity] = true
				group:remove(entity)
			end)
			observer:unsubscribe(group)

			for _, entity in entities do
				Expect(exited[entity]).is(true)
			end
			Expect(#observer:getEntitiesInside()).is(0)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)

		Test('A callback that disconnects itself does not stop the next callback from firing.', function()
			local position = place(4)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })

			local firstFired, secondFired = false, false
			local disconnectFirst: () -> ()
			disconnectFirst = observer:onEnter(function()
				firstFired = true
				disconnectFirst()
			end)
			observer:onEnter(function()
				secondFired = true
			end)
			QuickZone:update(1)

			Expect(firstFired).is(true)
			Expect(secondFired).is(true)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)

		Test('Disconnecting callbacks after the observer is destroyed does not error.', function()
			local observer = Observer.new({ zones = {}, groups = {} })
			local disconnectEnter = observer:onEnter(function() end)
			local disconnectObserve = observer:observe(function() end)
			observer:destroy()

			local ok, err = pcall(function()
				disconnectEnter()
				disconnectObserve()
			end)
			Expect(if ok then true else err).is(true)
		end)
	end)

	Describe('Destroying twice', function()
		Test('An observer destroyed again from its onDestroy callback does not error.', function()
			local observer = Observer.new({ zones = {}, groups = {} })
			local fired = 0
			observer:onDestroy(function()
				fired += 1
				if fired == 1 then
					observer:destroy()
				end
			end)

			local ok, err = pcall(function()
				observer:destroy()
			end)
			Expect(if ok then true else err).is(true)
			Expect(fired).is(1)
		end)

		Test('An onDestroy callback that disconnects itself does not skip the next one.', function()
			local observer = Observer.new({ zones = {}, groups = {} })
			local group = Group.new()
			local secondFired = { observer = false, group = false }
			for name, object in { observer = observer, group = group } :: { [string]: any } do
				local disconnect
				disconnect = object:onDestroy(function()
					disconnect()
				end)
				object:onDestroy(function()
					secondFired[name] = true
				end)
			end

			observer:destroy()
			group:destroy()
			Expect(secondFired.observer).is(true)
			Expect(secondFired.group).is(true)
		end)

		Test('A group destroyed again from its onDestroy callback does not error.', function()
			local group = Group.new({ entities = { { Position = Vector3.zero } }, autoClean = false })
			local fired = 0
			group:onDestroy(function()
				fired += 1
				if fired == 1 then
					group:destroy()
				end
			end)

			local ok, err = pcall(function()
				group:destroy()
			end)
			Expect(if ok then true else err).is(true)
			Expect(fired).is(1)
		end)

		Test('Destroying a zone, zones, observer or group a second time does nothing.', function()
			local zone = Zone.new({ cframe = CFrame.new(12000, 0, 12500), size = Vector3.one })
			local zones = Zone.fromParts({})
			local observer = Observer.new({ zones = {}, groups = {} })
			local group = Group.new()
			for _, object in { zone, zones, observer, group } :: { any } do
				object:destroy()
				local ok, err = pcall(function()
					object:destroy()
				end)
				Expect(if ok then true else err).is(true)
			end
		end)
	end)

	Describe('Zone occupancy bookkeeping', function()
		local function place(index: number): Vector3
			return Vector3.new(12000 + index * 100, 0, 12600)
		end

		Test('Leaves nothing behind once the entities have left a detached zone.', function()
			local position = place(1)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			QuickZone:update(1)

			for _ = 1, 3 do
				observer:detach(zone)
				QuickZone:update(1)
				Expect(observer:getZoneOfEntity(entity)).is(nil)
				observer:attach(zone)
				QuickZone:update(1)
				Expect(observer:getZoneOfEntity(entity)).is(zone)
			end
			observer:detach(zone)
			QuickZone:update(1)

			Expect(Memberships.zoneOccupants[zone:getId()]).is(nil)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)

		Test('Leaves no update rate behind once its last entity is removed.', function()
			-- A rate no other test uses
			local rate = 37
			local entity = { Position = place(8) }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local observer = Observer.new({ groups = { group }, updateRate = rate, safety = false })
			QuickZone:update(1)
			local hadBucket = Routing.buckets[rate] ~= nil

			group:remove(entity)
			QuickZone:update(1)

			Expect(hadBucket).is(true)
			Expect(Routing.buckets[rate]).is(nil)
			Expect(table.find(Routing.bucketList, rate)).is(nil)

			observer:destroy()
			group:destroy()
		end)

		Test('Leaves nothing behind when the observer, group or entity goes away.', function()
			local zones = {}
			local teardowns: { (QuickZone.Observer<any>, QuickZone.Group<any>, any) -> () } = {
				function(observer, _, _)
					observer:destroy()
				end,
				function(_, group, _)
					group:destroy()
				end,
				function(_, _, entity)
					QuickZone:removeEntity(entity)
				end,
				function(observer, _, _)
					observer:setEnabled(false)
				end,
			}
			local cleanups: { any } = {}
			for i, teardown in teardowns do
				local position = place(i + 1)
				local entity = { Position = position }
				local group = Group.new({ entities = { entity }, autoClean = false })
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
				local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
				QuickZone:update(1)
				Expect(observer:getZoneOfEntity(entity)).is(zone)

				teardown(observer, group, entity)
				table.insert(zones, zone)
				table.insert(cleanups, observer)
				table.insert(cleanups, group)
			end

			for _, zone in zones do
				Expect(Memberships.zoneOccupants[zone:getId()]).is(nil)
			end

			for _, object in cleanups do
				if not Destroyed.isDestroyed(object) then
					object:destroy()
				end
			end
			for _, zone in zones do
				zone:destroy()
			end
		end)

		Test('Leaves nothing behind when an entity moves between zones of one observer.', function()
			local position = place(6)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local first = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local second = Zone.new({ cframe = CFrame.new(position + Vector3.xAxis * 20), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = { first, second }, groups = { group }, safety = false })
			QuickZone:update(1)
			entity.Position = position + Vector3.xAxis * 20
			QuickZone:update(1)
			Expect(observer:getZoneOfEntity(entity)).is(second)

			Expect(Memberships.zoneOccupants[first:getId()]).is(nil)
			Expect(Memberships.zoneOccupants[second:getId()]).is(1)

			observer:destroy()
			Expect(Memberships.zoneOccupants[second:getId()]).is(nil)

			group:destroy()
			first:destroy()
			second:destroy()
		end)
	end)

	Describe('Disabling from callbacks', function()
		Test('Disabling exits every entity even when exit callbacks subscribe more groups.', function()
			local position = Vector3.new(12000, 0, 12900)
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 40 })
			local observer = Observer.new({ zones = { zone }, groups = {}, safety = false })
			local groups, entities = {}, {}
			for i = 1, 8 do
				entities[i] = { Position = position + Vector3.new(i, 0, 0) }
				groups[i] = Group.new({ entities = { entities[i] }, autoClean = false })
				observer:subscribe(groups[i])
			end
			QuickZone:update(1)
			Expect(#observer:getEntitiesInside()).is(8)

			local added = {}
			observer:onExit(function()
				for _ = 1, 64 do
					local group = Group.new()
					table.insert(added, group)
					observer:subscribe(group)
				end
			end)
			observer:setEnabled(false)

			for _, entity in entities do
				Expect(observer:getZoneOfEntity(entity)).is(nil)
			end

			observer:destroy()
			for _, group in groups do
				group:destroy()
			end
			for _, group in added do
				group:destroy()
			end
			zone:destroy()
		end)

		Test('Destroying an observer from an exit callback still exits every other entity.', function()
			local results = {}
			for index, name in { 'disable', 'unsubscribe', 'destroy' } do
				local position = Vector3.new(12000, 0, 12700 + index * 50)
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 40 })
				local entities = {}
				for i = 1, 6 do
					entities[i] = { Position = position + Vector3.new(i, 0, 0) }
				end
				local group = Group.new({ entities = entities, autoClean = false })
				local observer = Observer.new({ zones = { zone }, groups = { group }, safety = false })
				QuickZone:update(1)

				local exits = 0
				observer:onExit(function()
					exits += 1
					-- Does nothing when the observer is already being destroyed
					observer:destroy()
				end)
				if name == 'disable' then
					observer:setEnabled(false)
				elseif name == 'unsubscribe' then
					observer:unsubscribe(group)
				else
					observer:destroy()
				end
				table.insert(results, `{name}: {exits} exits`)

				group:destroy()
				zone:destroy()
			end

			Expect(table.concat(results, ', ')).is('disable: 6 exits, unsubscribe: 6 exits, destroy: 6 exits')
		end)
	end)

	Describe('Nested updates', function()
		Test('An update called from inside a callback does not cost other entities their entries.', function()
			local position = Vector3.new(12000, 0, 12800)
			local entities = { { Position = position }, { Position = position + Vector3.xAxis } }
			local group = Group.new({ entities = entities, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local first = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			local second = Observer.new({ zones = { zone }, groups = { group }, safety = false })
			local nested = false
			first:onEnter(function()
				if not nested then
					nested = true
					QuickZone:update(1)
				end
			end)

			QuickZone:update(1)
			QuickZone:update(1)

			for _, entity in entities do
				Expect(first:getZoneOfEntity(entity)).is(zone)
				Expect(second:getZoneOfEntity(entity)).is(zone)
			end

			first:destroy()
			second:destroy()
			group:destroy()
			zone:destroy()
		end)
	end)

	Describe('Undocumented methods scripts rely on', function()
		Test('Zone:attach and Zone:detach work as Observer:attach and Observer:detach.', function()
			local position = Vector3.new(-51000, 0, 51000)
			local entity = { Position = position }
			local group = Group.new({ entities = { entity }, autoClean = false })
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
			local observer = Observer.new({ zones = {}, groups = { group }, safety = false })

			Expect((zone :: any):attach(observer)).is(zone)
			QuickZone:update(1)
			Expect(observer:getZoneOfEntity(entity)).is(zone)

			Expect((zone :: any):detach(observer)).is(zone)
			QuickZone:update(1)
			Expect(observer:getZoneOfEntity(entity)).is(nil)

			observer:destroy()
			group:destroy()
			zone:destroy()
		end)

		Test(
			'Zones:attach, Zones:detach, Zones:add and Zones:remove keep the container and its observers in step.',
			function()
				local position = Vector3.new(-51000, 0, 52000)
				local entity = { Position = position }
				local group = Group.new({ entities = { entity }, autoClean = false })
				local zones = Zone.fromParts({}, { metadata = 'container' })
				local untyped: any = zones
				local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 10 })
				local observer = Observer.new({ zones = {}, groups = { group }, safety = false })

				Expect(untyped:attach(observer)).is(zones)
				untyped:add(zone)
				Expect(zones:contains(zone)).is_true()
				Expect(zone:getMetadata()).is('container')
				QuickZone:update(1)
				Expect(observer:getZoneOfEntity(entity)).is(zone)

				untyped:remove(zone)
				Expect(zones:contains(zone)).never_is_true()
				QuickZone:update(1)
				Expect(observer:getZoneOfEntity(entity)).is(nil)

				untyped:add(zone)
				Expect(untyped:detach(observer)).is(zones)
				QuickZone:update(1)
				Expect(observer:getZoneOfEntity(entity)).is(nil)

				observer:destroy()
				group:destroy()
				zones:destroy()
				Expect(Destroyed.isDestroyed(zone)).is_true()
			end
		)
	end)
end
