-- zfs.lua — create ZFS datasets from an ini file; dataset/snapshot helpers

local fs	= require("fs")
local print	= require("print")
local run	= require("run")
local str	= require("str")
local zpool	= require("zpool")

local zfs	= {}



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
			line = str.strip_comment(line)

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
--CREATE A DATASET OR ZVOL
--------------------------------------------------------------------------------
function zfs.create(pool, dataset, properties)
	local name = (dataset == nil or dataset == "") and pool
		or (pool .. "/" .. dataset)
	local args = { "create" }

	for _, prop in ipairs(properties or {}) do
		local key, val = str.split(prop, "=")

		key = str.trim(key)
		val = val and str.trim(val)

		if key == "size" then
			if not val then
				error("size requires a value (size=<size>)", 0)
			end
			args[#args + 1] = "-V"
			args[#args + 1] = val

		elseif key == "sparse" then
			if val == nil or val == "on" then
				args[#args + 1] = "-s"
			elseif val ~= "off" then
				error("invalid sparse value: '" .. val
					.. "' (on or off)", 0)
			end

		elseif val == nil then
			error("invalid dataset property: '" .. prop .. "'", 0)

		else
			args[#args + 1] = "-o"
			args[#args + 1] = key .. "=" .. val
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
-- SET PROPERTIES ON pool; properties IS AN ARRAY OF "key=value" STRINGS
--------------------------------------------------------------------------------
function zfs.set(pool, properties)
	local args = { "set" }

	for _, prop in ipairs(properties) do
		args[#args + 1] = prop
	end

	args[#args + 1] = pool
	run.runx("zfs", args)
end




--------------------------------------------------------------------------------
-- TRUE IF dataset EXISTS
--------------------------------------------------------------------------------
function zfs.exists(dataset)
	local _, code = run.capture("zfs", { "list", "-H", "-o", "name", dataset })
	return code == 0
end




--------------------------------------------------------------------------------
-- RENAME dataset from TO to
--------------------------------------------------------------------------------
function zfs.rename(from, to, no_remount)
	local args = { "rename" }

	if no_remount then
		args[#args + 1] = "-u"
	end

	args[#args + 1] = from
	args[#args + 1] = to

	run.runx("zfs", args)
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
-- SEND snapshot (COMPRESSED VIA zstd) TO outfile
--------------------------------------------------------------------------------
function zfs.send_compressed(snapshot, outfile)
	run.pipeline({
		{ "zfs", { "send", "-cep", snapshot } },
		{ "zstd", { "--fast=1", "-T0" } } }, outfile)
end




--------------------------------------------------------------------------------
-- RETURN ZFS MODULE
--------------------------------------------------------------------------------
return zfs
