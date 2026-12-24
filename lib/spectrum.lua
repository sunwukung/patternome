-- Spectrum mode: while our spectrum pattern is showing, spectrum.c
-- measures what norns is playing and sends it to Patternflow.
local here = (...):match("^(.*/)")
local cfg = require(here .. "settings").cfg
local link = require(here .. "link")

local P = {NAME = "Norns Spectrum", SLUG = "norns_spectrum"}

-- The analyser runs for as long as the flag file exists, and reads
-- Patternflow's address from it. It says how it is getting on in the other.
local FLAG = "/tmp/patternflow-spectrum.on"
local STATE = "/tmp/patternflow-spectrum.state"
local SCRIPT = _path.code .. here .. "spectrum.sh"
local LOG = "/tmp/patternflow-spectrum.log"

local started = false

local function write(file, text)
  local f = io.open(file, "w")
  if f == nil then return false end
  f:write(text, "\n")
  f:close()
  return true
end

function P.on() return link.pattern == P.NAME end

-- "starting...", "building...", "listening", or what went wrong
function P.state()
  local f = io.open(STATE, "r")
  if f == nil then return "starting..." end
  local line = f:read("l")
  f:close()
  return line or "starting..."
end

local function failed()
  local s = P.state()
  return s ~= "listening" and not s:match("%.%.%.$")
end

function P.stop()
  os.remove(FLAG)
  started = false
end

-- call whenever the pattern or the address may have changed
function P.update()
  if not P.on() or cfg.ip == "" then
    P.stop()
    return
  end
  if not write(FLAG, cfg.ip) then return end
  if started and not failed() then return end
  started = true
  write(STATE, "starting...")
  norns.system_cmd("nohup sh " .. SCRIPT .. " >>" .. LOG .. " 2>&1 &",
    function() end)
end

return P
