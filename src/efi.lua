-- efi.lua — FAT32 boot partition setup and bootloader installation

local print = require("print")
local fs = require("fs")
local run = require("run")

local efi = {}

-- BOOT LOADER FILENAME PER ARCH
local LOADER = { aarch64 = "bootaa64.efi", amd64 = "BOOTX64.EFI" }

-- CREATE FAT32 ON THE EFI PARTITION, MOUNT IT, COPY THE PROJECT EFI FILES
function efi.part(build)
	local part = build.device .. build.slice .. "1"
	print.header("Creating FAT32 file system on " .. part)
	-- LABEL 'cidata': nuageinit(7) scans for it to find local cloud-init data
	run.run("newfs_msdos", { "-F", "32", "-S", "512", "-c", "1",
		"-L", "cidata", part })

	local efi_dir = build.root .. "/boot/efi"
	fs.mkdir(efi_dir)
	run.run("mount", { "-t", "msdosfs", part, efi_dir })

	if build.efi_files ~= "" then
		print.header("Copying EFI files to boot partition")
		for _, name in ipairs(fs.list(build.efi_files)) do
			fs.copy(build.efi_files .. "/" .. name, efi_dir .. "/", "-vR")
		end
	end
end

-- INSTALL THE ARCH-SPECIFIC LOADER (MUST RUN AFTER THE PKGBASE INSTALL)
function efi.loader(build)
	print.header("Installing the FreeBSD boot loader")
	local name = LOADER[build.arch]
	if not name then
		error("no bootloader mapping for arch: " .. build.arch, 0)
	end
	local boot_dir = build.root .. "/boot/efi/EFI/BOOT/"
	fs.mkdir(boot_dir)
	fs.copy(build.root .. "/boot/loader.efi", boot_dir .. name)
end

return efi
