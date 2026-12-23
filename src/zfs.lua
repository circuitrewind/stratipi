-- zfs.lua — create ZFS datasets from an ini file; finalize the build pool

local fs	= require("fs")
local print	= require("print")
local run	= require("run")
local zpool	= require("zpool")

local zfs = {}




--------------------------------------------------------------------------------
-- VALID COMPRESSORS PER THE ZFS DOCS: on, off, lzjb, lz4, zle,
-- gzip[-1..9], zstd[-1..19], zstd-fast[-1..19]
--------------------------------------------------------------------------------
function zfs.valid_compress(c)
	if c == "on" or c == "off" or c == "lzjb" or c == "lz4" or c == "zle"
			or c == "gzip" or c == "zstd" or c == "zstd-fast" then
		return true
	end

	local algo, level = c:match("^([%a-]+)%-(%d+)$")

	if not algo then
		return false
	end

	if algo == "gzip" then
		return tonumber(level) >= 1 and tonumber(level) <= 9
	end

	if algo == "zstd" or algo == "zstd-fast" then
		return tonumber(level) >= 1 and tonumber(level) <= 19
	end

	return false
end




--------------------------------------------------------------------------------
-- PARSE THE INI FILE INTO {dataset, props} ENTRIES IN FILE ORDER; dataset
-- IS THE RELATIVE SECTION NAME ("" = THE POOL ROOT), props IS AN ARRAY OF
-- "key=value" STRINGS (size= INCLUDED; zfs.create TURNS IT INTO -V)
--------------------------------------------------------------------------------
function zfs.parse(ini_path)
	local entries = {}
	local dataset, props

	local function emit()
		if dataset then
			entries[#entries + 1] = { dataset = dataset, props = props }
		end
	end

	for line in fs.each_line(ini_path) do
		if not line:match("^[#;]") then

			-- STRIP INLINE COMMENTS
			line = line:gsub("%s*#.*$", "")

			local section = line:match("^%[(.*)%]$")

			if section then
				emit()
				dataset = section:gsub("^/+", ""):gsub("/+$", "")
				props = nil
			elseif line:find("=", 1, true) then
				props = props or {}
				props[#props + 1] = line
			end
		end
	end
	emit()
	return entries
end




--------------------------------------------------------------------------------
--CREATE ONE DATASET; dataset IS RELATIVE TO pool ("" = THE POOL
-- ITSELF); properties IS AN ARRAY OF "key=value" STRINGS — size= BECOMES
-- -V (ZVOL), EVERYTHING ELSE -o
--------------------------------------------------------------------------------
function zfs.create(pool, dataset, properties)
	local name = (dataset == nil or dataset == "") and pool
		or (pool .. "/" .. dataset)
	local args = { "create" }
	for _, prop in ipairs(properties or {}) do
		local size = prop:match("^size=(.+)$")
		if size then
			args[#args + 1] = "-V"
			args[#args + 1] = size
		else
			args[#args + 1] = "-o"
			args[#args + 1] = prop
		end
	end
	args[#args + 1] = name
	print.output("zfs create " .. table.concat(args, " ", 2) .. "\n")
	run.run("zfs", args)
end




--------------------------------------------------------------------------------
-- CREATE EVERY DATASET IN THE FILE, THEN MOUNT THE POOL ROOT
--------------------------------------------------------------------------------
function zfs.load(ini_path, pool)
	for _, entry in ipairs(zfs.parse(ini_path)) do
		zfs.create(pool, entry.dataset, entry.props)
	end
	run.run("zfs", { "mount", "-R", pool })
end




--------------------------------------------------------------------------------
-- MOUNT dataset WITH altroot
--------------------------------------------------------------------------------
function zfs.mount(dataset, altroot)
	run.runx("zfs", { "mount", "-o", "altroot=" .. altroot, dataset })
end




--------------------------------------------------------------------------------
-- SNAPSHOT THE DATASET; recursive (FALSE BY DEFAULT) ADDS -r
--------------------------------------------------------------------------------
function zfs.snapshot(dataset, snapshot, recursive)
	local args = { "snapshot" }
	if recursive then
		args[#args + 1] = "-r"
	end
	args[#args + 1] = dataset .. "@" .. snapshot
	run.runx("zfs", args)
end




--------------------------------------------------------------------------------
-- SET SANE POOL PROPS, SNAPSHOT -r @factory, SEND IT TO .zfs, SHOW HISTORY
--------------------------------------------------------------------------------
function zfs.finalize(build)
	local out = build.release_dir .. "/" .. build.target .. ".zfs.zst"
	build.zfs_file = out

	print.header("Setting 'sane' zpool options for daily usage")
	run.runx("zfs", { "set", "compression=on", "recordsize=128k",
		"sync=standard", build.pool })

	print.header("Taking 'factory reset' ZFS snapshot")
	zfs.snapshot(build.pool, "factory", true)

	print.header("Exporting ZFS snapshot to " .. build.target .. ".zfs.zst")
	run.pipeline({
		{ "zfs", { "send", "-cep", build.pool .. "/ROOT/default@factory" } },
		{ "zstd", { "--fast=1", "-T0" } } }, out)

	print.header("zpool history")
	zpool.history(build.pool)
end




--------------------------------------------------------------------------------
-- RETURN ZFS MODULE
--------------------------------------------------------------------------------
return zfs
