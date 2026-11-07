--!strict

local Log = require(script.Parent.Log)
local Types = require(script.Parent.Parent.Types)

type Destroyable = { phase: Types.Phase, onDestroyCallbacks: { () -> () }? }

local Destroyed = {}

function Destroyed.begin(object: Destroyable): boolean
	if object.phase ~= 'alive' then
		return false
	end
	object.phase = 'destroying'
	return true
end

function Destroyed.finish(object: Destroyable)
	object.phase = 'dead'
	setmetatable(object :: any, nil)
end

function Destroyed.isDestroyed(object: any): boolean
	return type(object) == 'table' and (object.phase == 'destroying' or object.phase == 'dead')
end

function Destroyed.isDead(object: any): boolean
	return type(object) == 'table' and object.phase == 'dead'
end

function Destroyed.connect(object: Destroyable, callback: () -> ()): () -> ()
	if type(callback) ~= 'function' then
		Log.fatal('Expected a callback function, got %s.', nil, typeof(callback))
	end

	local callbacks = object.onDestroyCallbacks or {}
	object.onDestroyCallbacks = callbacks
	table.insert(callbacks, callback)

	return function()
		local idx = table.find(callbacks, callback)
		if idx then
			table.remove(callbacks, idx)
		end
	end
end

function Destroyed.fireCallbacks(callbacks: { () -> () }?)
	if not callbacks then
		return
	end

	for _, callback in table.clone(callbacks) do
		if table.find(callbacks, callback) then
			task.spawn(callback)
		end
	end
	table.clear(callbacks)
end

return Destroyed
