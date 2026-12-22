-- uid.lua — fix file/folder ownership inside an image root per a METALOG

local fs = require("fs")
local print = require("print")

local uid = {}

-- LOAD A name -> id MAP FROM A passwd/group STYLE FILE
local function load_map(path)
	local map = {}
	for line in io.lines(path) do
		local name, id = line:match("^([^:]+):[^:]+:([^:]+)")
		if name and id then
			map[name] = id
		end
	end
	return map
end

-- APPLY METALOG OWNERSHIP INSIDE root; ERRORS ABORT (THE BUILD CATCHES THEM)
function uid.apply(metalog, root)
	if not fs.is_file(metalog) then
		error("metalog not found: " .. metalog, 0)
	end
	if not fs.is_dir(root) then
		error("disk image root not found: " .. root, 0)
	end

	local passwd = root .. "/etc/passwd"
	local group = root .. "/etc/group"
	if not fs.is_file(passwd) or not fs.is_file(group) then
		error("image root lacks /etc/passwd or /etc/group", 0)
	end

	local users = load_map(passwd)
	local groups = load_map(group)

	for line in io.lines(metalog) do
		line = line:gsub("^[ \t]+", "")
		local raw = line:match("^[^ \t]+") or ""
		if raw ~= "" then
			-- UNESCAPE THE SAME SEQUENCES THE AWK VERSION DID
			local path = raw:gsub("\\s", " "):gsub("\\t", "\t")
				:gsub("\\n", "\n"):gsub("\\#", "#"):gsub("\\\\", "\\")

			if path:sub(1, 2) ~= "./" then
				error("path does not start with ./ : " .. path, 0)
			end
			if path:sub(1, 3) == "../" or path:find("/../", 1, true)
					or path:sub(-3) == "/.." or path == ".." then
				error("path escapes image root: " .. path, 0)
			end

			-- PARSE uname=/gname= FROM THE REMAINING FIELDS
			local uname, gname
			for field in line:sub(#raw + 1):gmatch("%S+") do
				local key, value = field:match("^([^=]+)=([^=]*)$")
				if key == "uname" then
					uname = value
				elseif key == "gname" then
					gname = value
				end
			end

			-- WE DONT NEED TO CHANGE ROOT/WHEEL, ITS ALREADY SET
			if not (uname == "root" and gname == "wheel") then
				local uid = (uname ~= nil and users[uname]) or ""
				local gid = (gname ~= nil and groups[gname]) or ""
				if uname ~= nil and uid == "" then
					error("unknown user in metalog: " .. uname
						.. " for path: " .. path, 0)
				end
				if gname ~= nil and gid == "" then
					error("unknown group in metalog: " .. gname
						.. " for path: " .. path, 0)
				end

				-- NOTHING RESOLVABLE > NOTHING TO DO
				if not (uid == "" and gid == "") then
					print.output(string.format("%s - %s(%s) %s(%s)\n",
						path:sub(2), uname or "", uid, gname or "", gid))
					local fullpath = root .. "/" .. path:sub(3)
					fs.chown(uid, gid, fullpath)
				end
			end
		end
	end
	print.output("UID/GID ownership applied successfully\n")
end

return uid
