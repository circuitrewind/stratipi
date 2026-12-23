
local print	= require("print")
local fs	= require("fs")
local run	= require("run")

local pkg	= {}




--------------------------------------------------------------------------------
-- SET UP THE HOST-SIDE PACKAGE CACHE AND SYMLINK IT INTO THE IMAGE
--------------------------------------------------------------------------------
function pkg.cache(build)
	print.header("Setting up local package cache on host machine")

	local host_cache = "/var/cache/" .. build.target .. "/" .. build.arch

	fs.mkdir(host_cache .. "/repos/")
	fs.mkdir(build.root .. "/var/cache/")

	fs.symlink(host_cache .. "/", build.root .. "/var/cache/pkg")
end




--------------------------------------------------------------------------------
-- PRE-COPY THE PKG/PKGBASE SIGNING KEYS AND REPO CONFIG INTO THE IMAGE
--------------------------------------------------------------------------------
function pkg.repos(build)
	print.header("Setting up package repositories")

	local key_src = build.script_dir .. "/freebsd/usr/share/keys"
	local key_dst = build.root .. "/usr/share/keys"

	for _, keydir in ipairs({ "pkg", "pkgbase-" .. build.version_major }) do
		fs.mkdir(key_dst .. "/" .. keydir .. "/")

		for _, name in ipairs(fs.list(key_src .. "/" .. keydir)) do
			fs.copy(key_src .. "/" .. keydir .. "/" .. name,
				key_dst .. "/" .. keydir .. "/", "-vR")
		end
	end

	fs.mkdir(build.root .. "/etc/pkg")

	fs.copy(build.script_dir .. "/freebsd/etc/pkg/FreeBSD.conf",
		build.root .. "/etc/pkg/")
end




--------------------------------------------------------------------------------
-- INSTALL BUILD DEPENDENCIES FROM THE COLLECTED TOKENS (NO-OP WHEN EMPTY)
--------------------------------------------------------------------------------
function pkg.builddeps(tokens)
	if #tokens == 0 then
		return
	end

	print.header("Installing build dependencies")

	local args = { "install", "-y" }

	for _, token in ipairs(tokens) do
		args[#args + 1] = token
	end

	run.runx("pkg", args)
end





--------------------------------------------------------------------------------
-- INSTALL PKGBASE AND USER PACKAGES FOR EVERY DEPENDENCY
--------------------------------------------------------------------------------
function pkg.install(build, pkglist)
	print.header("Installing FreeBSD pkgbase and user packages")

	if #pkglist == 0 then
		error("no packages to install", 0)
	end

	-- PKGBASE CONSUMES METALOG/ABI/OSVERSION/ROOT FROM THE ENVIRONMENT
	run.shell(string.format(
		"METALOG=%s ABI=%s OSVERSION=%s ROOT=%s pkg -r %s"
		.. " -o COMPRESSION_LEVEL=0 -o REPOS_DIR=%s/etc/pkg install -y %s",
		run.quote(build.metalog), run.quote(build.abi), run.quote(build.osversion),
		run.quote(build.root), run.quote(build.root), run.quote(build.root),
		table.concat(pkglist, " ")))
end




--------------------------------------------------------------------------------
-- STORE PACKAGES/VERSIONS USED FOR THE BUILD IN AN AUDIT LOG
--------------------------------------------------------------------------------
function pkg.manifest(build)
	local manifest = build.release_dir .. "/" .. build.target .. ".manifest"
	local qout, qcode = run.capture("pkg", { "-r", build.root, "query", "%n-%v" })

	if qcode ~= 0 then
		error("pkg query failed: " .. manifest, 0)
	end

	fs.write(manifest, qout)
end




--------------------------------------------------------------------------------
-- RETURN PKG MODULE
--------------------------------------------------------------------------------
return pkg
