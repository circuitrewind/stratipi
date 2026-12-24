-- str.lua — generic string helpers

local str = {}




--------------------------------------------------------------------------------
-- TRIM LEADING AND TRAILING WHITESPACE
--------------------------------------------------------------------------------
function str.trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end




--------------------------------------------------------------------------------
-- SPLIT ON THE FIRST OCCURRENCE OF sep: RETURNS before, after;
-- IF sep IS ABSENT, RETURNS (s, nil)
--------------------------------------------------------------------------------
function str.split(s, sep)
	local i = s:find(sep, 1, true)

	if not i then
		return s, nil
	end

	return s:sub(1, i - 1), s:sub(i + #sep)
end




--------------------------------------------------------------------------------
-- RETURN s UP TO THE FIRST #, TRAILING WHITESPACE BEFORE IT REMOVED
--------------------------------------------------------------------------------
function str.strip_comment(s)
	local i = s:find("#", 1, true)

	if not i then
		return s
	end

	return (s:sub(1, i - 1):gsub("%s+$", ""))
end




--------------------------------------------------------------------------------
-- RETURN STRING MODULE
--------------------------------------------------------------------------------
return str
