-- Works out where each following knob should be, and sends it.
local here = (...):match("^(.*/)")
local settings = require(here .. "settings")
local listen = require(here .. "listen")
local link = require(here .. "link")

local V = {RATE = 25} -- updates per second
V.position = {}       -- where each following knob is now, 0..1
local last = {}

function V.reset() V.position, last = {}, {} end

-- amount is how far the music moves the knob, centred on the middle.
-- Below zero it moves the other way.
function V.target(amount, v)
  return 0.5 + amount / 100 * (v - 0.5)
end

function V.update()
  local any = false
  local out = {}
  for n = 1, 4 do
    local k = settings.knob(n)
    local ok, v = pcall(listen.read, k.follow)
    if k.follow and ok and v and v == v then
      any = true
      local target = V.target(k.amount, v)
      local pos = V.position[n] or target
      -- rise quickly, fall gently
      local seconds = k.smooth * (v > (last[n] or 0) and 0.02 or 0.08)
      last[n] = v
      if seconds > 0 then
        target = pos + (target - pos) * (1 - math.exp(-1 / (V.RATE * seconds)))
      end
      V.position[n] = target
      out[n] = string.format("%.3f", target)
    else
      V.position[n] = nil
      out[n] = "-"
    end
  end
  if any and settings.cfg.ip ~= "" then
    link.lanes_out("a=" .. table.concat(out, ","))
  end
end

function V.follows_any()
  for n = 1, 4 do if settings.knob(n).follow then return true end end
  return false
end

return V
