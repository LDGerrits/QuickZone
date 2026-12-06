--!strict

-- Warns about config keys a constructor does not know, and suggests the one most likely meant.

local Log = require(script.Parent.Log)

local Options = {}

local function distance(a: string, b: string): number
	local previous = table.create(#b + 1, 0)
	for j = 1, #b + 1 do
		previous[j] = j - 1
	end
	for i = 1, #a do
		local current = { i }
		for j = 1, #b do
			local cost = if string.byte(a, i) == string.byte(b, j) then 0 else 1
			current[j + 1] = math.min(previous[j + 1] + 1, current[j] + 1, previous[j] + cost)
		end
		previous = current
	end
	return previous[#b + 1]
end

local function suggest(key: string, valid: { string }): string?
	local lower = string.lower(key)
	local best: string? = nil
	local bestDistance = 3
	for _, name in valid do
		local candidate = string.lower(name)
		if candidate == lower or candidate .. 's' == lower or candidate == lower .. 's' then
			return name
		end
		local d = distance(lower, candidate)
		if d < bestDistance then
			best, bestDistance = name, d
		end
	end
	return best
end

function Options.warnUnknown(functionName: string, config: any, valid: { string })
	if type(config) ~= 'table' then
		return
	end

	local known = {}
	for _, name in valid do
		known[name] = true
	end

	for key in config do
		if known[key] then
			continue
		end
		local trace = debug.traceback('', 3)
		if type(key) ~= 'string' then
			Log.warn(
				'%s ignores the entries of an array. It takes a table of named options: %s.',
				trace,
				functionName,
				table.concat(valid, ', ')
			)
			return
		end
		local suggestion = suggest(key, valid)
		if suggestion then
			Log.warn("%s ignores the unknown option '%s'. Did you mean '%s'?", trace, functionName, key, suggestion)
		else
			Log.warn(
				"%s ignores the unknown option '%s'. Its options are: %s.",
				trace,
				functionName,
				key,
				table.concat(valid, ', ')
			)
		end
	end
end

return Options
