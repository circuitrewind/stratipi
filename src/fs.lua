-- fs.lua — filesystem checks, listings, file I/O, and basic commands


local lfs	= require("lfs")
local libgen	= require("posix.libgen")
local posix	= require("posix")
local print	= require("print")
local run	= require("run")

local unistd	= posix.unistd
local wait	= posix.sys.wait.wait

local fs	= {}




--------------------------------------------------------------------------------
-- TRUE IF path IS AN EXISTING FILE
--------------------------------------------------------------------------------
function fs.is_file(path)
	return lfs.attributes(path, "mode") == "file"
end




--------------------------------------------------------------------------------
-- TRUE IF path IS AN EXISTING DIRECTORY
--------------------------------------------------------------------------------
function fs.is_dir(path)
	return lfs.attributes(path, "mode") == "directory"
end




--------------------------------------------------------------------------------
-- LIST ENTRIES IN A DIRECTORY, SORTED, SKIPPING HIDDEN (GLOB * PARITY)
--------------------------------------------------------------------------------
function fs.list(path)
	local entries = {}

	for name in lfs.dir(path) do
		if name:sub(1, 1) ~= "." then
			entries[#entries + 1] = name
		end
	end

	table.sort(entries)
	return entries
end




--------------------------------------------------------------------------------
-- ITERATE TRIMMED, NON-EMPTY LINES OF A FILE; A MISSING FILE YIELDS
-- NOTHING. CALLERS APPLY THEIR OWN COMMENT/TOKEN RULES.
--------------------------------------------------------------------------------
function fs.each_line(path)
	local file = io.open(path, "r")

	if not file then
		return function() end
	end

	local iter = file:lines()

	return function()
		while true do
			local line = iter()
			if line == nil then
				file:close()
				return nil
			end

			line = line:gsub("^%s+", ""):gsub("%s+$", "")
			if line ~= "" then
				return line
			end
		end
	end
end




--------------------------------------------------------------------------------
-- WRITE text TO path (TRUNCATE); RAISES ON FAILURE
--------------------------------------------------------------------------------
function fs.write(path, text)
	local file = assert(io.open(path, "w"))
	file:write(text)
	file:close()
end




--------------------------------------------------------------------------------
-- CREATE A DIRECTORY (AND ANY MISSING PARENTS); lfs.mkdir, NO BINARY
--------------------------------------------------------------------------------
function fs.mkdir(path)
	path = path:gsub("/+$", "")

	if path == "" or fs.is_dir(path) then
		return
	end

	local parent = path:match("^(.*)/[^/]+$")
	if parent and parent ~= "" and not fs.is_dir(parent) then
		fs.mkdir(parent)
	end

	local ok, err = lfs.mkdir(path)
	if not ok then
		error("mkdir failed: " .. path .. ": " .. (err or "?"), 0)
	end
end




--------------------------------------------------------------------------------
-- COPY src TO dst; flags IS AN OPTIONAL cp FLAG STRING (DEFAULT "-v")
--------------------------------------------------------------------------------
function fs.copy(src, dst, flags)
	run.run("cp", { flags or "-v", src, dst })
end




--------------------------------------------------------------------------------
-- CREATE A SYMBOLIC LINK path POINTING AT target (ln -s); RAISES ON FAILURE
--------------------------------------------------------------------------------
function fs.symlink(target, path)
	run.run("ln", { "-s", target, path })
end




--------------------------------------------------------------------------------
-- REMOVE path (os.remove; deletes symlinks, not their targets); RAISES
-- ON FAILURE
--------------------------------------------------------------------------------
function fs.remove(path)
	local ok, err = os.remove(path)

	if not ok then
		error("remove failed: " .. path .. ": " .. (err or "?"), 0)
	end
end




--------------------------------------------------------------------------------
-- CREATE A TEMP DIR (mktemp -d -t template); RETURN ITS PATH, RAISE ON
-- FAILURE
--------------------------------------------------------------------------------
function fs.mktemp(template)
	local lines, code = run.capture_lines("mktemp", { "-d", "-t", template })

	if code ~= 0 then
		error("mktemp failed", 0)
	end

	return lines[1]
end




--------------------------------------------------------------------------------
-- CHOWN path TO owner:group, NO SYMLINK FOLLOW (-h); SHELL, NO lchown IN
-- posix
--------------------------------------------------------------------------------
function fs.chown(owner, group, path)
	run.shell("chown -h " .. owner .. ":" .. group .. " " .. run.quote(path))
end




--------------------------------------------------------------------------------
-- WRITE sha256sum-STYLE CHECKSUMS FOR A LIST OF FILES TO AN OUTPUT FILE.
--------------------------------------------------------------------------------
function fs.checksum(files, outfile)
	-- LIST PHASE: EVERY COMMAND LINE BEFORE ANY HASHING BEGINS
	for _, file in ipairs(files) do
		print.output("sha256sum " .. file .. "\n")
	end

	-- FORK PHASE: ONE CHILD PER FILE, RESULT BACK VIA ITS OWN PIPE
	local pids, reads, writes = {}, {}, {}

	for _, file in ipairs(files) do
		local read_fd, write_fd = unistd.pipe()
		local pid = unistd.fork()

		if pid == 0 then
			unistd.close(read_fd)
			unistd.dup2(write_fd, 1)
			unistd.close(write_fd)
			pcall(unistd.execp, "sha256sum", { file })
			unistd._exit(127)
		elseif pid > 0 then
			pids[#pids + 1] = pid
			reads[#reads + 1] = read_fd
			writes[#writes + 1] = write_fd
		else
			error("fork failed: sha256sum " .. file, 0)
		end
	end

	for _, write_fd in ipairs(writes) do
		unistd.close(write_fd)
	end

	-- COLLECT PHASE: LIST ORDER; THE CHILDREN RAN IN PARALLEL ANYWAY
	local lines = {}

	for i, file in ipairs(files) do
		local chunks = {}

		while true do
			local chunk = unistd.read(reads[i], 4096)
			if not chunk or chunk == "" then
				break
			end
			chunks[#chunks + 1] = chunk
		end

		unistd.close(reads[i])

		local _, how, exit_code = wait(pids[i])
		if how ~= "exited" or exit_code ~= 0 then
			error(string.format("sha256sum failed: %s (exit %s %s)",
				file, how or "?", exit_code or -1), 0)
		end

		local out = table.concat(chunks)
		local hash = out:match("^(%S+)")
		lines[#lines + 1] = hash .. "  " .. libgen.basename(file) .. "\n"
	end

	fs.write(outfile, table.concat(lines))
end




--------------------------------------------------------------------------------
-- RETURN FILESYSTEM (FS) MODULE
--------------------------------------------------------------------------------
return fs
