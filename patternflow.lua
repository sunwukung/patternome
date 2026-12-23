-- patternflow
-- two-way OSC with a
-- Patternflow LED synth
--
-- Patternflow knobs:
--  1 cutoff  2 release  3 pitch
--  4 (driven by norns beat)
-- press knob 4: start/stop
--
-- K2 reconnect  K3 start/stop
-- E2/E3 turn Patternflow
--       knobs 1/2 remotely

engine.name = "PolyPerc"

-- Uses the address saved by the mod. To use this script with
-- another one, type it here: "192.168.1.50"
local PF_IP = nil
if PF_IP == nil then
  local file = _path.data .. "patternflow/mod.data"
  local saved = util.file_exists(file) and tab.load(file)
  PF_IP = saved and saved.ip or ""
end
local PF_PORT = 9001 -- port Patternflow listens on

local SCALE = {0, 3, 5, 7, 10}
local last_seen = nil
local pattern_name = "-"
local playing = false
local step = 0
local redraw_metro

local function pf_send(path, args)
  if PF_IP == "" then return end
  osc.send({PF_IP, PF_PORT}, "/patternflow/" .. path, args)
end

local function turn(knob, delta)
  pf_send("knob/" .. knob .. "/delta", {delta})
end

local function connected()
  return last_seen ~= nil and util.time() - last_seen < 3
end

-- knob number -> norns parameter. Add your own here.
-- Knob 4 is left out on purpose: norns drives it, and
-- Patternflow echoes remote turns back.
local KNOBS = {[1] = "pf_cutoff", [2] = "pf_release", [3] = "pf_root"}

local function osc_in(path, args, from)
  if path:sub(1, 13) ~= "/patternflow/" then return end
  last_seen = util.time()

  local knob = path:match("^/patternflow/knob/(%d)/delta$")
  if knob then
    local id = KNOBS[tonumber(knob)]
    if id then params:delta(id, args[1]) end
  elseif path == "/patternflow/button/4/press" then
    playing = not playing
  elseif path == "/patternflow/pattern/name" then
    pattern_name = args[1]
  end
end

local function sequence()
  while true do
    clock.sync(1 / 2)
    if playing then
      local note = params:get("pf_root") + SCALE[math.random(#SCALE)]
      engine.hz(440 * 2 ^ ((note - 69) / 12))
      -- nudge the visuals forward, then back, so they pulse
      turn(4, step % 2 == 0 and 2 or -2)
      step = step + 1
    end
  end
end

function init()
  params:add_separator("patternflow")
  params:add_control("pf_cutoff", "cutoff",
    controlspec.new(80, 8000, "exp", 0, 1200, "hz"))
  params:set_action("pf_cutoff", function(x) engine.cutoff(x) end)
  params:add_control("pf_release", "release",
    controlspec.new(0.05, 4, "exp", 0, 0.5, "s"))
  params:set_action("pf_release", function(x) engine.release(x) end)
  params:add_number("pf_root", "root note", 36, 84, 57)
  params:bang()

  osc.event = osc_in
  pf_send("ping") -- tells Patternflow where to send

  clock.run(sequence)
  redraw_metro = metro.init(function() redraw() end, 1 / 15)
  redraw_metro:start()
end

function key(n, z)
  if z == 0 then return end
  if n == 2 then pf_send("ping") end
  if n == 3 then playing = not playing end
end

function enc(n, d)
  if n == 2 then turn(1, d) end
  if n == 3 then turn(2, d) end
end

function redraw()
  screen.clear()
  screen.level(15)
  screen.move(0, 10)
  screen.text(connected() and "connected"
    or PF_IP == "" and "set up the mod first" or "no signal: check IP, K2")
  screen.level(5)
  screen.move(0, 22)
  screen.text("pattern: " .. pattern_name)
  screen.move(0, 36)
  screen.text("1 cutoff: " .. params:string("pf_cutoff"))
  screen.move(0, 46)
  screen.text("2 release: " .. params:string("pf_release"))
  screen.move(0, 56)
  screen.text("3 root: " .. params:string("pf_root"))
  screen.move(127, 10)
  screen.text_right(playing and "play" or "stop")
  screen.update()
end
