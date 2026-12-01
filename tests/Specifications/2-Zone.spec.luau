--!strict
local CollectionService = game:GetService('CollectionService')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local ServerScriptService = game:GetService('ServerScriptService')

local TestFolder = ServerScriptService.Test
local TiniestFolder = TestFolder.Tiniest

local Util = require(TestFolder.Util)

local Types = require(ReplicatedStorage.QuickZone.Types)
local QuickZone = require(ReplicatedStorage.QuickZone)
local Registry = require(ReplicatedStorage.QuickZone.Core.Registry)
local ZoneShapes = require(ReplicatedStorage.QuickZone.Core.ZoneShapes)
local Zone = QuickZone.Zone

local SHAPE_TYPES = Util.SHAPES

type Tiniest = typeof(require(TiniestFolder.tiniest_for_roblox).configure({}))

return function(Tiniest: Tiniest)
	local Describe = Tiniest.describe
	local Test = Tiniest.test
	local Expect = Tiniest.expect
	local Create = Util.create
	local CreatePart = Util.createPart
	local CreateParts = Util.createParts
	local CaptureWarnings = Util.captureWarnings

	Describe('Zone.new', function()
		local cframe = CFrame.identity
		local size = Vector3.one * 20

		Test('Accepts every supported shape type.', function()
			for _, shape in SHAPE_TYPES do
				local zone = Zone.new({ cframe = cframe, size = size, shape = shape :: Types.ShapeType })

				Expect(zone:getShape()).is(shape)
				zone:destroy()
			end
		end)

		Test('Accepts isDynamic and metadata config fields.', function()
			local metadata = { Name = 'QZ', Value = 1000 }
			local zone = Zone.new({ cframe = cframe, size = size, isDynamic = true, metadata = metadata })

			Expect(zone:isDynamic()).is_true()
			Expect(zone:getMetadata()).is(metadata)
			zone:destroy()
		end)

		Test('Creates a default zone with omitted config fields.', function()
			local zone = Zone.new({ cframe = cframe, size = size })

			Expect(zone:getShape()).is('Block')
			Expect(zone:getSize()).is(size)
			Expect(zone:getCFrame()).is(cframe)
			Expect(zone:getPosition()).is(cframe.Position)
			Expect(zone:getMetadata()).is()
			Expect(zone:getReference()).is()
			Expect(zone:isDynamic()).never_is_true()

			zone:destroy()
		end)

		Test('Stores the reference as-is.', function()
			local part = CreatePart()
			local zone = Zone.new({ cframe = cframe, size = size, reference = part })

			Expect(zone:getReference()).is(part)
			zone:destroy()
			part:Destroy()
		end)

		Test('Shape Mesh is accepted quietly alongside a part reference.', function()
			local part = CreatePart()
			local zone: Types.Zone

			local warnings = CaptureWarnings(function()
				zone = Zone.new({ cframe = cframe, size = size, shape = 'Mesh', reference = part })
			end)

			Expect(#warnings).is(0)
			Expect(zone:getShape()).is('Mesh')

			zone:destroy()
			part:Destroy()
		end)

		Test('Shape Mesh warns and falls back to Block without a part reference.', function()
			local attachment: Attachment = Create({ className = 'Attachment' })
			local orphaned: Types.Zone
			local attached: Types.Zone

			local warnings = CaptureWarnings(function()
				orphaned = Zone.new({ cframe = cframe, size = size, shape = 'Mesh' })
				attached = Zone.new({ cframe = cframe, size = size, shape = 'Mesh', reference = attachment })
			end)

			Expect(#warnings).is(2)
			Expect(orphaned:getShape()).is('Block')
			Expect(attached:getShape()).is('Block')

			orphaned:destroy()
			attached:destroy()
			attachment:Destroy()
		end)
	end)

	Describe('Zone.fromPart', function()
		Test('Creates a zone from the part, stores the part as the reference.', function()
			local cframe = CFrame.new(5, 5, 10) * CFrame.Angles(0, math.pi / 4, 0)
			local size = Vector3.one * 10

			for _, shape in SHAPE_TYPES do
				local part = CreatePart({ CFrame = cframe, Size = size, Shape = (Enum.PartType :: any)[shape] })
				local zone = Zone.fromPart(part)

				Expect(zone:getReference()).is(part)
				Expect(zone:getPosition()).is(part.Position)
				Expect(zone:getCFrame()).is(part.CFrame)
				Expect(zone:getSize()).is(size)
				Expect(zone:getShape()).is(shape)

				zone:destroy()
				part:Destroy()
			end
		end)

		Test('WedgePart maps to shape Wedge.', function()
			local part: WedgePart = Create({ className = 'WedgePart' })
			local zone = Zone.fromPart(part)

			Expect(zone:getShape()).is('Wedge')
			zone:destroy()
			part:Destroy()
		end)

		Test('CornerWedgePart maps to shape CornerWedge.', function()
			local part: CornerWedgePart = Create({ className = 'CornerWedgePart' })
			local zone = Zone.fromPart(part)

			Expect(zone:getShape()).is('CornerWedge')
			zone:destroy()
			part:Destroy()
		end)

		Test('MeshPart maps to shape Mesh.', function()
			local part: MeshPart = Create({ className = 'MeshPart' })
			local zone = Zone.fromPart(part)

			Expect(zone:getShape()).is('Mesh')
			zone:destroy()
			part:Destroy()
		end)

		Test('Solid modelled parts map to shape Mesh.', function()
			local part: UnionOperation = Create({ className = 'UnionOperation' })
			local zone = Zone.fromPart(part)

			Expect(zone:getShape()).is('Mesh')
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Zone.fromParts', function()
		Test('Produces one inner zone per part, each referencing its source.', function()
			local seen = {}
			local parts = CreateParts(3)
			local zones = Zone.fromParts(parts)

			Expect(#zones:getZones()).is(#parts)

			for reference, _ in zones:iterReferences() do
				seen[reference] = true
			end

			for _, part in parts do
				Expect(seen[part]).is_true()
			end

			zones:destroy()
			for _, part in parts do
				part:Destroy()
			end
		end)

		Test('Each inner zone independent from its own source.', function()
			local matched = 0
			local partA =
				CreatePart({ CFrame = CFrame.new(10, 0, 0), Size = Vector3.one * 4, Shape = Enum.PartType.Ball })
			local partB = CreatePart({ CFrame = CFrame.new(-10, 5, 0), Size = Vector3.new(6, 2, 8) })
			local zones = Zone.fromParts({ partA, partB })

			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partA then
					Expect(inner:getCFrame()).is(partA.CFrame)
					Expect(inner:getSize()).is(partA.Size)
					Expect(inner:getShape()).is('Ball')
					matched += 1
				elseif reference == partB then
					Expect(inner:getCFrame()).is(partB.CFrame)
					Expect(inner:getSize()).is(partB.Size)
					Expect(inner:getShape()).is('Block')
					matched += 1
				end
			end

			Expect(matched).is(2)
			zones:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Propagates autoSync to every inner zone.', function()
			local matches = 0
			local cframeA = CFrame.new(25, 0, 0)
			local cframeB = CFrame.new(75, 0, 0)
			local partA = CreatePart()
			local partB = CreatePart({ CFrame = CFrame.new(50, 0, 0) })
			local zones = Zone.fromParts({ partA, partB }, { autoSync = true })

			for _, inner in zones:getZones() do
				Expect(inner:isDynamic()).is_true()
			end

			partA.CFrame = cframeA
			partB.CFrame = cframeB
			QuickZone:update(1 / 10)

			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partA then
					Expect(inner:getPosition()).is(cframeA.Position)
					matches += 1
				elseif reference == partB then
					Expect(inner:getPosition()).is(cframeB.Position)
					matches += 1
				end
			end

			Expect(matches).is(2)
			zones:destroy()
			partA:Destroy()
			partB:Destroy()
		end)
	end)

	Describe('Zone.fromChildren', function()
		Test('Only direct BasePart children become zones, nested parts are ignored.', function()
			local parentFolder = Instance.new('Folder')
			local childFolder = Instance.new('Folder')
			local zones

			CreatePart().Parent = childFolder
			CreatePart().Parent = parentFolder
			childFolder.Parent = parentFolder
			parentFolder.Parent = workspace
			zones = Zone.fromChildren(parentFolder)

			Expect(#zones:getZones()).is(1)
			zones:destroy()
			parentFolder:Destroy()
		end)

		Test('Updates as children are added and removed.', function()
			local parentFolder = Instance.new('Folder')
			local partA = CreatePart()
			local partB = CreatePart()
			local zones

			partA.Parent = parentFolder
			parentFolder.Parent = workspace
			zones = Zone.fromChildren(parentFolder)

			Expect(#zones:getZones()).is(1)

			partB.Parent = parentFolder
			task.wait()

			Expect(#zones:getZones()).is(2)

			partA:Destroy()
			task.wait()

			Expect(#zones:getZones()).is(1)
			zones:destroy()
			parentFolder:Destroy()
		end)

		Test('Applies autoSync to existing and late children.', function()
			local synced
			local cframeA = CFrame.new(40, 0, 0)
			local cframeB = CFrame.new(99, 0, 0)
			local parentFolder = Instance.new('Folder')
			local partA = CreatePart()
			local partB = CreatePart({ CFrame = CFrame.new(7, 0, 0) })
			local zones

			partA.Parent = parentFolder
			parentFolder.Parent = workspace
			zones = Zone.fromChildren(parentFolder, { autoSync = true })

			for _, inner in zones:getZones() do
				Expect(inner:isDynamic()).is_true()
			end

			partA.CFrame = cframeA
			QuickZone:update(1 / 10)

			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partA then
					Expect(inner:getPosition()).is(cframeA.Position)
				end
			end

			partB.Parent = parentFolder
			task.wait()

			partB.CFrame = cframeB
			QuickZone:update(1 / 10)

			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partB then
					Expect(inner:isDynamic()).is_true()
					Expect(inner:getPosition()).is(cframeB.Position)
					synced = true
				end
			end

			Expect(synced).is_true()
			zones:destroy()
			parentFolder:Destroy()
		end)
	end)

	Describe('Zone.fromDescendants', function()
		Test('Every BasePart in the descendant tree becomes a zone, not just direct children.', function()
			local parentFolder = Instance.new('Folder')
			local childFolder = Instance.new('Folder')
			local zones

			CreatePart().Parent = childFolder
			CreatePart().Parent = parentFolder
			childFolder.Parent = parentFolder
			parentFolder.Parent = workspace
			zones = Zone.fromDescendants(parentFolder)

			Expect(#zones:getZones()).is(2)
			zones:destroy()
			parentFolder:Destroy()
		end)

		Test('Updates as descendants are added and removed.', function()
			local parentFolder = Instance.new('Folder')
			local childFolder = Instance.new('Folder')
			local partA = CreatePart()
			local partB = CreatePart()
			local zones

			partA.Parent = childFolder
			childFolder.Parent = parentFolder
			parentFolder.Parent = workspace
			zones = Zone.fromDescendants(parentFolder)

			Expect(#zones:getZones()).is(1)

			partB.Parent = childFolder
			task.wait()

			Expect(#zones:getZones()).is(2)

			partA:Destroy()
			task.wait()

			Expect(#zones:getZones()).is(1)
			zones:destroy()
			parentFolder:Destroy()
		end)

		Test('Applies autoSync to existing and late descendants.', function()
			local synced
			local cframeA = CFrame.new(33, 0, 0)
			local cframeB = CFrame.new(-12, 0, 0)
			local parentFolder = Instance.new('Folder')
			local childFolder = Instance.new('Folder')
			local partA = CreatePart()
			local partB = CreatePart()
			local zones

			partA.Parent = childFolder
			childFolder.Parent = parentFolder
			parentFolder.Parent = workspace
			zones = Zone.fromDescendants(parentFolder, { autoSync = true })

			for _, inner in zones:getZones() do
				Expect(inner:isDynamic()).is_true()
			end

			partA.CFrame = cframeA
			QuickZone:update(1 / 10)

			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partA then
					Expect(inner:getPosition()).is(cframeA.Position)
				end
			end

			partB.Parent = childFolder
			task.wait()

			partB.CFrame = cframeB
			QuickZone:update(1 / 10)

			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partB then
					Expect(inner:isDynamic()).is_true()
					Expect(inner:getPosition()).is(cframeB.Position)
					synced = true
				end
			end

			Expect(synced).is_true()
			zones:destroy()
			parentFolder:Destroy()
		end)
	end)

	Describe('Zone.fromTag', function()
		Test('Instances tagged before construction are picked up at construction time.', function()
			local tag = 'QZ_FROM_TAG_PRE_EXISTING'
			local partA = CreatePart()
			local partB = CreatePart()
			local zones

			CollectionService:AddTag(partA, tag)
			CollectionService:AddTag(partB, tag)
			zones = Zone.fromTag(tag)

			Expect(#zones:getZones()).is(2)
			zones:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Updates as tags are added and removed at runtime.', function()
			local tag = 'QZ_FROM_TAG_RUNTIME'
			local partA = CreatePart()
			local partB = CreatePart()
			local zones

			CollectionService:AddTag(partA, tag)
			zones = Zone.fromTag(tag)

			Expect(#zones:getZones()).is(1)

			CollectionService:AddTag(partB, tag)
			task.wait()

			Expect(#zones:getZones()).is(2)

			CollectionService:RemoveTag(partA, tag)
			task.wait()

			Expect(#zones:getZones()).is(1)
			zones:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Tagging a container creates a zone per BasePart descendant.', function()
			local tag = 'QZ_FROM_TAG_CONTAINER'
			local model = Instance.new('Model')
			local folder = Instance.new('Folder')
			local partA = CreatePart()
			local partB = CreatePart()
			local partC = CreatePart()
			local zones

			partB.Parent = folder
			partA.Parent = model
			folder.Parent = model
			model.Parent = workspace
			zones = Zone.fromTag(tag)

			CollectionService:AddTag(model, tag)
			task.wait()

			Expect(#zones:getZones()).is(2)

			partC.Parent = folder
			task.wait()

			Expect(#zones:getZones()).is(3)

			zones:destroy()
			model:Destroy()
			folder:Destroy()
			partA:Destroy()
			partB:Destroy()
			partC:Destroy()
		end)

		Test('Overlapping tags, so a zone can lose one of them.', function()
			local tag = 'QZ_FROM_TAG_OVERLAP'
			local model = Instance.new('Model')
			local part = CreatePart()
			local zones

			part.Parent = model
			model.Parent = workspace
			zones = Zone.fromTag(tag)

			-- Tag the model
			CollectionService:AddTag(model, tag)
			task.wait()

			Expect(#zones:getZones()).is(1)

			-- Tag the part directly
			CollectionService:AddTag(part, tag)
			task.wait()

			Expect(#zones:getZones()).is(1)

			-- Remove tag from model
			CollectionService:RemoveTag(model, tag)
			task.wait()

			Expect(#zones:getZones()).is(1)

			-- Remove tag from part
			CollectionService:RemoveTag(part, tag)
			task.wait()

			Expect(#zones:getZones()).is(0)
			zones:destroy()
			model:Destroy()
			part:Destroy()
		end)

		-- These two clean up also when they fail, as a tagged part left behind would join every later Zones of its tag
		Test('A part whose zone was destroyed gets a new one when a tag claims it again.', function()
			Util.withCleanup(function(track)
				local tag = 'QZ_FROM_TAG_RECLAIM'
				local model = track(Instance.new('Model'))
				local part = track(CreatePart())

				part.Parent = model
				model.Parent = workspace
				CollectionService:AddTag(part, tag)
				CollectionService:AddTag(model, tag)
				local zones = track(Zone.fromTag(tag))
				zones:getZones()[1]:destroy()
				local afterDestroy = #zones:getZones()

				-- The model's tag still claims the part meanwhile
				CollectionService:RemoveTag(part, tag)
				task.wait()
				CollectionService:AddTag(part, tag)
				task.wait()

				Expect(afterDestroy).is(0)
				Expect(#zones:getZones()).is(1)
			end)
		end)

		Test('A part whose zone was destroyed stays without one when it moves.', function()
			Util.withCleanup(function(track)
				local tag = 'QZ_FROM_TAG_DESTROYED_MOVES'
				local folder = track(Instance.new('Folder'))
				local part = track(CreatePart())

				folder.Parent = workspace
				CollectionService:AddTag(part, tag)
				local zones = track(Zone.fromTag(tag))
				zones:getZones()[1]:destroy()

				part.Parent = folder
				task.wait()

				Expect(#zones:getZones()).is(0)
			end)
		end)

		Test('Tagged container outside workspace drops zones, re-parenting restores them.', function()
			local tag = 'QZ_FROM_TAG_ANCESTRY'
			local model = Instance.new('Model')
			local part = CreatePart()
			local zones

			part.Parent = model
			model.Parent = workspace
			CollectionService:AddTag(model, tag)
			zones = Zone.fromTag(tag)

			Expect(#zones:getZones()).is(1)

			model.Parent = nil
			task.wait()

			Expect(#zones:getZones()).is(0)

			model.Parent = workspace
			task.wait()

			Expect(#zones:getZones()).is(1)
			zones:destroy()
			model:Destroy()
			part:Destroy()
		end)

		Test('Destroying a tagged container cleans up descendant zones.', function()
			local tag = 'QZ_FROM_TAG_DESTROY_CONTAINER'
			local model = Instance.new('Model')
			local part = CreatePart()

			part.Parent = model
			model.Parent = workspace
			CollectionService:AddTag(model, tag)
			local zones = Zone.fromTag(tag)

			Expect(#zones:getZones()).is(1)

			model:Destroy()
			task.wait()

			Expect(#zones:getZones()).is(0)
			zones:destroy()
		end)

		Test('Destroying a container cleans up parts that also had direct tags.', function()
			local tag = 'QZ_FROM_TAG_OVERLAP_DESTROY'
			local model = Instance.new('Model')
			local part = CreatePart()

			part.Parent = model
			model.Parent = workspace

			CollectionService:AddTag(part, tag)
			CollectionService:AddTag(model, tag)
			local zones = Zone.fromTag(tag)

			Expect(#zones:getZones()).is(1)

			CollectionService:RemoveTag(part, tag)
			task.wait()

			Expect(#zones:getZones()).is(1)

			model:Destroy()
			task.wait()

			Expect(#zones:getZones()).is(0)
			zones:destroy()
		end)
	end)

	Describe('Zone:setAutoSync', function()
		Test('Enabling on a static zone promotes it to dynamic.', function()
			local part = CreatePart()
			local zone = Zone.fromPart(part)

			Expect(zone:isDynamic()).never_is_true()
			Expect(zone:setAutoSync(true)).is(zone)
			Expect(zone:isDynamic()).is_true()

			zone:destroy()
			part:Destroy()
		end)

		Test('Zone CFrame tracks its reference on every tick.', function()
			local cframe = CFrame.new(50, 0, 0)
			local part = CreatePart()
			local zone = Zone.fromPart(part, { autoSync = true })

			part.CFrame = cframe
			QuickZone:update(1 / 10)

			Expect(zone:getCFrame()).is(cframe)
			zone:destroy()
			part:Destroy()
		end)

		Test('Disabling stops the zone at its last position.', function()
			local cframe = CFrame.new(10, 0, 0)
			local part = CreatePart()
			local zone = Zone.fromPart(part, { autoSync = true })

			part.CFrame = cframe
			QuickZone:update(1 / 10)

			Expect(zone:getPosition()).is(cframe.Position)

			zone:setAutoSync(false)
			part.CFrame = CFrame.new(100, 0, 0)
			QuickZone:update(1 / 10)

			Expect(zone:getPosition()).is(cframe.Position)
			zone:destroy()
			part:Destroy()
		end)

		Test('A zone without a reference starts syncing once it gets one.', function()
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			zone:setAutoSync(true)
			Expect(zone:isDynamic()).is_true()

			zone:setReference(part)
			part.CFrame = CFrame.new(25, 0, 0)
			QuickZone:update(1 / 10)

			Expect(zone:getPosition()).is(Vector3.new(25, 0, 0))
			zone:destroy()
			part:Destroy()
		end)

		Test('Reference size changes propagate to the zone.', function()
			local size = Vector3.one * 20
			local part = CreatePart({ Size = Vector3.one * 10 })
			local zone = Zone.fromPart(part, { autoSync = true })

			part.Size = size
			task.wait()

			Expect(zone:getSize()).is(size)
			zone:destroy()
			part:Destroy()
		end)

		Test('Reference shape changes propagate to the zone.', function()
			local part = CreatePart({ Shape = Enum.PartType.Block })
			local zone = Zone.fromPart(part, { autoSync = true })

			part.Shape = Enum.PartType.Ball
			task.wait()

			Expect(zone:getShape()).is('Ball')
			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Zone:setReference', function()
		Test('Round-trips the reference.', function()
			local part = CreatePart()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })

			Expect(zone:getReference()).is()
			Expect(zone:setReference(part)).is(zone)
			Expect(zone:getReference()).is(part)
			Expect(zone:setReference()).is(zone)
			Expect(zone:getReference()).is()

			zone:destroy()
			part:Destroy()
		end)

		Test('Mesh zones follow the new reference, falling back to Block without a part.', function()
			local partA: MeshPart = Create({
				className = 'MeshPart',
				properties = { CFrame = CFrame.new(300, 0, 0), Size = Vector3.one * 10 },
			})
			local partB: MeshPart = Create({
				className = 'MeshPart',
				properties = { CFrame = CFrame.new(400, 0, 0), Size = Vector3.one * 10 },
			})
			local zone = Zone.fromPart(partA)

			Expect(zone:getShape()).is('Mesh')
			Expect(zone:isPointInside(partA.Position)).is_true()

			zone:setReference(partB)
			zone:sync()

			Expect(zone:getShape()).is('Mesh')
			Expect(zone:isPointInside(partB.Position)).is_true()
			Expect(zone:isPointInside(partA.Position)).never_is_true()

			local warnings = CaptureWarnings(function()
				zone:setReference(nil)
			end)

			Expect(#warnings).is(1)
			Expect(zone:getShape()).is('Block')
			Expect(zone:isPointInside(partB.Position)).is_true()

			zone:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Mesh zones that fell back to Block are Mesh again once the reference is a part.', function()
			local part: MeshPart = Create({
				className = 'MeshPart',
				properties = { CFrame = CFrame.new(500, 0, 0), Size = Vector3.one * 10 },
			})
			local attachment: Attachment = Create({ className = 'Attachment' })
			local zone = Zone.fromPart(part)
			local orphaned: Types.Zone

			CaptureWarnings(function()
				zone:setReference(attachment)
				orphaned = Zone.new({ cframe = part.CFrame, size = part.Size, shape = 'Mesh' })
			end)

			Expect(zone:getShape()).is('Block')
			Expect(orphaned:getShape()).is('Block')

			zone:setReference(part)
			orphaned:setReference(part)

			Expect(zone:getShape()).is('Mesh')
			Expect(orphaned:getShape()).is('Mesh')

			zone:destroy()
			orphaned:destroy()
			part:Destroy()
			attachment:Destroy()
		end)

		Test('Rewires autoSync to the new reference, disconnecting from the old one.', function()
			local size = Vector3.one * 50
			local partA = CreatePart({ Size = Vector3.one * 10 })
			local partB = CreatePart({ Size = Vector3.one * 25 })
			local zone = Zone.fromPart(partA, { autoSync = true })

			Expect(zone:getSize()).is(Vector3.one * 10)

			zone:setReference(partB)

			Expect(zone:getSize()).is(Vector3.one * 25)

			partB.Size = size
			task.wait()

			Expect(zone:getSize()).is(size)

			partA.Size = Vector3.one * 77
			task.wait()

			Expect(zone:getSize()).is(size)
			zone:destroy()
			partA:Destroy()
			partB:Destroy()
		end)
	end)

	Describe('Zone:sync', function()
		Test('Gets details from the reference part.', function()
			local cframe = CFrame.new(50, 0, 0)
			local size = Vector3.one * 20
			local part = CreatePart({ Size = Vector3.one * 10 })
			local zone = Zone.fromPart(part)

			part.CFrame = cframe
			part.Size = size
			part.Shape = Enum.PartType.Ball

			Expect(zone:sync()).is(zone)
			Expect(zone:getCFrame()).is(cframe)
			Expect(zone:getSize()).is(size)
			Expect(zone:getShape()).is('Ball')

			zone:destroy()
			part:Destroy()
		end)

		Test('Reads WorldCFrame from an Attachment reference.', function()
			local cframe = CFrame.new(50, 0, 0)
			local attachment = Instance.new('Attachment')
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10, reference = attachment })

			attachment.WorldCFrame = cframe
			attachment.Parent = workspace
			zone:sync()

			Expect(zone:getCFrame()).is(cframe)
			zone:destroy()
			attachment:Destroy()
		end)
	end)

	Describe('Zone:setDynamic', function()
		Test('Dynamic to static preserves position during the change.', function()
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10, isDynamic = true })

			zone:setCFrame(CFrame.new(100, 0, 0))

			Expect(zone:setDynamic(false)).is(zone)
			Expect(zone:isPointInside(Vector3.new(100, 0, 0))).is_true()
			Expect(zone:isPointInside(Vector3.new(0, 0, 0))).never_is_true()
			zone:destroy()
		end)

		Test('Dynamic to static with autoSync on turns autoSync off.', function()
			local part = CreatePart({ Size = Vector3.one * 10 })
			local zone = Zone.fromPart(part, { autoSync = true })

			Expect(zone:isDynamic()).is_true()

			zone:setDynamic(false)
			part.Size = Vector3.one * 50
			task.wait()

			Expect(zone:getSize()).is(Vector3.one * 10)
			zone:destroy()
			part:Destroy()
		end)

		Test('Static to dynamic moves it to the dynamic tree, so later moves update on tick.', function()
			local origin = Vector3.new(80000, 0, 0)
			local far = Vector3.new(80500, 0, 0)
			local zone = Zone.new({ cframe = CFrame.new(origin), size = Vector3.one * 10 })

			QuickZone:rebuild()

			Expect(zone:isDynamic()).never_is_true()
			Expect(QuickZone:getZonesAtPoint(origin)).has_value(zone)

			zone:setDynamic(true)

			Expect(zone:isDynamic()).is_true()

			zone:setCFrame(CFrame.new(far))
			QuickZone:update(1 / 10)

			Expect(QuickZone:getZonesAtPoint(far)).has_value(zone)
			Expect(QuickZone:getZonesAtPoint(origin)).never_has_value(zone)
			zone:destroy()
		end)
	end)

	Describe('Zone:setCFrame', function()
		Test('CFrame round-trips through getCFrame, preserving both position and rotation.', function()
			local cframe = CFrame.Angles(0, math.pi / 4, 0) + Vector3.new(10, 15, 20)
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 5.5 })

			Expect(zone:setCFrame(cframe)).is(zone)
			Expect(zone:getCFrame()).is(cframe)
			zone:destroy()
		end)

		Test('getCFrame returns the exact CFrame given, scaled and skewed ones too.', function()
			local rng = Random.new(11)
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 5 })
			local mismatches = 0
			for i = 1, 200 do
				local cframe = CFrame.new(
					rng:NextNumber(-3e4, 3e4),
					rng:NextNumber(-3e4, 3e4),
					rng:NextNumber(-3e4, 3e4)
				) * CFrame.fromEulerAnglesXYZ(rng:NextNumber(-7, 7), rng:NextNumber(-7, 7), rng:NextNumber(-7, 7))
				if i % 2 == 0 then
					cframe = CFrame.new(1, 2, 3, 2, 0.3, 0, 0.1, 1.5, 0.2, 0, 0.4, 0.7) * cframe
				end
				zone:setCFrame(cframe)
				local given, kept = { cframe:GetComponents() }, { zone:getCFrame():GetComponents() }
				for c = 1, 12 do
					if given[c] ~= kept[c] then
						mismatches += 1
						break
					end
				end
			end
			zone:destroy()

			Expect(mismatches).is(0)
		end)

		Test('Setting a CFrame equal to the current one records no zone change.', function()
			local cframe = CFrame.new(9000, 0, 9700) * CFrame.Angles(0.3, 0.2, 0.1)
			local zone = Zone.new({ cframe = cframe, size = Vector3.one * 10 })
			QuickZone:rebuild()
			local version = ZoneShapes.staticVersion

			zone:setCFrame(CFrame.new(cframe:GetComponents()))
			QuickZone:rebuild()

			Expect(ZoneShapes.staticVersion).is(version)
			zone:destroy()
		end)

		Test('Zone updates after setCFrame, no tick.', function()
			local point = Vector3.zero
			local cframe = CFrame.new(0, 0, 15)
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10, isDynamic = true })

			Expect(zone:isPointInside(point)).is_true()

			zone:setCFrame(cframe)

			Expect(zone:isPointInside(cframe.Position)).is_true()
			Expect(zone:isPointInside(point)).never_is_true()
			zone:destroy()
		end)
	end)

	Describe('Zone:setPosition', function()
		Test('Position update preserves rotation.', function()
			local rotation = CFrame.Angles(0, math.pi / 4, 0)
			local position = Vector3.new(25, 0, 0)
			local zone = Zone.new({ cframe = rotation, size = Vector3.one * 5.5 })

			Expect(zone:setPosition(position)).is(zone)
			Expect(zone:getPosition()).is(position)
			Expect(zone:getCFrame()).is(rotation + position)
			zone:destroy()
		end)
	end)

	Describe('Zone:setSize', function()
		Test('Shrinking the zone excludes a point that was previously inside.', function()
			local size = Vector3.one * 2.5
			local point = Vector3.new(4, 0, 0)
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })

			Expect(zone:isPointInside(point)).is_true()
			Expect(zone:setSize(size)).is(zone)
			Expect(zone:isPointInside(point)).never_is_true()
			Expect(zone:getSize()).is(size)

			zone:destroy()
		end)
	end)

	Describe('Zone:setShape', function()
		Test('Swapping from Block to Ball changes containment on a corner point.', function()
			local point = Vector3.new(4, 4, 4)
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })

			Expect(zone:isPointInside(point)).is_true()
			Expect(zone:setShape('Ball')).is(zone)
			Expect(zone:getShape()).is('Ball')
			Expect(zone:isPointInside(point)).never_is_true()

			zone:destroy()
		end)

		Test('Swapping to Mesh adopts the part reference, and back again releases it.', function()
			local part: MeshPart = Create({ className = 'MeshPart', properties = { Size = Vector3.one * 10 } })
			local zone = Zone.new({ cframe = part.CFrame, size = part.Size, reference = part })

			Expect(zone:setShape('Mesh')).is(zone)
			Expect(zone:getShape()).is('Mesh')
			Expect(zone:isPointInside(part.Position)).is_true()
			Expect(zone:isPointInside(part.Position + Vector3.new(5.1, 0, 0))).never_is_true()

			zone:setShape('Ball')

			Expect(zone:getShape()).is('Ball')
			Expect(zone:isPointInside(part.Position + Vector3.new(4, 4, 4))).never_is_true()

			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Zone:setMetadata', function()
		Test('Metadata round-trips by identity.', function()
			local metadata = { Name = 'QZ', Value = 1000 }
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })

			Expect(zone:getMetadata()).is()
			Expect(zone:setMetadata(metadata)).is(zone)
			Expect(zone:getMetadata()).is(metadata)
			zone:destroy()
		end)
	end)

	Describe('Zone:getId', function()
		Test('Zones have different IDs.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 5 })
			local zoneB = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 15 })

			Expect(zoneA:getId()).is_a('number')
			Expect(zoneA:getId()).never_is(zoneB:getId())
			zoneA:destroy()
			zoneB:destroy()
		end)
	end)

	Describe('Zone:isPointInside', function()
		local size = Vector3.one * 10
		local rotation = CFrame.Angles(0, math.pi / 4, 0)

		Test('Block: a skewed, scaled CFrame agrees with PointToObjectSpace.', function()
			local cframe =
				CFrame.fromMatrix(Vector3.zero, Vector3.new(2, 0, 0), Vector3.new(1, 1, 0), Vector3.new(0, 0, 1))
			local zone = Zone.new({ cframe = cframe, size = size })
			local rng = Random.new(9)
			for _ = 1, 200 do
				local point = Util.randomOffset(rng, 12)
				local localPoint = cframe:PointToObjectSpace(point)
				local expected = math.abs(localPoint.X) <= 5
					and math.abs(localPoint.Y) <= 5
					and math.abs(localPoint.Z) <= 5
				Expect(zone:isPointInside(point)).is(expected)
			end
			zone:destroy()
		end)

		Test('Block: checks points of aligned and rotated zones.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = size })
			local zoneB = Zone.new({ cframe = rotation, size = size })

			Expect(zoneA:isPointInside(Vector3.zero)).is_true()
			Expect(zoneA:isPointInside(Vector3.new(4.9, 4.9, 4.9))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(5.1, 0, 0))).never_is_true()
			Expect(zoneA:isPointInside(Vector3.new(100, 0, 0))).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.zero) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(4.9, 4.9, 4.9)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(5.1, 0, 0)) :: Vector3)).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(100, 0, 0)) :: Vector3)).never_is_true()
			Expect(zoneA:isPointInside(Vector3.new(5, 0, 0))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(-5, 0, 0))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(5, 5, 5))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(5, 5, 0))).is_true()

			zoneA:destroy()
			zoneB:destroy()
		end)

		Test('Ball: checks points of aligned and rotated zones.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = size, shape = 'Ball' })
			local zoneB = Zone.new({ cframe = rotation, size = size, shape = 'Ball' })

			Expect(zoneA:isPointInside(Vector3.zero)).is_true()
			Expect(zoneA:isPointInside(Vector3.new(4.9, 0, 0))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(5.1, 0, 0))).never_is_true()
			Expect(zoneA:isPointInside(Vector3.new(4.9, 4.9, 4.9))).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.zero) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(4.9, 0, 0)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(5.1, 0, 0)) :: Vector3)).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(4.9, 4.9, 4.9)) :: Vector3)).never_is_true()

			zoneA:destroy()
			zoneB:destroy()
		end)

		Test('Cylinder: checks points of aligned and rotated zones.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = size, shape = 'Cylinder' })
			local zoneB = Zone.new({ cframe = rotation, size = size, shape = 'Cylinder' })

			Expect(zoneA:isPointInside(Vector3.zero)).is_true()
			Expect(zoneA:isPointInside(Vector3.new(4.9, 0, 0))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(4.9, 4.9, 0))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(0, 4.9, 4.9))).never_is_true()
			Expect(zoneA:isPointInside(Vector3.new(0, 100, 0))).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.zero) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(4.9, 0, 0)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(4.9, 4.9, 0)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(0, 4.9, 4.9)) :: Vector3)).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(0, 100, 0)) :: Vector3)).never_is_true()

			zoneA:destroy()
			zoneB:destroy()
		end)

		Test('Wedge: checks points of aligned and rotated zones.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = size, shape = 'Wedge' })
			local zoneB = Zone.new({ cframe = rotation, size = size, shape = 'Wedge' })

			Expect(zoneA:isPointInside(Vector3.new(0, -4, 0))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(0, -4, 4))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(0, 4.9, -4.9))).never_is_true()
			Expect(zoneA:isPointInside(Vector3.new(100, 0, 0))).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(0, -4, 0)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(0, -4, 4)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(0, 4.9, -4.9)) :: Vector3)).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(100, 0, 0)) :: Vector3)).never_is_true()

			zoneA:destroy()
			zoneB:destroy()
		end)

		Test('CornerWedge: checks points of aligned and rotated zones.', function()
			local zoneA = Zone.new({ cframe = CFrame.identity, size = size, shape = 'CornerWedge' })
			local zoneB = Zone.new({ cframe = rotation, size = size, shape = 'CornerWedge' })

			Expect(zoneA:isPointInside(Vector3.new(0, -4, 0))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(4, -4, -4))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(0, 4.9, 4.9))).never_is_true()
			Expect(zoneA:isPointInside(Vector3.new(-4.9, 4.9, -4.9))).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(0, -4, 0)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(4, -4, -4)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(0, 4.9, 4.9)) :: Vector3)).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(-4.9, 4.9, -4.9)) :: Vector3)).never_is_true()

			zoneA:destroy()
			zoneB:destroy()
		end)

		Test('Mesh: checks points of aligned and rotated zones.', function()
			local partA: MeshPart = Create({ className = 'MeshPart', properties = { Size = size } })
			local partB: MeshPart = Create({ className = 'MeshPart', properties = { CFrame = rotation, Size = size } })
			local zoneA = Zone.fromPart(partA)
			local zoneB = Zone.fromPart(partB)

			Expect(zoneA:isPointInside(Vector3.zero)).is_true()
			Expect(zoneA:isPointInside(Vector3.new(4.9, 4.9, 4.9))).is_true()
			Expect(zoneA:isPointInside(Vector3.new(5.1, 0, 0))).never_is_true()
			Expect(zoneA:isPointInside(Vector3.new(100, 0, 0))).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.zero) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(4.9, 4.9, 4.9)) :: Vector3)).is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(5.1, 0, 0)) :: Vector3)).never_is_true()
			Expect(zoneB:isPointInside(rotation:PointToWorldSpace(Vector3.new(100, 0, 0)) :: Vector3)).never_is_true()

			zoneA:destroy()
			zoneB:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Mesh: every interior point of a rotated, offset part is inside despite float error.', function()
			local part: MeshPart = Create({
				className = 'MeshPart',
				properties = {
					CFrame = CFrame.new(13.7, 4.2, -9.1) * CFrame.Angles(0.3, 1.1, 0.7),
					Size = Vector3.new(20, 10, 30),
				},
			})
			local zone = Zone.fromPart(part)
			local rng = Random.new(1)
			local misses = 0

			for _ = 1, 500 do
				local localPoint = Vector3.new(
					rng:NextNumber(-0.49, 0.49),
					rng:NextNumber(-0.49, 0.49),
					rng:NextNumber(-0.49, 0.49)
				) * part.Size
				if not zone:isPointInside(part.CFrame:PointToWorldSpace(localPoint) :: Vector3) then
					misses += 1
				end
			end

			Expect(misses).is(0)

			zone:destroy()
			part:Destroy()
		end)

		Test('Mesh: points clearly outside a rotated part stay outside.', function()
			local part: MeshPart = Create({
				className = 'MeshPart',
				properties = {
					CFrame = CFrame.new(13.7, 4.2, -9.1) * CFrame.Angles(0.3, 1.1, 0.7),
					Size = Vector3.new(20, 10, 30),
				},
			})
			local zone = Zone.fromPart(part)

			Expect(zone:isPointInside(part.CFrame:PointToWorldSpace(Vector3.new(10.05, 0, 0)) :: Vector3)).never_is_true()
			Expect(zone:isPointInside(part.CFrame:PointToWorldSpace(Vector3.new(0, -5.05, 0)) :: Vector3)).never_is_true()
			Expect(zone:isPointInside(part.CFrame:PointToWorldSpace(Vector3.new(0, 0, 15.05)) :: Vector3)).never_is_true()

			zone:destroy()
			part:Destroy()
		end)

		Test('Mesh: survives a switch between the static and dynamic trees.', function()
			local part: MeshPart = Create({ className = 'MeshPart', properties = { Size = size } })
			local zone = Zone.fromPart(part)

			Expect(zone:setDynamic(true)).is(zone)
			Expect(zone:getShape()).is('Mesh')
			Expect(zone:isPointInside(Vector3.new(4.9, 4.9, 4.9))).is_true()
			Expect(zone:isPointInside(Vector3.new(5.1, 0, 0))).never_is_true()

			zone:setDynamic(false)

			Expect(zone:getShape()).is('Mesh')
			Expect(zone:isPointInside(Vector3.new(4.9, 4.9, 4.9))).is_true()
			Expect(zone:isPointInside(Vector3.new(5.1, 0, 0))).never_is_true()

			zone:destroy()
			part:Destroy()
		end)
	end)

	Describe('Zone:onDestroy', function()
		Test('Connected callbacks fire on destroy, calling the disconnect function unbinds them.', function()
			local firedA, firedB = 0, 0
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })

			zone:onDestroy(function()
				firedA += 1
			end)
			zone:onDestroy(function()
				firedB += 1
			end)()

			zone:destroy()
			Expect(firedA).is(1)
			Expect(firedB).is(0)
		end)
	end)

	Describe('Zone:destroy', function()
		Test('Zones created right after others are destroyed reuse their storage.', function()
			local zones, slots = {}, {}
			for i = 1, 50 do
				zones[i] = Zone.new({ cframe = CFrame.new(12000 + i * 20, 0, 13400), size = Vector3.one })
				slots[(zones[i] :: any).slot] = true
			end
			for _, zone in zones do
				zone:destroy()
			end

			-- No tick in between, as when a map is torn down and rebuilt in one frame
			local reused = 0
			for i = 1, 50 do
				zones[i] = Zone.new({ cframe = CFrame.new(12000 + i * 20, 0, 13400), size = Vector3.one })
				if slots[(zones[i] :: any).slot] then
					reused += 1
				end
			end
			for _, zone in zones do
				zone:destroy()
			end
			Expect(reused).is(50)
		end)

		Test('A late reference Size signal after destroy does not resize the zone that reused its storage.', function()
			local part = CreatePart({ CFrame = CFrame.new(12000, 0, 13000), Size = Vector3.one * 4 })
			local zone = Zone.fromPart(part, { autoSync = true })
			QuickZone:rebuild()

			part.Size = Vector3.one * 40
			local slot = (zone :: any).slot
			zone:destroy()
			QuickZone:rebuild()
			local reused = Zone.new({ cframe = CFrame.new(12000, 0, 13100), size = Vector3.one * 2 })
			task.wait()

			Expect((reused :: any).slot).is(slot)
			Expect(reused:getSize()).is(Vector3.one * 2)

			reused:destroy()
			part:Destroy()
		end)

		Test('A zone created without a CFrame errors without breaking later tree updates.', function()
			local ok = pcall(function()
				Zone.new({ size = Vector3.one } :: any)
			end)
			Expect(ok).is(false)

			local rebuilt, err = pcall(function()
				QuickZone:rebuild()
			end)
			Expect(if rebuilt then true else err).is(true)

			local position = Vector3.new(12000, 0, 13200)
			local zone = Zone.new({ cframe = CFrame.new(position), size = Vector3.one * 4 })
			QuickZone:rebuild()
			Expect(table.find(QuickZone:getZonesAtPoint(position), zone)).never_is(nil)
			zone:destroy()
		end)

		Test('Destroying a zone again while it is being destroyed does nothing.', function()
			local fired = 0
			local zone = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 10 })
			zone:onDestroy(function()
				fired += 1
				if fired == 1 then
					zone:destroy()
				end
			end)
			zone:destroy()
			QuickZone:rebuild()

			-- New zones must not share the destroyed zone's storage
			local positionA, positionB = Vector3.new(100, 0, 0), Vector3.new(-100, 0, 0)
			local zoneA = Zone.new({ cframe = CFrame.new(positionA), size = Vector3.one * 10 })
			local zoneB = Zone.new({ cframe = CFrame.new(positionB), size = Vector3.one * 10 })

			Expect(zoneA:getPosition()).is(positionA)
			Expect(zoneB:getPosition()).is(positionB)
			zoneA:destroy()
			Expect(zoneB:isPointInside(positionB)).is(true)
			zoneB:destroy()
			Expect(fired).is(1)
		end)

		Test('A callback during destroy cannot keep a destroyed zone auto-syncing.', function()
			local part = CreatePart({ CFrame = CFrame.new(0, 3000, 0), Size = Vector3.one * 10 })
			local zone = Zone.fromPart(part, { isDynamic = true, autoSync = true })
			local slot = (zone :: any).slot
			zone:onDestroy(function()
				zone:setReference(part)
			end)
			zone:destroy()
			local stillSyncing = Registry.autoSyncZones[slot] ~= nil

			part.Size = Vector3.one * 20
			part.CFrame = CFrame.new(0, 3100, 0)
			task.wait() -- Deferred property signals
			local resized = (ZoneShapes.shapeFilledHalfSizes[slot] :: Vector3?) ~= nil
			local updated = pcall(QuickZone.update, QuickZone, 1)
			local moved = (ZoneShapes.shapePositions[slot] :: Vector3?) ~= nil

			-- Leave no broken state behind for later tests
			Registry.autoSyncZones[slot] = nil
			ZoneShapes.shapeFilledHalfSizes[slot] = nil
			ZoneShapes.shapePositions[slot] = nil
			part:Destroy()
			QuickZone:rebuild()

			Expect(stillSyncing).is(false)
			Expect(resized).is(false)
			Expect(updated).is(true)
			Expect(moved).is(false)
		end)
	end)

	-- Zones are covered below.
	Describe('Zones', function()
		Test('Zones:contains only returns true for zones owned by this container.', function()
			local parts = CreateParts(2)
			local zones = Zone.fromParts(parts)
			local outer = Zone.new({ cframe = CFrame.identity, size = Vector3.one * 5 })

			for _, inner in zones:getZones() do
				Expect(zones:contains(inner)).is_true()
			end

			Expect(zones:contains(outer)).never_is_true()

			zones:destroy()
			outer:destroy()
			for _, part in parts do
				part:Destroy()
			end
		end)

		Test(
			'Zones:getZones, Zones:getReferences, Zones:iterZones, and Zones:iterReferences each yield every entry once.',
			function()
				local zoneCount = 0
				local seenZones: { [Types.Zone]: number }, seenReferences: { [Attachment | BasePart | Bone]: number } =
					{}, {}
				local parts = CreateParts(3)
				local zones = Zone.fromParts(parts)

				Expect(#zones:getZones()).is(#parts)
				Expect(#zones:getReferences()).is(#parts)

				for zone in zones:iterZones() do
					zoneCount += 1
					seenZones[zone] = (seenZones[zone] or 0) + 1
				end

				Expect(zoneCount).is(#parts)
				for _, zone in zones:getZones() do
					Expect(seenZones[zone]).is(1)
				end

				for reference, _ in zones:iterReferences() do
					seenReferences[reference] = (seenReferences[reference] or 0) + 1
				end

				for _, part in parts do
					Expect(seenReferences[part]).is(1)
				end

				zones:destroy()
				for _, part in parts do
					part:Destroy()
				end
			end
		)

		Test('Propagates setDynamic to every inner zone.', function()
			local parts = CreateParts(2)
			local zones = Zone.fromParts(parts)

			Expect(zones:isDynamic()).never_is_true()
			Expect(zones:setDynamic(true)).is(zones)
			Expect(zones:isDynamic()).is_true()
			for _, inner in zones:getZones() do
				Expect(inner:isDynamic()).is_true()
			end

			zones:destroy()
			for _, part in parts do
				part:Destroy()
			end
		end)

		Test('Propagates setMetadata to every inner zone.', function()
			local metadata = { Value = 5 }
			local parts = CreateParts(2)
			local zones = Zone.fromParts(parts)

			Expect(zones:setMetadata(metadata)).is(zones)
			Expect(zones:getMetadata()).is(metadata)
			for _, inner in zones:getZones() do
				Expect(inner:getMetadata()).is(metadata)
			end

			zones:destroy()
			for _, part in parts do
				part:Destroy()
			end
		end)

		Test('Zones:setAutoSync makes every inner zone dynamic and follow its reference.', function()
			local matches = 0
			local cframeA = CFrame.new(50, 0, 0)
			local cframeB = CFrame.new(150, 0, 0)
			local partA = CreatePart()
			local partB = CreatePart({ CFrame = CFrame.new(100, 0, 0) })
			local zones = Zone.fromParts({ partA, partB })

			Expect(zones:setAutoSync(true)).is(zones)
			for _, inner in zones:getZones() do
				Expect(inner:isDynamic()).is_true()
			end

			partA.CFrame = cframeA
			partB.CFrame = cframeB
			QuickZone:update(1 / 10)

			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partA then
					Expect(inner:getPosition()).is(cframeA.Position)
					matches += 1
				elseif reference == partB then
					Expect(inner:getPosition()).is(cframeB.Position)
					matches += 1
				end
			end

			Expect(matches).is(2)
			zones:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('A config of false counts as no config.', function()
			local part = CreatePart()
			local zones = Zone.fromParts({ part }, false :: any)

			Expect(zones:isDynamic()).never_is_true()
			zones:destroy()

			local ok, zone = pcall(Zone.fromPart, part, false :: any)
			local dynamic = ok and zone:isDynamic()
			if ok then
				zone:destroy()
			end
			part:Destroy()
			Expect(ok).is_true()
			Expect(dynamic).never_is_true()
		end)

		Test('A Zones that stops auto-syncing gives late zones dynamic and not syncing.', function()
			local parentFolder = Instance.new('Folder')
			parentFolder.Parent = workspace
			local zones = Zone.fromChildren(parentFolder, { autoSync = true })
			zones:setAutoSync(false)
			Expect(zones:isDynamic()).is_true()

			local part = CreatePart({ CFrame = CFrame.new(30, 0, 0) })
			part.Parent = parentFolder
			task.wait()

			local late = zones:getZones()[1]
			Expect(late:isDynamic()).is_true()
			part.CFrame = CFrame.new(60, 0, 0)
			QuickZone:update(1 / 10)
			Expect(late:getPosition()).is(Vector3.new(30, 0, 0))

			zones:destroy()
			parentFolder:Destroy()
		end)

		Test('A Zones made static gives late zones static and not syncing.', function()
			local parentFolder = Instance.new('Folder')
			parentFolder.Parent = workspace
			local zones = Zone.fromChildren(parentFolder, { autoSync = true })
			zones:setDynamic(false)
			Expect(zones:isDynamic()).never_is_true()

			local part = CreatePart({ CFrame = CFrame.new(30, 0, 0) })
			part.Parent = parentFolder
			task.wait()

			local late = zones:getZones()[1]
			Expect(late:isDynamic()).never_is_true()
			part.CFrame = CFrame.new(60, 0, 0)
			QuickZone:update(1 / 10)
			Expect(late:getPosition()).is(Vector3.new(30, 0, 0))

			zones:destroy()
			parentFolder:Destroy()
		end)

		Test('Zones:sync pulls every inner zone from its own reference.', function()
			local matches = 0
			local partA = CreatePart()
			local partB = CreatePart({ CFrame = CFrame.new(100, 0, 0) })
			local zones = Zone.fromParts({ partA, partB }, { isDynamic = true })

			partA.CFrame = CFrame.new(50, 0, 0)
			partB.CFrame = CFrame.new(150, 0, 0)

			Expect(zones:sync()).is(zones)
			for reference, inner in zones:iterReferences() do
				if inner == nil then
					continue
				end
				if reference == partA then
					Expect(inner:getPosition()).is(Vector3.new(50, 0, 0))
					matches += 1
				elseif reference == partB then
					Expect(inner:getPosition()).is(Vector3.new(150, 0, 0))
					matches += 1
				end
			end

			Expect(matches).is(2)
			zones:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Zones:isPointInside returns true if the point is inside any inner zone.', function()
			local partA = CreatePart({ Size = Vector3.one * 10 })
			local partB = CreatePart({ CFrame = CFrame.new(100, 0, 0), Size = Vector3.one * 10 })
			local zones = Zone.fromParts({ partA, partB })

			Expect(zones:isPointInside(Vector3.zero)).is_true()
			Expect(zones:isPointInside(Vector3.new(100, 0, 0))).is_true()
			Expect(zones:isPointInside(Vector3.new(50, 0, 0))).never_is_true()

			zones:destroy()
			partA:Destroy()
			partB:Destroy()
		end)

		Test('Connected callbacks fire on destroy, calling the disconnect function unbinds them.', function()
			local firedA, firedB = 0, 0
			local parts = CreateParts(2)
			local zones = Zone.fromParts(parts)

			zones:onDestroy(function()
				firedA += 1
			end)
			zones:onDestroy(function()
				firedB += 1
			end)()

			for _, part in parts do
				part:Destroy()
			end

			zones:destroy()
			Expect(firedA).is(1)
			Expect(firedB).is(0)
		end)
	end)
end
