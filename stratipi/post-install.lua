-- post-install.lua — stratipi project
-- Seeds cron entries and the clock seed file after the overlay is installed.
local build = ...
local fs = require("fs")
local run = require("run")

run.run("mkdir", { "-p", build.root .. "/etc/cron.d" })

local cron = build.root .. "/etc/cron.d/" .. build.project
fs.write(cron, string.format(
	"@daily\troot\t/sbin/zpool scrub %s\n@weekly\troot\t/sbin/zpool trim %s\n",
	build.project, build.project))

-- SEED CLOCK ON RASPBERRY PI (NO RTC)
run.run("touch", { build.root .. "/var/db/last_time" })
