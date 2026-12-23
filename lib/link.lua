-- The connection to Patternflow. OSC goes straight there; everything else
-- goes through relay.py, which does the networking Lua can't.
local here = (...):match("^(.*/)")
local cfg = require(here .. "settings").cfg

local PF_PORT = 9001    -- Patternflow listens for OSC here
local RELAY_PORT = 9002 -- relay.py listens here
local RELAY = _path.code .. here .. "relay.py"

local K = {
  last_seen = nil,
  pattern = "-",           -- name of the pattern on Patternflow
  lanes = 0, lanes_at = nil, -- relay's report: 0 no link, 1 good, 2 AUD off
  job = nil, job_at = 0,   -- what the relay is busy with
  err = nil,
}
local acked_at = -100

function K.connected()
  return K.last_seen ~= nil and util.time() - K.last_seen < 3
end

function K.send(path, args)
  if cfg.ip == "" then return end
  osc.send({cfg.ip, PF_PORT}, "/patternflow/" .. path, args)
end

local function to_relay(path, args)
  osc.send({"127.0.0.1", RELAY_PORT}, path, args)
end

-- a new copy replaces any that is already running
function K.start_relay()
  norns.system_cmd("nohup python3 " .. RELAY ..
    " >>/tmp/patternflow-relay.log 2>&1 &", function() end)
end

-- Ask the relay for something. It answers every command, so silence means
-- it isn't running: start it and ask again.
local function command(path, args)
  local asked = util.time()
  to_relay(path, args)
  clock.run(function()
    clock.sleep(1)
    if acked_at < asked then
      K.start_relay()
      clock.sleep(3)
      to_relay(path, args)
    end
  end)
end

function K.lanes_out(text) to_relay("/lanes", {cfg.ip, text}) end

-- tell the relay which Patternflow is ours, and ask it to answer
function K.greet()
  if cfg.ip == "" then return end
  command("/use", {cfg.ip})
  K.send("ping")
end

local function begin(job)
  K.job, K.job_at, K.err = job, util.time(), nil
end

function K.busy()
  local limit = K.job == "searching" and 6 or 40
  if K.job and util.time() - K.job_at > limit then
    K.err = K.job == "searching" and "not found" or "timed out"
    K.job = nil
  end
  return K.job
end

function K.find()
  begin("searching")
  command("/find", {"-"})
end

function K.aud_on()
  begin("AUD on")
  command("/aud", {cfg.ip})
end

-- show a pattern by name, installing it first if it is one of ours
function K.show_pattern(name, slug)
  begin("switching")
  command("/show", {cfg.ip, name, slug or "-"})
end

-- messages from relay.py itself; true if this was one
function K.from_relay(path, args)
  if path == "/patternflow/relay" then
    acked_at = util.time()
  elseif path == "/patternflow/visuals" then
    K.lanes, K.lanes_at = args[1], util.time()
  elseif path == "/patternflow/done" then -- "" or what went wrong
    K.job = nil
    K.err = args[1] ~= "" and args[1] or nil
  else
    return false
  end
  return true
end

return K
