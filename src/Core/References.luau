--!strict

local State = require(script.Parent.State)
local Types = require(script.Parent.Parent.Types)

local entityData = State.entityData
local referenceToEntity = State.referenceToEntity

local References = {}

function References.entityOf(x: any): Types.Entity
	if entityData[x] then
		return x
	end
	return referenceToEntity[x] or x
end

return References
