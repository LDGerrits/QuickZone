--!strict

local Log = {}

local function formatLog(messageTemplate: string, trace: string?, ...: any): string
	local messageText = `[QuickZone] {string.format(messageTemplate, ...)}`
	local finalTrace = trace or debug.traceback('', 3)

	if finalTrace ~= '' then
		messageText ..= ` \n---- Stack trace ----\n{finalTrace}`
	end

	return (messageText:gsub('\n', '\n    '))
end

function Log.warn(message: string, trace: string?, ...: any)
	warn(formatLog(message, trace, ...))
end

function Log.fatal(message: string, trace: string?, ...: any)
	error(formatLog(message, trace, ...), 0)
end

function Log.nonFatal(message: string, trace: string?, ...: any)
	task.spawn(error :: any, formatLog(message, trace, ...), 0)
end

function Log.checkCallback(callback: any)
	if type(callback) ~= 'function' then
		Log.fatal('Expected a callback function, got %s.', nil, typeof(callback))
	end
end

function Log.describe(value: any): string
	if value == nil then
		return 'nil'
	elseif typeof(value) == 'Instance' then
		return `the {value.ClassName} '{value.Name}'`
	elseif type(value) == 'table' then
		return if rawget(value, 1) ~= nil then 'an array' else 'a table'
	end
	return `{typeof(value)} {tostring(value)}`
end

return Log
