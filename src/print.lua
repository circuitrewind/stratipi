
local print	= {}

local label	= ""
local log_file



--------------------------------------------------------------------------------
-- ANSI COLOR CODES
--------------------------------------------------------------------------------
local GREEN	= "\27[32m"
local BLUE	= "\27[34m"
local WHITE	= "\27[1;37m"
local RESET	= "\27[0m"




--------------------------------------------------------------------------------
-- OPEN THE LOG FILE
--------------------------------------------------------------------------------
function print.set_log(path)
	log_file = assert(io.open(path, "w"))
end




--------------------------------------------------------------------------------
-- IS THE LOG FILE OPEN?
--------------------------------------------------------------------------------
function print.logging()
	return log_file ~= nil
end




--------------------------------------------------------------------------------
-- SET THE DEFAULT LABEL USED BY header WITH ONE ARGUMENT
--------------------------------------------------------------------------------
function print.set_label(new_label)
	label = new_label
end




--------------------------------------------------------------------------------
-- WRITE text TO STDOUT AND, WHEN THE LOG IS OPEN, TO THE LOG
--------------------------------------------------------------------------------
function print.output(text)
	io.write(text)
	io.flush()

	if log_file then
		log_file:write(text)
		log_file:flush()
	end
end




--------------------------------------------------------------------------------
-- PLAIN UNLABELED LINE
--------------------------------------------------------------------------------
function print.text(text)
	print.output((text or "") .. "\n")
end




--------------------------------------------------------------------------------
-- header(<text>)          — labeled with the current LABEL
-- header(<label>, <text>) — labeled with <label> for this call
--------------------------------------------------------------------------------
function print.header(...)
	local name, message
	local count = select("#", ...)

	if count == 1 then
		name, message = label, ...
	elseif count == 2 then
		name, message = ...
	else
		error("header: expected 1 or 2 arguments", 2)
	end

	if log_file then
		-- PLAIN TO THE LOG, STYLED TO STDOUT
		log_file:write("\n[" .. name .. "] " .. message .. "\n")
		log_file:flush()

		io.write("\n" .. GREEN .. "[" .. BLUE .. name .. GREEN .. "]"
			.. WHITE .. " " .. message .. RESET .. "\n")
		io.flush()

	else
		print.output("\n" .. GREEN .. "[" .. BLUE .. name .. GREEN .. "]"
			.. WHITE .. " " .. message .. RESET .. "\n")
	end
end




--------------------------------------------------------------------------------
-- RETURN PRINT MODULE
--------------------------------------------------------------------------------
return print
