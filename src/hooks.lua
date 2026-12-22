-- hooks.lua — .lua hook dispatch

local fs = require("fs")

local hooks = {}

-- RUN A .lua HOOK IF IT EXISTS IN dir; ERRORS PROPAGATE (HOOK FAILURE
-- ABORTS THE BUILD)
function hooks.run_hook(build, dir, name)
	local path = dir .. "/" .. name .. ".lua"
	if not fs.is_file(path) then
		return
	end
	local chunk, err = loadfile(path)
	if not chunk then
		error("hook load failed (" .. path .. "): " .. tostring(err), 0)
	end
	chunk(build)
end

return hooks
