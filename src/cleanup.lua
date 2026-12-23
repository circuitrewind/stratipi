
local print	= require("print")
local fs	= require("fs")
local run	= require("run")
local zpool	= require("zpool")

local cleanup = {}




--------------------------------------------------------------------------------
-- TRUE IF mnt IS IN THE CURRENT MOUNT TABLE
--------------------------------------------------------------------------------
local function is_mounted(mnt)
	for _, line in ipairs(run.capture_lines("mount", {})) do
		if line:match("%s+%S+%s+(%S+)") == mnt then
			return true
		end
	end

	return false
end




--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function safe_umount(mnt)
	if not is_mounted(mnt) then
		return
	end

	print.header("Unmounting: " .. mnt)

	local ok = pcall(run.run, "umount", { mnt })
	if not ok then
		io.stderr:write("ERROR: failed to unmount " .. mnt .. "\n")
		io.stderr:flush()
	end
end





--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function safe_export(pool)
	if not zpool.exists(pool) then
		return
	end
	print.header("Exporting zpool: " .. pool)
	local ok = pcall(zpool.export, pool)
	if not ok then
		io.stderr:write("ERROR: failed to export zpool " .. pool .. "\n")
		io.stderr:flush()
		pcall(zpool.status, pool)
	end
end




--------------------------------------------------------------------------------
-- REMOVE THE mktemp ROOT AFTER TEARDOWN; NEVER WHILE ANY MOUNT REMAINS
-- UNDER IT (A LIVE MOUNT MUST NEVER BE DELETED)
--------------------------------------------------------------------------------
local function safe_rm_root(root)
	if not fs.is_dir(root) then
		return
	end

	for _, line in ipairs(run.capture_lines("mount", {})) do
		local mnt = line:match("%s+%S+%s+(%S+)")
		if mnt and (mnt == root or mnt:sub(1, #root + 1) == root .. "/") then
			io.stderr:write("ERROR: live mount under " .. root
				.. " - leaving the directory in place\n")
			io.stderr:flush()
			return
		end
	end

	print.header("Removing: " .. root)

	local ok = pcall(run.shell, "rm -rf " .. run.quote(root))
	if not ok then
		io.stderr:write("ERROR: failed to remove " .. root .. "\n")
		io.stderr:flush()
	end
end




--------------------------------------------------------------------------------
-- TEARDOWN: NEVER RAISES (RUNS ON EVERY FAILURE PATH). RUNTIME build FIELDS
-- STAY nil UNTIL THE BUILD CREATES THEM.
--------------------------------------------------------------------------------
function cleanup.cleanup(build)
	print.header("Running cleanup job ...")

	if build.root then
		pcall(safe_umount, build.root .. "/boot/efi")
	end

	if build.pool then
		pcall(safe_export, build.pool)
	end

	if build.device then
		pcall(run.run, "mdconfig", { "-d", "-u", build.device })
	end

	if build.root then
		pcall(safe_rm_root, build.root)
	end
end




--------------------------------------------------------------------------------
-- DISCOVER ZPOOLS NAMED <target>.<random> LEFT IMPORTED BY A DEAD BUILD
--------------------------------------------------------------------------------
local function discover_pools(target)
	local found, prefix = {}, target .. "."

	for _, line in ipairs(run.capture_lines("zpool",
			{ "list", "-H", "-o", "name" })) do

		if line:sub(1, #prefix) == prefix then
			found[#found + 1] = line
		end
	end

	return found
end




--------------------------------------------------------------------------------
-- DISCOVER md UNITS STILL BACKED BY THIS TARGET'S .img
--------------------------------------------------------------------------------
local function discover_md(release_dir, target)
	local found	= {}
	local img	= release_dir .. "/" .. target .. ".img"

	if not fs.is_file(img) then
		return found
	end

	for _, line in ipairs(run.capture_lines("mdconfig", { "-l", "-f", img })) do
		line = line:gsub("^%s+", ""):gsub("%s+$", "")
		if line ~= "" then
			found[#found + 1] = line
		end
	end

	return found
end




--------------------------------------------------------------------------------
-- DISCOVER LIVE MOUNTS UNDER THE BUILD'S mktemp ROOT
--------------------------------------------------------------------------------
local function discover_mounts(target)
	local found, needle = {}, "/" .. target .. "."
	for _, line in ipairs(run.capture_lines("mount", {})) do
		local mnt = line:match("%s+%S+%s+(%S+)")
		if mnt and mnt:find(needle, 1, true) then
			found[#found + 1] = mnt
		end
	end
	return found
end




--------------------------------------------------------------------------------
-- TRUE IF STDIN IS A TERMINAL (A y/n PROMPT CAN BE ANSWERED)
--------------------------------------------------------------------------------
local function is_tty()
	local _, code = run.capture("/bin/test", { "-t", "0" })
	return code == 0
end




--------------------------------------------------------------------------------
-- RECOVER: DISCOVER + CONFIRM + REMOVE LEFTOVER HOST STATE (clean PATH)
--------------------------------------------------------------------------------
function cleanup.recover(build)
	local pools = discover_pools(build.target)
	local units = discover_md(build.release_dir, build.target)
	local mounts = discover_mounts(build.target)

	if #pools == 0 and #units == 0 and #mounts == 0 then
		print.text("No leftover build state found.")
		return
	end

	----------------------------------------------------------------------------
	print.header("Leftover build state")
	for _, pool in ipairs(pools) do
		print.text("  zpool: " .. pool)
	end
	for _, unit in ipairs(units) do
		print.text("  md:    " .. unit)
	end
	for _, mnt in ipairs(mounts) do
		print.text("  mount: " .. mnt)
	end

	if not is_tty() then
		print.text("Not a terminal: leaving leftover state in place.")
		return
	end

	----------------------------------------------------------------------------
	io.write("Recover this leftover state? [y/N] ")
	io.flush()
	local answer = io.read()
	if not (answer and answer:match("^%s*[yY]")) then
		print.text("Leaving leftover state in place.")
		return
	end

	for _, mnt in ipairs(mounts) do
		pcall(safe_umount, mnt)
	end
	for _, pool in ipairs(pools) do
		pcall(safe_export, pool)
	end
	for _, unit in ipairs(units) do
		pcall(run.run, "mdconfig", { "-d", "-u", unit })
	end
end




--------------------------------------------------------------------------------
-- IMAGE ARTIFACTS THIS BUILD OWNS
--------------------------------------------------------------------------------
local function artifacts(build)
	return { build.image, build.image .. ".zst",
		build.release_dir .. "/" .. build.target .. ".zfs",
		build.release_dir .. "/" .. build.target .. ".zfs.zst",
		build.release_dir .. "/" .. build.target .. ".checksum" }
end




--------------------------------------------------------------------------------
-- REMOVE THE IMAGE ARTIFACTS (SILENT; THE CALLER PRINTS ITS OWN HEADER)
--------------------------------------------------------------------------------
function cleanup.remove_artifacts(build)
	for _, artifact in ipairs(artifacts(build)) do
		if fs.is_file(artifact) then
			fs.remove(artifact)
		end
	end
end




--------------------------------------------------------------------------------
-- CLEAN: RECOVER LEFTOVER STATE, REMOVE ARTIFACTS, MANIFEST AND LOG
--------------------------------------------------------------------------------
function cleanup.clean(build)
	cleanup.recover(build)
	cleanup.remove_artifacts(build)

	local manifest = build.release_dir .. "/" .. build.target .. ".manifest"
	if fs.is_file(manifest) then
		fs.remove(manifest)
	end

	-- KEEP THE LOG THIS SESSION IS WRITING UNDER -l
	if os.getenv("log") == nil and fs.is_file(build.log_file) then
		fs.remove(build.log_file)
	end
end




--------------------------------------------------------------------------------
-- RETURN CLEANUP MODULE
--------------------------------------------------------------------------------
return cleanup
