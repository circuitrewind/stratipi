-- print.lua — colored status output

local print	= {}

local label	= ""




--------------------------------------------------------------------------------
-- ANSI COLOR CODES
--------------------------------------------------------------------------------
local GREEN	= "\27[32m"
local BLUE	= "\27[34m"
local WHITE	= "\27[1;37m"
local RESET	= "\27[0m"




--------------------------------------------------------------------------------
-- LOG MODE (-l): STDOUT STAYS PLAIN FOR THE LOG; THE COLORED COPY GOES TO
-- /dev/tty WHEN ONE CAN BE OPENED. THE -l RE-EXEC SETS log= FOR THE CHILD.
--------------------------------------------------------------------------------
local log_mode = os.getenv("log") ~= nil
local tty_file, tty_tried




--------------------------------------------------------------------------------
-- WRITE text TO /dev/tty IF ONE IS AVAILABLE (BEST EFFORT)
--------------------------------------------------------------------------------
local function tty_write(text)
	if not tty_tried then
		tty_tried = true
		tty_file = io.open("/dev/tty", "w")
	end

	if tty_file then
		tty_file:write(text)
		tty_file:flush()
	end
end




--------------------------------------------------------------------------------
-- SET THE DEFAULT LABEL USED BY header WITH ONE ARGUMENT
--------------------------------------------------------------------------------
function print.set_label(new_label)
	label = new_label
end




--------------------------------------------------------------------------------
-- WRITE A STRING TO STDOUT
--------------------------------------------------------------------------------
function print.output(text)
	io.write(text)
	io.flush()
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

	local colored = "\n" .. GREEN .. "[" .. BLUE .. name .. GREEN .. "]"
		.. WHITE .. " " .. message .. RESET .. "\n"

	if log_mode then
		print.output(colored:gsub("\27%[[0-9;]*m", ""))
		tty_write(colored)
	else
		print.output(colored)
	end
end




--------------------------------------------------------------------------------
-- RETURN PRINT MODULE
--------------------------------------------------------------------------------
return print
