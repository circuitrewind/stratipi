
local fs	= require("fs")
local print	= require("print")
local run	= require("run")
local str	= require("str")
local zfs	= require("zfs")

local project = {}




--------------------------------------------------------------------------------
-- ONE PROJECT NAME PER LINE IN <proj>/depends
--------------------------------------------------------------------------------
local function read_depends(dir)
	local deps = {}

	for line in fs.each_line(dir .. "/depends") do
		line = str.strip_comment(line)

		if line ~= "" then
			deps[#deps + 1] = line
		end
	end

	return deps
end




--------------------------------------------------------------------------------
-- RESOLVE THE FULL DEP TREE FOR target (POST-ORDER DFS WITH DEDUP: A
-- PROJECT ALWAYS FOLLOWS ITS DEPS); ERRORS ON CYCLES AND MISSING DIRS
--------------------------------------------------------------------------------
function project.resolve(target, script_dir)
	local visiting, done, order = {}, {}, {}

	local function go(name)
		if done[name] then
			return
		end

		if visiting[name] then
			error("dependency cycle at project: " .. name, 0)
		end

		local dir = script_dir .. "/" .. name
		if not fs.is_dir(dir) then
			error("dependency not found: " .. name, 0)
		end

		visiting[name] = true
		for _, dep in ipairs(read_depends(dir)) do
			go(dep)
		end

		visiting[name] = nil
		done[name] = true
		order[#order + 1] = name
	end

	go(target)

	return order
end




--------------------------------------------------------------------------------
-- EFFECTIVE VALUE: CONFIG FILE WINS, THEN ENV, THEN nil
--------------------------------------------------------------------------------
local function get(build, key)
	local val = build.config[key]
	if val ~= nil and val ~= "" then
		return val
	end

	val = os.getenv(key)
	if val ~= nil and val ~= "" then
		return val
	end

	return nil
end




--------------------------------------------------------------------------------
-- HOST ARCH FOR "inherit": uname -m, MAPPED (FreeBSD CALLS aarch64 "arm64")
--------------------------------------------------------------------------------
local UNAME_ARCH = { arm64 = "aarch64" }
local function host_arch()
	local out, code = run.capture("uname", { "-m" })
	if code ~= 0 then
		error("uname -m failed, cannot resolve inherit ARCH", 0)
	end
	local m = out:gsub("%s", "")
	return UNAME_ARCH[m] or m
end




--------------------------------------------------------------------------------
-- MERGE config FILES ACROSS THE DEP CHAIN (LATER PROJECTS OVERRIDE
-- EARLIER), ENSURE THE TARGET DECLARES PARTITION, THEN FILL IN
-- DEFAULTS. ORDER MATTERS: THE TARGET CHECK RUNS BEFORE DEFAULTS.
-- ARCH: CLI WINS, THEN CONFIG/ENV, THEN "inherit" (THE HOST ARCH).
--------------------------------------------------------------------------------
function project.config(build)
	build.config = {}

	for _, proj in ipairs(build.deps) do
		for line in fs.each_line(build.script_dir .. "/" .. proj .. "/config") do
			local key, val = line:match("^([%w_]+)%s*=%s*(.*)$")
			if key then
				build.config[key] = val
			end
		end
	end

	if not get(build, "PARTITION") then
		error(string.format("%s does not declare PARTITION (directly or via dependencies)"
			.. " - it is a base dependency, not a build target.", build.target), 0)
	end

	local arch = build.arch_opt
	if arch == nil or arch == "" then
		arch = get(build, "ARCH") or "inherit"
	end
	if arch == "inherit" then
		arch = host_arch()
	end

	build.version_major	= get(build, "VERSION_MAJOR") or "15"
	build.version_minor	= get(build, "VERSION_MINOR") or "2"
	build.image_size	= get(build, "IMAGE_SIZE") or "7G"
	build.arch			= arch
	build.partition		= get(build, "PARTITION")
	build.efi_size		= get(build, "EFI_SIZE") or "100M"
	build.gpart_align	= get(build, "GPART_ALIGN") or "1M"
	build.efi_files		= get(build, "EFI_FILES") or ""
	build.abi			= "FreeBSD:" .. build.version_major .. ":" .. build.arch
	build.osversion		= build.version_major .. "0" .. build.version_minor .. "000"
	build.label			= build.target:upper()
	build.release_dir	= build.script_dir .. "/release"
	build.image			= build.release_dir .. "/" .. build.target .. ".img"
	build.log_file		= build.release_dir .. "/" .. build.target .. ".log"
end




--------------------------------------------------------------------------------
-- VALIDATE THE USER-FACING VALUES BEFORE PRIVILEGED WORK USES THEM
--------------------------------------------------------------------------------
function project.validate(build)
	if not build.image_size:match("^%d+[KMGTPbkmgtp]?[iI]?[bB]?$") then
		error("invalid IMAGE_SIZE: '" .. build.image_size
			.. "' (a number with an optional K/M/G/T/P suffix)", 0)
	end

	if not zfs.valid_compress(build.compress) then
		error("invalid compressor: '" .. build.compress
			.. "' (on, off, lzjb, lz4, zle, gzip-1..9, zstd-1..19,"
			.. " or zstd-fast[-1..19])", 0)
	end

	if build.efi_files ~= "" and not fs.is_dir(build.efi_files) then
		error("EFI_FILES is not a directory: " .. build.efi_files, 0)
	end
end




--------------------------------------------------------------------------------
-- TOKENS FROM EVERY DEP'S <kind> FILE (builddeps/pkglist): # COMMENTS
-- STRIPPED, WHITESPACE-SPLIT
--------------------------------------------------------------------------------
function project.tokens(build, kind)
	local args = {}
	for _, proj in ipairs(build.deps) do
		for line in fs.each_line(build.script_dir .. "/" .. proj .. "/" .. kind) do
			line = str.strip_comment(line)
			for token in line:gmatch("%S+") do
				args[#args + 1] = token
			end
		end
	end
	return args
end




--------------------------------------------------------------------------------
-- ITERATE DEPS IN TOPOLOGICAL ORDER, CALLING fn(build, proj, dir) PER DEP.
-- build.project/build.project_dir STAY SET DURING ITERATION: THE .lua HOOKS
-- READ THEM.
--------------------------------------------------------------------------------
function project.each(build, fn)
	for _, proj in ipairs(build.deps) do
		build.project		= proj
		build.project_dir	= build.script_dir .. "/" .. proj
		fn(build, proj, build.project_dir)
	end

	-- POST-ITERATION: NEVER LET CODE AFTER THE LOOP READ THE LAST DEP
	build.project		= nil
	build.project_dir	= nil
end




--------------------------------------------------------------------------------
-- PRINT THE RESOLVED CONFIGURATION SUMMARY
--------------------------------------------------------------------------------
function project.summary(build)
	print.header("Configuration")

	local function row(key, value)
		print.output(string.format("%-12s %s\n", key, value))
	end

	row("FreeBSD",		build.version_major .. "." .. build.version_minor .. " (" .. build.abi .. ")")
	row("OSVERSION",	build.osversion)
	row("ARCH",			build.arch)
	row("IMAGE_SIZE",	build.image_size)
	row("COMPRESS",		build.compress)
	row("PARTITION",	build.partition)
	row("GPART_ALIGN",	build.gpart_align)
end




--------------------------------------------------------------------------------
-- RETURN PROJECT OBJECT
--------------------------------------------------------------------------------
return project
