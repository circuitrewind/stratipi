-- zpool.lua — zpool command operations

local run	= require("run")

local zpool	= {}




--------------------------------------------------------------------------------
-- TRUE IF THE POOL NAME EXISTS
--------------------------------------------------------------------------------
function zpool.exists(pool)
	for _, line in ipairs(run.capture_lines("zpool",
			{ "list", "-H", "-o", "name" })) do
		if line == pool then
			return true
		end
	end
	return false
end




--------------------------------------------------------------------------------
-- CREATE THE POOL WITH THE PROJECT'S STANDARD PROPERTIES
-- SMALL o: ZPOOL PROPERTIES (PAY ATTENTION!)
-- BIG O: ZFS DATASET PROPERTIES
--------------------------------------------------------------------------------
function zpool.create(build)
	run.runx("zpool", { "create", "-f",
		"-o", "ashift=12",
		"-o", "autotrim=off",
		"-O", "atime=off",
		"-O", "recordsize=16M",
		"-O", "compression=" .. build.compress,
		"-O", "sync=disabled",
		"-O", "checksum=sha256",
		"-O", "mountpoint=none",
		"-t", build.pool,
		"-R", build.zroot .. "/" .. build.pool,
		build.target,
		build.vdev })
end




--------------------------------------------------------------------------------
-- SHOW THE POOL
--------------------------------------------------------------------------------
function zpool.list(pool)
	run.run("zpool", { "list", pool })
end




--------------------------------------------------------------------------------
-- SET THE BOOT ENVIRONMENT DATASET FOR THE POOL
--------------------------------------------------------------------------------
function zpool.set_bootfs(pool, dataset)
	run.runx("zpool", { "set", "bootfs=" .. pool .. "/" .. dataset, pool })
end




--------------------------------------------------------------------------------
-- EXPORT THE POOL (RAISES ON FAILURE)
--------------------------------------------------------------------------------
function zpool.export(pool)
	run.run("zpool", { "export", pool })
end




--------------------------------------------------------------------------------
-- SHOW POOL STATUS
--------------------------------------------------------------------------------
function zpool.status(pool)
	run.run("zpool", { "status", pool })
end




--------------------------------------------------------------------------------
-- SHOW POOL COMMAND HISTORY
--------------------------------------------------------------------------------
function zpool.history(pool)
	run.run("zpool", { "history", pool })
end




--------------------------------------------------------------------------------
-- RETURN ZPOOL MODULE
--------------------------------------------------------------------------------
return zpool
