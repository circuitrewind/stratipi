-- disk.lua — memory-disk device creation and partitioning (mbr/gpt)

local print = require("print")
local run = require("run")

local disk = {}

-- PARTITION LAYOUTS: SLICE SUFFIX + gpart add ARGVS PER SCHEME
local LAYOUTS = {
	mbr = { slice = "s", parts = function(build) return {
		{ "add", "-a", build.gpart_align, "-t", "fat32", "-s", build.efi_size,
			build.device },
		{ "add", "-a", build.gpart_align, "-t", "freebsd", build.device } } end },
	gpt = { slice = "p", parts = function(build) return {
		{ "add", "-a", build.gpart_align, "-t", "ms-basic-data", "-s",
			build.efi_size, "-l", "EFIBOOT", build.device },
		{ "add", "-a", build.gpart_align, "-t", "freebsd-zfs", "-l", build.label,
			build.device } } end },
}

-- CREATE THE md DEVICE AND PARTITION TABLE; SETS device/slice/vdev ON build
function disk.disk(build)
	local lines, code = run.capture_lines("mdconfig",
		{ "-a", "-t", "vnode", "-o", "async", "-f", build.image })
	local dev = lines[1]
	if code ~= 0 or not dev then
		error("mdconfig failed for image: " .. build.image, 0)
	end
	build.device = "/dev/" .. dev

	print.header("Creating " .. build.partition .. " partition table on disk image: " .. build.device)
	run.run("gpart", { "create", "-s", build.partition, build.device })
	local layout = LAYOUTS[build.partition]
	if not layout then
		error("unknown partition table type: " .. build.partition, 0)
	end
	build.slice = layout.slice
	for _, args in ipairs(layout.parts(build)) do
		run.run("gpart", args)
	end

	print.text("")
	run.run("gpart", { "show", build.device })

	build.vdev = build.device .. layout.slice .. "2"
end

return disk
