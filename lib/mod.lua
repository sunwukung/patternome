-- patternflow mod
-- Ties a Patternflow LED synth to whatever norns script is running.
-- It has three modes, and the pattern showing on Patternflow decides which:
--   visuals  knobs play the script's parameters, and follow the music
--   arc      with our arc pattern, Patternflow is a monome arc
--   spectrum with our spectrum pattern, it shows what norns is playing
-- Settings are saved per script. Turn a knob by hand and it stops
-- following for five seconds.
--
-- SYSTEM > MODS > (this folder's name)
--   E2 select   E3 change   K3 open / act   K2 back
--
-- lib/relay.py does the networking norns can't do from Lua.
-- Its log is /tmp/patternflow-relay.log

local mod = require 'core/mods'

local NAME = mod.this_name
local LIB = NAME .. "/lib/"
local settings = require(LIB .. "settings")
local listen = require(LIB .. "listen")
local link = require(LIB .. "link")
local visuals = require(LIB .. "visuals")
local arc_mode = require(LIB .. "arc")
local spectrum = require(LIB .. "spectrum")
local menu = require(LIB .. "menu")
local cfg = settings.cfg

-- the bundled patternflow.lua script does its own OSC handling
local function own_script()
  return (norns.state.script or ""):match("/patternflow%.lua$") ~= nil
end

---------------------------------------------------------------- messages

local function pattern_changed(name)
  link.pattern = name
  arc_mode.reset()
  if arc_mode.on() then
    arc_mode.add_device()
  elseif not spectrum.on() then
    cfg.visual = name
  end
  spectrum.update()
end

local function knob_turned(n, clicks)
  if arc_mode.on() and arc_mode.used() then
    arc_mode.turned(n, clicks)
    return
  end
  local p = listen.find_param(settings.knob(n).play)
  if p == nil then return end
  if listen.is_continuous(p) then clicks = clicks * cfg.speed end
  params:delta(p.id, clicks)
end

local function handle(path, args)
  if link.from_relay(path, args) then
    if not menu.open then menu.refresh() end
    return
  end
  if not link.connected() then link.err = nil end -- it's back
  link.last_seen = util.time()
  local n = tonumber(path:match("^/patternflow/knob/([1-4])/delta$"))
  local b = tonumber(path:match("^/patternflow/button/([1-4])/held$"))
  if n then
    knob_turned(n, args[1])
  elseif b then
    if arc_mode.on() then arc_mode.pressed(b, args[1]) end
  elseif path == "/patternflow/pattern/name" then
    pattern_changed(args[1])
  elseif path == "/patternflow/ip" and link.job == "searching" then
    cfg.ip = args[1]
    link.job = nil
    settings.save()
    link.greet()
  end
  if not path:match("/clicks$") then menu.refresh() end
end

-- Hook in below the script's own osc.event, so scripts can't
-- displace it and never see Patternflow traffic.
local function install()
  local original = _norns.osc.event
  _norns.osc.event = function(path, args, from)
    if path:sub(1, 13) == "/patternflow/" and not own_script() then
      local ok, err = pcall(handle, path, args)
      if not ok then print("patternflow: " .. tostring(err)) end
    else
      original(path, args, from)
    end
  end
  listen.install()
end

---------------------------------------------------------------- running

-- run fn at a steady rate; norns stops it when the script is cleared
local function every(rate, fn)
  clock.run(function()
    local tick = 0
    while true do
      local ok, err = pcall(fn, tick)
      if not ok and tick % (math.ceil(rate) * 10) == 0 then
        print("patternflow: " .. tostring(err))
      end
      tick = tick + 1
      clock.sleep(1 / rate)
    end
  end)
end

settings.load()
install()

mod.hook.register("system_post_startup", "patternflow", function()
  spectrum.stop()
  link.start_relay()
end)

mod.hook.register("script_post_init", "patternflow", function()
  if own_script() then
    spectrum.stop() -- we won't hear about the pattern changing
    return
  end
  listen.reset()
  visuals.reset()
  arc_mode.reset()
  if cfg.ip == "" then link.find() else link.greet() end

  every(1 / 5, function()
    if not link.connected() then link.send("ping") end
  end)
  every(visuals.RATE, function(tick)
    if not arc_mode.on() and not spectrum.on() then visuals.update() end
    if menu.open and tick % 3 == 0 then menu.refresh() end
  end)
  every(arc_mode.RATE, arc_mode.update)
end)

menu.register(NAME)
