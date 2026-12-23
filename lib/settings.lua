-- Saved settings: one address, and four knobs for each script.
local tabutil = require 'tabutil'

local DIR = _path.data .. "patternflow/"
local FILE = DIR .. "mod.data"
local VERSION = 2

local S = {
  cfg = {ip = "", speed = 2, arc_step = 43, maps = {}},
}

-- What each knob follows in a script you haven't set up yet. Nothing here
-- flashes: "note hit" and "beat" are left for people to choose.
local DEFAULT_FOLLOW = {"pitch", "level_out", "bar", nil}

function S.save()
  S.cfg.version = VERSION
  util.make_dir(DIR)
  tabutil.save(S.cfg, FILE)
end

-- version 1 stored a low and a high position in place of an amount
local function upgrade(t)
  if t.arc_step == 20 then t.arc_step = nil end -- the old, too slow default
  for _, map in pairs(t.maps or {}) do
    for n = 1, 4 do
      local k = map["k" .. n]
      if k and k.amount == nil then
        k.amount = util.clamp((k.hi or 80) - (k.lo or 20), -100, 100)
        k.lo, k.hi = nil, nil
      end
    end
  end
end

function S.load()
  if not util.file_exists(FILE) then return end
  local t = tabutil.load(FILE)
  if type(t) ~= "table" then return end
  if (t.version or 1) < VERSION then upgrade(t) end
  for key in pairs(S.cfg) do
    if t[key] ~= nil then S.cfg[key] = t[key] end
  end
  S.cfg.visual = t.visual -- the last pattern shown that wasn't an arc
end

-- One knob's settings for the running script:
-- {play=param id, follow="beat" or "param:id", amount=-100..100, smooth=}
function S.knob(n)
  local name = norns.state.name or "none"
  local map = S.cfg.maps[name]
  if map == nil then
    map = {}
    S.cfg.maps[name] = map
  end
  local key = "k" .. n
  if map[key] == nil then
    local first_format = map.pulse or map.knob1 or map.knob2 or map.knob3 or map.knob4
    local follow = DEFAULT_FOLLOW[n]
    if first_format then follow = map.pulse == n and "beat" or nil end
    map[key] = {
      play = map["knob" .. n], follow = follow, amount = 60, smooth = 3,
    }
  end
  return map[key]
end

return S
