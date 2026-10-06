--!strict

local Destroyed = {}

Destroyed.metatable = table.freeze({
	__index = table.freeze({
		destroy = function() end,
	}),
})

function Destroyed.fireCallbacks(callbacks: { () -> () }?)
	if not callbacks then
		return
	end

	for _, callback in table.clone(callbacks) do
		task.spawn(callback)
	end
	table.clear(callbacks)
end

return Destroyed
