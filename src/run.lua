-- run.lua — command execution

local posix		= require("posix")
local print		= require("print")

local unistd	= posix.unistd
local wait		= posix.sys.wait.wait

local run		= {}




--------------------------------------------------------------------------------
-- QUOTE A STRING FOR THE SHELL
--------------------------------------------------------------------------------
function run.quote(str)
	return "'" .. str:gsub("'", "'\\''") .. "'"
end




--------------------------------------------------------------------------------
-- RUN prog WITH ARGS (NO SHELL); ERROR OUT ON NONZERO EXIT. WITH THE
-- LOG OPEN, THE CHILD'S STDOUT+STDERR GO THROUGH A PIPE SO print.output
-- CAN DUAL-WRITE THEM (TERMINAL + LOG)
--------------------------------------------------------------------------------
function run.run(prog, args)
	args = args or {}

	local read_fd, write_fd
	if print.logging() then
		read_fd, write_fd = unistd.pipe()
	end

	local pid = unistd.fork()
	if pid == 0 then
		if write_fd then
			unistd.close(read_fd)
			unistd.dup2(write_fd, 1)
			unistd.dup2(write_fd, 2)
			unistd.close(write_fd)
		end
		-- pcall: a THROWN execp (bad args) must still exit 127, not die
		-- with flua's unpredictable uncaught-error status
		pcall(unistd.execp, prog, args)
		unistd._exit(127)
	elseif pid > 0 then
		if write_fd then
			unistd.close(write_fd)
		end
		while read_fd do
			local chunk = unistd.read(read_fd, 4096)
			if not chunk or chunk == "" then
				break
			end
			print.output(chunk)
		end
		if read_fd then
			unistd.close(read_fd)
		end
		local _, how, exit_code = wait(pid)
		if how ~= "exited" or exit_code ~= 0 then
			error(string.format("command failed: %s%s (exit %s %s)",
				prog, #args > 0 and (" " .. table.concat(args, " ")) or "",
				how or "?", exit_code or -1), 0)
		end
	else
		error("fork failed: " .. prog, 0)
	end
end




--------------------------------------------------------------------------------
-- ECHO THE COMMAND LINE, THEN RUN IT (PARITY WITH (set -x ...) BLOCKS)
--------------------------------------------------------------------------------
function run.runx(prog, args)
	args = args or {}
	print.output("+ " .. prog
		.. (#args > 0 and (" " .. table.concat(args, " ")) or "") .. "\n")
	run.run(prog, args)
end




--------------------------------------------------------------------------------
-- FORK+EXEC AND CAPTURE STDOUT; RETURN output, exit code (NO ERROR RAISED)
--------------------------------------------------------------------------------
function run.capture(prog, args)
	local read_fd, write_fd = unistd.pipe()
	local pid = unistd.fork()
	if pid == 0 then
		unistd.close(read_fd)
		unistd.dup2(write_fd, 1)
		unistd.close(write_fd)
		pcall(unistd.execp, prog, args or {})
		unistd._exit(127)
	elseif pid > 0 then
		unistd.close(write_fd)
		local chunks = {}
		while true do
			local chunk = unistd.read(read_fd, 4096)
			if not chunk or chunk == "" then
				break
			end
			chunks[#chunks + 1] = chunk
		end
		unistd.close(read_fd)
		local _, how, exit_code = wait(pid)
		return table.concat(chunks), exit_code
	else
		error("fork failed: " .. prog, 0)
	end
end




--------------------------------------------------------------------------------
-- CAPTURE STDOUT AS AN ARRAY OF LINES; RETURN lines, exit code
--------------------------------------------------------------------------------
function run.capture_lines(prog, args)
	local out, exit_code = run.capture(prog, args)
	local lines = {}
	for line in (out or ""):gmatch("[^\n]+") do
		lines[#lines + 1] = line
	end
	return lines, exit_code
end




--------------------------------------------------------------------------------
-- RUN cmds[1] | cmds[2] | ... > out (NO SHELL); EACH cmd IS {prog, args}.
-- flua posix has no open(), SO THE PARENT BRIDGES THE FINAL PIPE INTO THE
-- FILE. ERRORS ON ANY NONZERO EXIT.
--------------------------------------------------------------------------------
function run.pipeline(cmds, out)
	assert(#cmds > 0, "pipeline needs at least one command")
	local cmd_count = #cmds
	local reads, writes = {}, {}
	for idx = 1, cmd_count do
		reads[idx], writes[idx] = unistd.pipe()
	end
	-- pipes 1..cmd_count-1 link consecutive commands; the last pipe
	-- feeds the parent
	local pids = {}
	for idx = 1, cmd_count do
		local pid = unistd.fork()
		if pid == 0 then
			-- CHILD: stdin from the previous pipe (if any), stdout into
			-- this command's pipe; close EVERY inherited pipe fd except
			-- the two it dups (a leaked write end would block EOF)
			for pipe_idx = 1, cmd_count do
				if pipe_idx == idx - 1 then
					unistd.dup2(reads[pipe_idx], 0)
					unistd.close(reads[pipe_idx])
					unistd.close(writes[pipe_idx])
				elseif pipe_idx == idx then
					unistd.dup2(writes[pipe_idx], 1)
					unistd.close(writes[pipe_idx])
					unistd.close(reads[pipe_idx])
				else
					unistd.close(reads[pipe_idx])
					unistd.close(writes[pipe_idx])
				end
			end
			local prog, args = cmds[idx][1], cmds[idx][2]
			pcall(unistd.execp, prog, args or {})
			unistd._exit(127)
		elseif pid > 0 then
			pids[#pids + 1] = { pid = pid, prog = cmds[idx][1] }
		else
			error("fork failed: " .. cmds[idx][1], 0)
		end
	end
	-- PARENT: close every pipe fd except the final read end
	for idx = 1, cmd_count do
		if idx < cmd_count then
			unistd.close(reads[idx])
			unistd.close(writes[idx])
		else
			unistd.close(writes[idx])
		end
	end
	local out_file = assert(io.open(out, "w"))
	while true do
		local chunk = unistd.read(reads[cmd_count], 65536)
		if not chunk or chunk == "" then
			break
		end
		out_file:write(chunk)
	end
	unistd.close(reads[cmd_count])
	out_file:close()
	-- EVERY COMMAND MUST SUCCEED. A downstream death SIGPIPEs its upstream,
	-- so prefer the command that truly EXITED nonzero as the reported cause.
	local failure, cause
	for _, entry in ipairs(pids) do
		local _, how, exit_code = wait(entry.pid)
		if how ~= "exited" or exit_code ~= 0 then
			failure = failure or { prog = entry.prog, how = how,
				exit_code = exit_code }
			if how == "exited" and exit_code ~= 0 and not cause then
				cause = { prog = entry.prog, how = how,
					exit_code = exit_code }
			end
		end
	end
	local bad = cause or failure
	if bad then
		error(string.format("command failed: %s (exit %s %s)",
			bad.prog, bad.how or "?", bad.exit_code or -1), 0)
	end
end




--------------------------------------------------------------------------------
-- ESCAPE HATCH: RUN cmd THROUGH THE SHELL; ERROR OUT ON NONZERO EXIT
--------------------------------------------------------------------------------
function run.shell(cmd)
	local ok, _, exit_code = os.execute(cmd)
	if not ok then
		error(string.format("command failed (exit %s): %s",
			exit_code or -1, cmd), 0)
	end
end




--------------------------------------------------------------------------------
-- RETURN RUN MODULE
--------------------------------------------------------------------------------
return run
