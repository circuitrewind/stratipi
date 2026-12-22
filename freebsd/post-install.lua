
--------------------------------------------------------------------------------
-- Mark the image for first boot
--------------------------------------------------------------------------------
local print	= require("print")
local run	= require("run")
local build	= ...

print.header("Installing /firstboot")
run.run("touch", { build.root .. "/firstboot" })




--------------------------------------------------------------------------------
-- Enable nuageinit
--------------------------------------------------------------------------------
print.header("Enabling nuageinit")
run.run("sysrc", { "-f", build.root .. "/etc/rc.conf", "nuageinit_enable=YES" })
