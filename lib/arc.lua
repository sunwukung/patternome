-- Makes Patternflow look like a monome arc while our arc pattern
-- is showing. arc/norns_arc/pattern.cpp is the other half.
local here = (...):match("^(.*/)")
local settings = require(here .. "settings")
local listen = require(here .. "listen")
local link = require(here .. "link")

local A = {RATE = 40} -- ring updates per second
local ARC_ID = 9000   -- any id a real monome device won't get

A.NAME, A.SLUG = "Norns Arc", "norns_arc" -- our pattern

-- The ring knob n turns, and also the knob that turns ring n. The rings
-- are in one row; the knobs are two rows of two, read as they sit.
local RINGS = {4, 2, 3, 1}

local function dark()
  local t = {}
  for i = 1, 256 do t[i] = 0 end
  return t
end

local device
local draft = dark()       -- what the script has drawn
local lit = dark()         -- what it has shown, by calling refresh
local turn = {0, 0, 0, 0}  -- movement still to pass on
local sent, again, at, dirty_at = {}, {}, 0, 0

function A.on() return link.pattern == A.NAME end

function A.reset() turn = {0, 0, 0, 0} end

local function set_light(i, val, rel)
  local v = rel and draft[i] + val or val
  draft[i] = util.clamp(math.floor(v), 0, 15)
end

-- a norns arc device whose lights go to Patternflow
function A.add_device()
  if device then return end
  _norns.arc.add(ARC_ID, "arc", "patternflow", nil)
  local d = arc.devices[ARC_ID]
  d.led = function(_, ring, x, val, rel)
    if ring < 1 or ring > 4 then return end
    set_light((ring - 1) * 64 + (math.floor(x) - 1) % 64 + 1, val, rel)
  end
  d.all = function(_, val, rel)
    for i = 1, 256 do set_light(i, val, rel) end
  end
  d.refresh = function()
    for i = 1, 256 do lit[i] = draft[i] end
  end
  d.intensity = function() end
  device = d
end

-- is the running script listening to our arc?
function A.used()
  if device == nil then return false end
  return device.delta ~= nil
    or (device.port ~= nil and arc.vports[device.port].delta ~= nil)
end

function A.turned(n, clicks)
  local ring = RINGS[n]
  turn[ring] = turn[ring] + clicks * settings.cfg.arc_step
end

function A.pressed(n, z)
  if device then _norns.arc.key(ARC_ID, RINGS[n], z) end
end

-- for scripts without arc support: each ring shows the parameter its
-- knob plays, as a dial from seven o'clock round to five
local function param_rings()
  local lights = dark()
  for ring = 1, 4 do
    local p = listen.find_param(settings.knob(RINGS[ring]).play)
    if p then
      local v = listen.read_param(p) * 48
      for i = 0, 48 do
        lights[(ring - 1) * 64 + (40 + i) % 64 + 1] = i <= v and 15 or 2
      end
    end
  end
  return lights
end

-- Each packet lights four neighbouring lights; pattern.cpp has the format.
-- Four packets fit in a message. Changed lights go first, twice, and
-- spare room repeats the rest in case any were lost.
local function packet(group, value)
  local bits = group << 17 | value << 1
  local ones, b = 0, bits
  while b > 0 do
    ones = ones + (b & 1)
    b = b >> 1
  end
  if ones % 2 == 0 then bits = bits | 1 end
  return string.format("%.8f", (bits + 0.5) / 8388608)
end

local function message(lights)
  local value = {}
  for g = 0, 63 do
    local v = 0
    for i = 1, 4 do v = v << 4 | lights[g * 4 + i] end
    value[g] = v
    if sent[g] ~= v then
      sent[g] = v
      again[g] = 2
    end
  end
  local out, used = {}, {}
  for copy = 2, 1, -1 do -- unsent changes, then second copies
    local from = dirty_at
    for i = 0, 63 do
      if #out == 4 then break end
      local g = (from + i) % 64
      if again[g] == copy and not used[g] then
        again[g] = copy - 1
        used[g] = true
        out[#out + 1] = packet(g, value[g])
        dirty_at = (g + 1) % 64
      end
    end
  end
  while #out < 4 do
    if not used[at] then out[#out + 1] = packet(at, value[at]) end
    at = (at + 1) % 64
  end
  return "a=" .. table.concat(out, ",")
end

function A.update()
  if not A.on() then return end
  for ring = 1, 4 do
    local left = turn[ring]
    if left ~= 0 then
      -- spread each click over a few steps, so it moves like an arc
      local d = left > 0 and math.ceil(left / 2) or math.floor(left / 2)
      turn[ring] = left - d
      _norns.arc.delta(ARC_ID, ring, d)
    end
  end
  if settings.cfg.ip == "" then return end
  link.lanes_out(message(A.used() and lit or param_rings()))
end

return A
