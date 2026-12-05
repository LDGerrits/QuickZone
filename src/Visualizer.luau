--!strict

local RunService = game:GetService('RunService')

local Config = require(script.Parent.Config)
local Links = require(script.Parent.Core.Links)
local Registry = require(script.Parent.Core.Registry)
local ZoneShapes = require(script.Parent.Core.ZoneShapes)
local Types = require(script.Parent.Types)

local slotObservers = Links.slotObservers
local zoneIdToZoneObj = Registry.zoneIdToZoneObj
local zoneSlotIds = ZoneShapes.zoneSlotIds
local shapeTypes = ZoneShapes.shapeTypes
local shapeFilledHalfSizes = ZoneShapes.shapeFilledHalfSizes
local dynamicSlots = ZoneShapes.dynamicSlots

local debugConnection: RBXScriptConnection?
local debugFolder: Folder?

type DebugVisual = {
	adornment: any,
	shape: Types.ShapeType,
	zone: Types.InternalZone,
}

local debugVisuals = {} :: { [number]: DebugVisual }

local Visualizer = {}

function Visualizer.setEnabled(enabled: boolean)
	if debugConnection then
		debugConnection:Disconnect()
		debugConnection = nil
	end
	if debugFolder then
		debugFolder:Destroy()
		debugFolder = nil
	end
	table.clear(debugVisuals)

	if not enabled then
		return
	end

	local newDebugFolder = Instance.new('Folder')
	newDebugFolder.Name = 'QuickZone_Debug_Visuals'
	newDebugFolder.Parent = workspace
	debugFolder = newDebugFolder

	local function getOrCreateVisual(slot: number): DebugVisual
		local zone = zoneIdToZoneObj[zoneSlotIds[slot]]
		local shape: Types.ShapeType = zone:getShape()

		local visual = debugVisuals[slot]
		if visual then
			if visual.shape == shape and visual.zone == zone then
				return visual
			end
			visual.adornment:Destroy()
		end

		local className = if shape == 'Ball'
			then 'SphereHandleAdornment'
			elseif shape == 'Cylinder' then 'CylinderHandleAdornment'
			else 'BoxHandleAdornment'
		local adornment: any = Instance.new(className :: any)
		adornment.Name = 'Zone_' .. zone:getId()
		adornment.Adornee = workspace.Terrain
		adornment.Transparency = Config.Debug.transparency
		adornment.AlwaysOnTop = true
		adornment.ZIndex = 1
		adornment.Parent = debugFolder
		local newVisual: DebugVisual = { adornment = adornment, shape = shape, zone = zone }
		debugVisuals[slot] = newVisual
		return newVisual
	end

	local loopEvent: RBXScriptSignal<number> = RunService:IsClient() and RunService.PreRender or RunService.Heartbeat

	debugConnection = loopEvent:Connect(function()
		for slot in shapeTypes do
			local cframe = ZoneShapes.cframeOf(slot)
			local visual = getOrCreateVisual(slot)
			local box = visual.adornment
			local halfSize = shapeFilledHalfSizes[slot]
			local size = halfSize * 2

			local isActive = slotObservers[slot] ~= nil
			local color
			if dynamicSlots[slot] then
				color = isActive and Config.Debug.dynamicActive or Config.Debug.dynamicInactive
			else
				color = isActive and Config.Debug.staticActive or Config.Debug.staticInactive
			end

			if visual.shape == 'Ball' then
				box.Radius = halfSize.X
				box.CFrame = cframe
			elseif visual.shape == 'Cylinder' then
				box.Radius = halfSize.Y
				box.Height = size.X
				box.CFrame = cframe * CFrame.Angles(0, math.rad(90), 0)
			else
				box.Size = size
				box.CFrame = cframe
			end
			box.Color3 = color
		end

		for id, box in debugVisuals do
			if not shapeTypes[id] then
				box.adornment:Destroy()
				debugVisuals[id] = nil
			end
		end
	end)
end

return Visualizer
