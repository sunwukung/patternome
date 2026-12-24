-- Runs the mod against stand-ins for norns. Needs Lua 5.3, not a norns:
--   lua lib/test/mod_test.lua          (from the repository folder)
local now, sent, clocks, hooks, saved = 100, {}, {}, {}, nil
local drawn, page = {}, nil

util = {
  time = function() return now end,
  clamp = function(v, a, b) return math.max(a, math.min(b, v)) end,
  make_dir = function() end,
  file_exists = function() return saved ~= nil end,
  trim_string_to_width = function(s) return s end,
}
_path = {data = "/data/", code = "/code/"}
norns = {
  state = {name = "awake", script = "/code/awake/awake.lua"},
  menu = {status = function() return true end},
  system_cmd = function(cmd) sent[#sent + 1] = {"cmd", cmd} end,
}
osc = {send = function(to, path, args) sent[#sent + 1] = {to[2], path, args} end}
clock = {
  run = function(f) clocks[#clocks + 1] = coroutine.create(f) end,
  sleep = function(s) coroutine.yield(s) end,
  add_params = function() end,
  get_beats = function() return 0 end, get_tempo = function() return 120 end,
}
engine = {commands = {}}
local plain = {}
_norns = {
  osc = {event = function(p) plain[#plain + 1] = p end},
  vu = function() end, send_command = function() end,
  midi_send = function() end, midi = {event = function() end},
}
arc = {devices = {}, vports = {{}}}
local moves, presses = {}, {}
_norns.arc = {
  add = function(id) arc.devices[id] = {port = 1} end,
  delta = function(_, ring, d) moves[ring] = (moves[ring] or 0) + d end,
  key = function(_, ring, z) presses[#presses + 1] = {ring, z} end,
}
local cutoff = {id = "cutoff", name = "cutoff", t = 3, raw = 0.5}
function cutoff:get_raw() return self.raw end
params = {lookup = {cutoff = 1}, params = {cutoff}, moved = 0}
function params:lookup_param() return cutoff end
function params:visible() return true end
function params:delta(_, d) self.moved = self.moved + d end
screen = setmetatable({}, {__index = function(_, k)
  return function(s)
    if k == "clear" then drawn = {} end
    if k == "text" or k == "text_right" then drawn[#drawn + 1] = s end
  end
end})
_menu = {page = "patternome", redraw = function() page.redraw() end}
package.preload["core/mods"] = function()
  return {
    this_name = "patternome",
    hook = {register = function(which, _, f) hooks[which] = f end},
    menu = {
      register = function(_, m) page = m end,
      redraw = function() page.redraw() end, exit = function() end,
    },
  }
end
package.preload["textentry"] = function() return {enter = function() end} end
package.preload["tabutil"] = function()
  return {save = function(t) saved = t end, load = function() return saved end}
end
local folder = arg[0]:match("^(.*)lib/test/") or ""
table.insert(package.searchers, 2, function(name)
  local file = name:match("^patternome/(.+)$")
  if file then return assert(loadfile(folder .. file .. ".lua")), name end
end)

local passed = 0
local function check(what, got, want)
  if got ~= want then
    error(("%s: got %s, wanted %s"):format(what, tostring(got), tostring(want)), 2)
  end
  passed = passed + 1
end
local function last(path)
  for i = #sent, 1, -1 do if sent[i][2] == path then return sent[i][3] end end
end
local function shows(text)
  page.redraw()
  for _, s in ipairs(drawn) do if s == text then return true end end
  return false
end
local function from_pf(path, ...) _norns.osc.event("/patternflow/" .. path, {...}, {}) end

-- settings saved by the first release
saved = {ip = "", speed = 3, arc_step = 20, maps = {
  awake = {k1 = {lo = 90, hi = 10, smooth = 0, follow = "param:cutoff", play = "cutoff"}},
  other = {k1 = {lo = 20, hi = 80, smooth = 3}},
}}
require("patternome/lib/mod")
local settings = require("patternome/lib/settings")
local link = require("patternome/lib/link")
local visuals = require("patternome/lib/visuals")
local arc_mode = require("patternome/lib/arc")

check("old arc speed is replaced", settings.cfg.arc_step, 43)
check("other settings survive", settings.cfg.speed, 3)
check("reversed range becomes a negative amount", settings.knob(1).amount, -80)
check("default range becomes 60", settings.cfg.maps.other.k1.amount, 60)
check("low is gone", settings.knob(1).lo, nil)

check("amount 60 at the bottom", visuals.target(60, 0), 0.2)
check("amount 60 at the top", visuals.target(60, 1), 0.8)
check("amount -100 is reversed", visuals.target(-100, 1), 0)
check("amount 0 stays put", visuals.target(0, 1), 0.5)

norns.state.name = "fresh"
check("new scripts follow pitch", settings.knob(1).follow, "pitch")
check("and nothing on knob 4", settings.knob(4).follow, nil)
for n = 1, 4 do
  local f = settings.knob(n).follow
  check("nothing flashes by default", f == "hit" or f == "beat", false)
end
norns.state.name = "awake"

-- norns' own settings come last, and only its effects can be followed
local own = {id = "engine_level", name = "engine", t = 3}
local reverb = {id = "rev_return_level", name = "return level", t = 3}
params.params = {own, reverb}
clock.add_params() -- norns does this before it loads a script
params.params = {own, reverb, cutoff}
page.enc(2, 2)
page.key(3, 1)
page.key(3, 1)
page.redraw()
check("plays lists the script first", drawn[3], "cutoff")
check("then norns' settings", drawn[4], "engine level")
page.key(2, 1)
page.enc(2, 1)
page.key(3, 1)
page.enc(3, 1)
check("follows has the script's", shows("cutoff"), true)
check("follows has the reverb", shows("reverb return level"), true)
check("follows leaves levels out", shows("engine level"), false)
page.key(2, 1)
page.key(2, 1)
page.enc(2, -9)

-- finding Patternflow
hooks.script_post_init()
check("searches without an address", last("/find")[1], "-")
check("says so", shows("searching..."), true)
from_pf("ip", "10.0.0.7")
check("takes the address", settings.cfg.ip, "10.0.0.7")
check("claims it", last("/use")[1], "10.0.0.7")
from_pf("ip", "10.0.0.8")
check("keeps the first one", settings.cfg.ip, "10.0.0.7")

-- a relay that doesn't answer is started
local started = 0
for _, c in ipairs(clocks) do coroutine.resume(c) end
sent = {}
for _, c in ipairs(clocks) do coroutine.resume(c) end
for _, s in ipairs(sent) do if s[1] == "cmd" then started = started + 1 end end
check("silent relay is started", started > 0, true)

-- visuals
from_pf("pattern/name", "Wave Saw")
settings.knob(1).smooth = 0
visuals.reset()
visuals.update()
check("follows a parameter", last("/lanes")[2]:match("^a=0%.500,"), "a=0.500,")
from_pf("knob/1/delta", 2)
check("plays a parameter, with speed", params.moved, 6)
check("status when following", shows("following"), true)
from_pf("visuals", 2)
check("status when AUD is off", shows("AUD is off, K3"), true)
page.key(3, 1)
check("K3 turns AUD on", last("/aud")[1], "10.0.0.7")
from_pf("done", "")
from_pf("visuals", 1)

-- switching mode
page.enc(2, 1)
page.key(3, 1)
check("asks for the arc pattern", last("/show")[3], "norns_arc")
check("shows it is busy", shows("switching..."), true)
from_pf("done", "install failed")
check("reports a problem", shows("install failed"), true)
page.key(3, 1)
from_pf("pattern/name", "Norns Arc")
from_pf("done", "")
check("params shown without an arc script", shows("showing params"), true)
check("knobs still listed", shows("knob 1 >"), true)

arc.vports[1].delta = function() end
check("script plays the arc", shows("played by script"), true)
check("knobs hidden then", shows("knob 1 >"), false)
from_pf("knob/4/delta", 1)
for _ = 1, 10 do arc_mode.update() end
check("knob 4 turns ring 1, a full click", moves[1], 43)
from_pf("button/1/held", 1)
check("knob 1 presses ring 4", presses[1][1], 4)

-- a search that fails, then Patternflow coming back
now = now + 10
check("notices it has gone", shows("no signal, K3"), true)
link.find()
now = now + 10
check("gives up searching", shows("not found"), true)
from_pf("hello", "Patternflow")
check("clears that when it returns", shows("played by script"), true)

-- every packet decodes to what the script drew
local dev, seen = arc.devices[9000], {}
for ring = 1, 4 do for x = 1, 64 do dev:led(ring, x, (ring * x) % 16) end end
dev:refresh()
for _ = 1, 64 do
  arc_mode.update()
  for v in last("/lanes")[2]:gmatch("[%d%.]+") do
    local bits = math.floor(tonumber(v) * 8388608)
    for i = 0, 3 do seen[(bits >> 17) * 4 + i] = bits >> (13 - i * 4) & 15 end
  end
end
local wrong = 0
for i = 0, 255 do
  if seen[i] ~= ((i // 64 + 1) * (i % 64 + 1)) % 16 then wrong = wrong + 1 end
end
check("all 256 lights arrive", wrong, 0)

-- spectrum, with its two files kept in memory
local files = {}
io.open = function(name, how)
  if how == "r" and not files[name] then return nil end
  return {
    write = function(_, text) files[name] = text end,
    read = function() return files[name] end, close = function() end,
  }
end
os.remove = function(name) files[name] = nil end
local FLAG, STATE = "/tmp/patternflow-spectrum.on", "/tmp/patternflow-spectrum.state"
local function launches()
  local n = 0
  for _, s in ipairs(sent) do
    if s[1] == "cmd" and s[2]:match("lib/spectrum%.sh") then n = n + 1 end
  end
  return n
end
page.key(3, 1)
check("arc leads to spectrum", last("/show")[3], "norns_spectrum")
from_pf("done", "")
from_pf("pattern/name", "Norns Spectrum")
check("analyser gets the address", files[FLAG], "10.0.0.7")
check("analyser is started", launches(), 1)
check("says it is starting", shows("starting..."), true)
check("shows the mode", shows("spectrum"), true)
from_pf("pattern/name", "Norns Spectrum")
check("hearing the name again doesn't restart it", launches(), 1)
files[STATE] = "listening"
check("says it is listening", shows("listening"), true)
files[STATE] = "build failed"
check("says if it failed", shows("build failed"), true)
from_pf("pattern/name", "Norns Spectrum")
check("and then tries again", launches(), 2)
params.moved = 0
from_pf("knob/1/delta", 1)
check("knobs still play parameters", params.moved, 3)
check("spectrum isn't remembered as a visual", settings.cfg.visual, "Wave Saw")

-- back to visuals
page.key(3, 1)
check("returns to the last visual", last("/show")[2], "Wave Saw")

from_pf("pattern/name", "Wave Saw")
check("analyser is told to stop", files[FLAG], nil)

-- the bundled script handles its own messages
norns.state.script = "/code/patternome/patternflow.lua"
from_pf("hello", "x")
check("bundled script gets its OSC", plain[1], "/patternflow/hello")
print(passed .. " checks passed")
