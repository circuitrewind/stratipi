-- pre-install.lua — raspberry-pi project
-- Builds u-boot.env from uboot.txt before the overlay is copied into the image.
local run = require("run")
local build = ...

run.runx("mkenvimage", { "-s", "16384",
	"-o", build.project_dir .. "/boot/efi/uboot.env",
	build.project_dir .. "/boot/efi/uboot.txt" })
