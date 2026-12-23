-- hooks.lua — .lua hook dispatch

local fs		= require("fs")
local project	= require("project")

local hooks		= {}




--------------------------------------------------------------------------------
-- RUN A .lua HOOK IF IT EXISTS IN dir; RETURN true IF IT RAN; ERRORS
-- PROPAGATE (HOOK FAILURE ABORTS THE BUILD)
--------------------------------------------------------------------------------
function hooks.run_hook(build, dir, name)
	local path = dir .. "/" .. name .. ".lua"
	if not fs.is_file(path) then
		return false
	end
	local chunk, err = loadfile(path)
	if not chunk then
		error("hook load failed (" .. path .. "): " .. tostring(err), 0)
	end
	chunk(build)
	return true
end




--------------------------------------------------------------------------------
-- RUN <name> HOOK FOR EVERY PROJECT IN THE DEPENDENCY CHAIN; RETURN true
--------------------------------------------------------------------------------
function hooks.run(build, name)
	local ran = false
	project.each(build, function(build, proj, dir)
		if hooks.run_hook(build, dir, name) then
			ran = true
		end
	end)
	return ran
end




--------------------------------------------------------------------------------
-- RETURN HOOKS MODULE
--------------------------------------------------------------------------------
return hooks
