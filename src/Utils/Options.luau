--!strict

-- Warns once per call site about each config key a constructor does not know, naming the likely one or listing the valid ones.

local Log = require(script.Parent.Log)

local Options = {}

local warned = {} :: { [string]: true }

local function suggest(key: string, valid: { string }): string?
	local lower = string.lower(key)
	for _, name in valid do
		local candidate = string.lower(name)
		if candidate == lower or candidate .. 's' == lower or candidate == lower .. 's' then
			return name
		end
	end
	return nil
end

function Options.warnUnknown(functionName: string, config: any, valid: { string })
	if type(config) ~= 'table' then
		return
	end

	for key in config do
		if table.find(valid, key) then
			continue
		end
		local source, line = debug.info(3, 'sl')
		local id = `{functionName}:{if type(key) == 'string' then key else 'array'}:{source}:{line}`
		if warned[id] then
			continue
		end
		warned[id] = true
		local trace = debug.traceback('', 3)
		if type(key) ~= 'string' then
			Log.warn(
				'%s ignores the entries of an array. It takes a table of named options: %s.',
				trace,
				functionName,
				table.concat(valid, ', ')
			)
			continue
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
