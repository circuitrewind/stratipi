-- finalize.lua — freebsd project
local print		= require("print")
local fs		= require("fs")
local run		= require("run")
local zfs		= require("zfs")
local zpool		= require("zpool")
local cleanup	= require("cleanup")
local build		= ...




--------------------------------------------------------------------------------
-- VALIDATE ROOT/default, RENAME IT TO ROOT/<yyyy-mm-dd>
--------------------------------------------------------------------------------
local dataset	= build.pool .. "/ROOT/default"
local dated	= build.pool .. "/ROOT/" .. build.version

if not zfs.exists(dataset) then
	error("dataset not found: " .. dataset, 0)
end

print.header("Renaming " .. dataset .. " to " .. dated)
zfs.rename(dataset, dated, true)




--------------------------------------------------------------------------------
-- SET SANE POOL PROPS, SNAPSHOT -r @factory, SEND IT, SHOW HISTORY
--------------------------------------------------------------------------------
print.header("Setting 'sane' zpool options for daily usage")
zfs.set(build.pool, { "compression=on", "recordsize=128k", "sync=standard" })

print.header("Taking 'factory reset' ZFS snapshot")
zfs.snapshot(build.pool, "factory", true)

local out = build.release_dir .. "/" .. build.target .. ".zfs.zst"
build.zfs_file = out

print.header("Exporting ZFS snapshot to " .. build.target .. ".zfs.zst")
zfs.send_compressed(dated .. "@factory", out)

print.header("zpool history")
zpool.history(build.pool)




--------------------------------------------------------------------------------
-- CLEANUP TEMPORARY STATE, COMPRESS THE IMAGE, WRITE CHECKSUMS
--------------------------------------------------------------------------------
-- CLEANUP MUST PRECEDE COMPRESSION: EXPORT FLUSHES THE IMAGE AND DETACHES md
cleanup.cleanup(build)

print.header("Compressing final binary disk image")
run.runx("zstd", { "--fast=1", "-T0", build.image, "-o", build.image .. ".zst" })

-- CHECKSUMS ONLY WITH -l: TEST BUILDS SKIP TO SAVE HASHING TIME
if print.logging() then
	print.header("Writing artifact checksums")
	fs.checksum(
		{
			build.image,
			build.image .. ".zst",
			build.zfs_file,
			build.release_dir .. "/" .. build.target .. ".manifest",
			build.log_file
		},
		build.release_dir .. "/" .. build.target .. ".checksum"
	)
end
