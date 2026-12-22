
--------------------------------------------------------------------------------
-- Mark the image for first boot
--------------------------------------------------------------------------------
local print	= require("print")
local run	= require("run")
local build	= ...

print.header("Installing /firstboot")
run.run("touch", { build.root .. "/firstboot" })
