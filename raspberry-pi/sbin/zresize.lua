#!/usr/libexec/flua
-- zresize.lua — flua port of zresize.sh (expand ZFS pool to fill the SD card)

local ucl = require("ucl")

-- CAPTURE STDOUT OF prog; RETURN lines, ok
local function capture(prog, args)
	local f = assert(io.popen(prog .. " " .. table.concat(args, " ")))
	local out = f:read("a") or ""
	local _, how, code = f:close()
	local lines = {}
	for line in out:gmatch("[^\n]+") do
		lines[#lines + 1] = line
	end
	return lines, how == "exit" and code == 0
end

-- RUN prog; ERROR OUT ON NONZERO EXIT
local function run(prog, args)
	local _, how, code = os.execute(prog .. " " .. table.concat(args or {}, " "))
	if not (how == "exit" and code == 0) then
		error(string.format("command failed: %s %s (%s %s)",
			prog, table.concat(args, " "), how or "?", code or -1), 0)
	end
end

-- RUN prog WITH --libxo:J; RETURN PARSED OBJECT
local function json(prog, args)
	local lines, ok = capture(prog, args)
	if not ok then
		error(prog .. " failed: " .. table.concat(args, " "), 0)
	end
	local parser = ucl.parser()
	local parsed, err = parser:parse_string(table.concat(lines, "\n"))
	if not parsed then
		error("JSON parse failed: " .. tostring(err), 0)
	end
	return parser:get_object()
end

-- PRINT A FORMATTED LINE
local function printf(fmt, ...)
	print(string.format(fmt, ...))
end

-- EXIT WITH A FORMATTED MESSAGE UNLESS ok
local function check(ok, fmt, ...)
	if not ok then
		printf(fmt, ...)
		os.exit(1)
	end
end

-- GET THE POOL NAME OF THE ZFS FILESYSTEM MOUNTED AT /
local function root_pool()
	local mounts = json("mount", { "--libxo:J" }).mount
	for _, m in ipairs(mounts and mounts.mounted or {}) do
		if m.node == "/" and m.fstype == "zfs" then
			return m.special:match("^([^/]+)")
		end
	end
end

-- GET THE BOOT POOL AND ITS DISK VDEV PATH; NIL UNLESS THE POOL IS A
-- SINGLE ROOT VDEV WHOSE ONLY CHILD IS A DISK (MIRROR/RAIDZ/STRIPE OR A
-- MISSING POOL ALL FAIL THIS)
local function boot_pool()
	local name = root_pool()
	local status = json("zpool", { "status", "-j" })
	local pool = name and status.pools and status.pools[name]
	if not pool then
		return nil
	end

	local roots, root = 0
	for _, v in pairs(pool.vdevs or {}) do
		roots, root = roots + 1, v
	end
	if roots ~= 1 then
		return nil
	end

	local disks, disk = 0
	for _, v in pairs(root.vdevs or {}) do
		disks, disk = disks + 1, v
	end
	if disks ~= 1 or not disk.path then
		return nil
	end

	return name, disk.path
end

-- DYNAMICALLY GET ZPOOL NAME AND DISK VDEV
local zpool, vdev = boot_pool()
check(zpool, "Unable to determine a single-disk boot pool")

-- DERIVE THE DISK AND SLICE INDEX FROM THE VDEV PATH (e.g. /dev/mmcsd0s2)
local disk	= vdev:match("^(.+)[sp]%d+$")
local slice	= tonumber(vdev:match("[sp](%d+)$"))
check(disk and slice, "Boot pool vdev is not a disk slice: %s", vdev)

-- GET THE PARTITION GEOMETRY AS JSON; ENSURE SLICE IS THE LAST PARTITION
local geom = json("gpart", { "--libxo:J", "show", disk })
local layout = geom.PART and geom.PART[1]
check(layout, "No partition geometry found for %s", disk)

local last
for _, p in ipairs(layout.partitions or {}) do
	if not p.free and (not last or p.start + p.sectors > last.start + last.sectors) then
		last = p
	end
end
check(last and last.index == slice,
	"Slice %d is not the final partition; refusing resize", slice)

-- DYNAMICALLY PULL IN THE SECTOR SIZE
local sector_size = tonumber(capture("diskinfo", { "-v", disk })[2]:match("^%s*(%d+)"))
check(sector_size, "Failed to get sector size for %s", disk)

-- GEOMETRY IN SECTORS AND MB
local disk_last	= layout.start + layout.sectors - 1
local disk_mb	= layout.sectors * sector_size // 1024 // 1024
local slice_end	= last.start + last.sectors
local slice_mb	= last.sectors * sector_size // 1024 // 1024

printf("Disk: %s", disk)
printf("Sector Size: %d bytes", sector_size)
printf("Disk Sector Count: %d (%dMB)", disk_last, disk_mb)
printf("Slice Sector Start: %d", last.start)
printf("Slice Sector Count: %d (%dMB)", last.sectors, slice_mb)

-- NOW LETS DO MATH BECAUSE ITS HARD, OKAY !?
local buffer_sectors	= 2 * 1024 * 1024 // sector_size

local clear_mb		= 12
local clear_sectors	= clear_mb * 1024 * 1024 // sector_size
local clear_seek	= disk_last - clear_sectors

local new_size		= (disk_last - buffer_sectors) - last.start
local new_mb		= new_size * sector_size // 1024 // 1024

local free		= disk_last - (last.start + last.sectors)
local free_mb		= free * sector_size // 1024 // 1024

printf("Free Sectors: %d (%dMB)", free, free_mb)
printf("New Partition Size: %d (%dMB)", new_size, new_mb)

-- VALIDATE WE HAVE ENOUGH FREE SPACE REMAINING TO DO CHANGES
check(free_mb >= clear_mb, "Partition already maximum size")

-- SOME BAD MATH HAPPENED, LET'S BAIL!
check(clear_seek > slice_end, "Refusing to zero inside partition")

-- CAPTURE THE CURRENT GEOM DEBUG FLAGS, SET THEM, AND REVERT ON THE WAY OUT
-- (SHELL VERSION USES trap ON EXIT/INT/TERM)
local oid	= "kern.geom.debugflags"
local flags	= capture("sysctl", { "-n", oid })

local ok, err = pcall(function()
	run("sysctl", { oid .. "=0x10" })

	print("zpool list - pre-expand")
	run("zpool", { "list", zpool })

	printf("Zeroing last %dMB on %s", clear_mb, disk)
	-- TWO-STAGE ZERO: 256KB CHUNKS FROM THE FIRST BOUNDARY AT/AFTER clear_seek, THEN THE UNEVEN REMAINDER
	local chunk		= 256 * 1024
	local zero_start	= (clear_seek * sector_size + chunk - 1) // chunk * chunk
	local zero_span		= (clear_seek + clear_sectors) * sector_size - zero_start
	local zero_full		= zero_span // chunk
	run("dd", { "if=/dev/zero", "of=" .. disk, "bs=" .. chunk,
		"seek=" .. zero_start // chunk, "count=" .. zero_full })
	local zero_tail		= zero_span - zero_full * chunk
	if zero_tail > 0 then
		run("dd", { "if=/dev/zero", "of=" .. disk, "bs=" .. sector_size,
			"seek=" .. (zero_start + zero_full * chunk) // sector_size,
			"count=" .. zero_tail // sector_size })
	end
	run("sync")

	printf("Resizing partition %s", vdev)
	run("gpart", { "resize", "-a", "4M", "-s", new_size, "-i", slice, disk })

	print("Expanding zpool size")
	run("zpool", { "online", "-e", zpool, vdev })

	print("zpool list - post-expand")
	run("zpool", { "list", zpool })
end)

run("sysctl", { oid .. "=" .. flags[1] })

check(ok, "%s", err)
