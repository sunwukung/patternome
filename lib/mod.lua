-- patternflow mod
-- Ties a Patternflow LED synth to whatever norns script is running.
-- Each of its four knobs can
--   play    a parameter of the script, when you turn it, and
--   follow  something in the music, which moves the visuals.
-- Settings are saved per script. Your hand always wins: turn a knob
-- and it stops following for five seconds.
--
-- SYSTEM > MODS > (this folder's name)
--   E2 select   E3 change   K3 open / act   K2 back
--
-- With the "Norns Arc" pattern loaded, Patternflow becomes a monome arc
-- instead: scripts that support one can use its knobs and draw its rings.
--
-- Following needs Patternflow's Audio edition with AUD switched on.
-- lib/relay.py does the networking norns can't do from Lua.
-- Its log is /tmp/patternflow-relay.log

local mod = require 'core/mods'
local textentry = require 'textentry'
local tabutil = require 'tabutil'

local NAME = mod.this_name
local PF_PORT = 9001    -- Patternflow listens for OSC here
local RELAY_PORT = 9002 -- relay.py listens for knob positions here
local RATE = 25         -- visual updates per second

local SAVE_DIR = _path.data .. "patternflow/"
local SAVE_FILE = SAVE_DIR .. "mod.data"

-- paramset types that make sense on an endless knob
local NUMBER, OPTION, CONTROL, TAPER = 1, 2, 3, 5
local TURNABLE = {[NUMBER] = true, [OPTION] = true, [CONTROL] = true, [TAPER] = true}

local ARC_PATTERN = "Norns Arc"
local ARC_RATE = 40     -- ring updates per second
local ARC_ID = 9000     -- any id a real monome device won't get

local cfg = {ip = "", speed = 2, arc_step = 20, maps = {}}
local last_seen = nil
local visuals, visuals_at = 0, nil
local pattern = "-"

---------------------------------------------------------------- settings

local function save()
  util.make_dir(SAVE_DIR)
  tabutil.save(cfg, SAVE_FILE)
end

local function load()
  if not util.file_exists(SAVE_FILE) then return end
  local t = tabutil.load(SAVE_FILE)
  if type(t) ~= "table" then return end
  cfg.ip = t.ip or cfg.ip
  cfg.speed = t.speed or cfg.speed
  cfg.arc_step = t.arc_step or cfg.arc_step
  cfg.maps = t.maps or cfg.maps
end

-- settings of one knob for the running script:
-- {play=param id, follow="beat" or "param:id", lo=, hi=, smooth=}
local function knob(n)
  local name = norns.state.name or "none"
  local mp = cfg.maps[name]
  if mp == nil then
    mp = {}
    cfg.maps[name] = mp
  end
  local key = "k" .. n
  if mp[key] == nil then
    mp[key] = {
      lo = 20, hi = 80, smooth = 3,
      play = mp["knob" .. n],                    -- from the first version
      follow = mp.pulse == n and "beat" or nil,
    }
  end
  return mp[key]
end

-- the bundled patternflow.lua script does its own OSC handling
local function own_script()
  local s = norns.state.script or ""
  return s:match("/patternflow%.lua$") ~= nil
end

local function find_param(id)
  if id == nil or params.lookup[id] == nil then return nil end
  return params:lookup_param(id)
end

---------------------------------------------------------------- listening

-- Rescales a signal to 0..1 by the range it has covered lately, so
-- quiet music and narrow melodies still move the visuals.
local function auto_range(min_span)
  local lo, hi, at
  return function(v)
    local now = util.time()
    if lo == nil then lo, hi, at = v, v, now end
    local drift = math.min(1, (now - at) * 0.03)
    at = now
    lo, hi = lo + (v - lo) * drift, hi + (v - hi) * drift
    lo, hi = math.min(lo, v), math.max(hi, v)
    local span = math.max(hi - lo, min_span)
    return util.clamp((v - (lo + hi - span) / 2) / span, 0, 1)
  end
end

local heard = {}
local function reset_heard()
  heard = {out = 0, inp = 0, pitch = 0.5, note_at = -100}
  heard.scale_out = auto_range(16)
  heard.scale_in = auto_range(16)
  heard.scale_pitch = auto_range(12)
end
reset_heard()

local function on_note(note)
  heard.note_at = util.time()
  if note then heard.pitch = heard.scale_pitch(note) end
end

local function on_midi(data)
  if type(data) ~= "table" or not data[1] or not data[3] then return end
  if data[1] >= 0x90 and data[1] <= 0x9f and data[3] > 0 then
    -- channel 10 is drums: a hit, but not a pitch
    on_note(data[1] ~= 0x99 and data[2] or nil)
  end
end

-- Which engine commands play a note, and which argument is the pitch in
-- hz. Engines name these freely; this covers the usual conventions.
local function hz_argument(name, fmt)
  local n = name:lower():gsub("_", "")
  if n == "hz" then return 1 end
  if n == "noteon" or n == "start" then return #fmt >= 2 and 2 or 1 end
  if n == "trig" or n == "play" then return 0 end
  return nil
end

local engine_commands, engine_notes
local function on_engine(id, ...)
  if engine.commands ~= engine_commands then
    engine_commands, engine_notes = engine.commands, {}
    for name, c in pairs(engine.commands) do
      engine_notes[c.id] = hz_argument(name, c.fmt or "")
    end
  end
  local at = engine_notes[id]
  if at then
    local hz = at > 0 and select(at, ...) or nil
    if type(hz) == "number" and hz > 8 then
      on_note(69 + 12 * math.log(hz / 440) / math.log(2))
    else
      on_note(nil)
    end
  end
end

-- call before() ahead of tbl[key], without letting it break anything
local function listen(tbl, key, before)
  local original = tbl[key]
  tbl[key] = function(...)
    pcall(before, ...)
    return original(...)
  end
end

local function level(v, scale)
  if v < 2 then return 0 end -- silence
  return scale(v)
end

local SOURCES = {
  {"level out", "level_out", function() return level(heard.out, heard.scale_out) end},
  {"level in", "level_in", function() return level(heard.inp, heard.scale_in) end},
  {"note pitch", "pitch", function() return heard.pitch end},
  {"note hit", "hit", function()
    return math.exp(-(util.time() - heard.note_at) / 0.2)
  end},
  {"beat", "beat", function() return (1 - clock.get_beats() % 1) ^ 2 end},
  {"bar sweep", "bar", function()
    return 1 - math.abs(clock.get_beats() % 4 / 2 - 1)
  end},
  {"tempo", "tempo", function()
    return util.clamp((clock.get_tempo() - 60) / 120, 0, 1)
  end},
}
local SOURCE = {}
for _, s in ipairs(SOURCES) do SOURCE[s[2]] = {name = s[1], read = s[3]} end

local function read_param(p)
  if p.t == NUMBER then
    return (p:get() - p.min) / math.max(1, p.max - p.min)
  elseif p.t == OPTION then
    return (p:get() - 1) / math.max(1, p.count - 1)
  end
  return p:get_raw()
end

local function read_source(id)
  if SOURCE[id] then return SOURCE[id].read() end
  local p = find_param(id and id:match("^param:(.+)$"))
  return p and util.clamp(read_param(p), 0, 1) or nil
end

---------------------------------------------------------------- network

local function connected()
  return last_seen ~= nil and util.time() - last_seen < 3
end

local function send(path, args)
  if cfg.ip == "" then return end
  osc.send({cfg.ip, PF_PORT}, "/patternflow/" .. path, args)
end

-- a new copy replaces any that is already running
local function start_relay()
  norns.system_cmd("nohup python3 " .. _path.code .. NAME ..
    "/lib/relay.py >>/tmp/patternflow-relay.log 2>&1 &",
    function() end)
end

---------------------------------------------------------------- arc

-- Rings run in reading order: top left, top right, bottom left, bottom
-- right. Patternflow's knob 1 is the top right one.
local SWAP = {2, 1, 4, 3} -- ring of a knob, and knob of a ring

local function dark()
  local t = {}
  for i = 1, 256 do t[i] = 0 end
  return t
end

local A = {
  device = nil,
  draft = dark(),      -- what the script has drawn
  lit = dark(),        -- what it has shown, by calling refresh
  turn = {0, 0, 0, 0}, -- movement still to pass on
  sent = {}, again = {}, at = 0, dirty_at = 0,
}

local function arc_on() return pattern == ARC_PATTERN end

local function set_light(i, val, rel)
  local v = rel and A.draft[i] + val or val
  A.draft[i] = util.clamp(math.floor(v), 0, 15)
end

-- a norns arc device whose lights go to Patternflow
local function add_arc()
  if A.device then return end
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
    for i = 1, 256 do A.lit[i] = A.draft[i] end
  end
  d.intensity = function() end
  A.device = d
end

-- is the running script listening to our arc?
local function arc_used()
  local d = A.device
  if d == nil then return false end
  return d.delta ~= nil or (d.port ~= nil and arc.vports[d.port].delta ~= nil)
end

-- for scripts without arc support: each ring shows the parameter its
-- knob plays, as a dial from seven o'clock round to five
local function param_rings()
  local lights = dark()
  for ring = 1, 4 do
    local p = find_param(knob(SWAP[ring]).play)
    if p then
      local v = util.clamp(read_param(p), 0, 1) * 48
      for i = 0, 48 do
        local level = i <= v and 15 or 2
        lights[(ring - 1) * 64 + (40 + i) % 64 + 1] = level
      end
    end
  end
  return lights
end

-- Each packet lights four neighbouring lights; norns_arc/pattern.cpp has
-- the format. Four packets fit in a message. Changed lights go first,
-- twice, and spare room repeats the rest in case any were lost.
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

local function arc_message(lights)
  local value = {}
  for g = 0, 63 do
    local v = 0
    for i = 1, 4 do v = v << 4 | lights[g * 4 + i] end
    value[g] = v
    if A.sent[g] ~= v then
      A.sent[g] = v
      A.again[g] = 2
    end
  end
  local out, used = {}, {}
  for turn = 2, 1, -1 do -- unsent changes, then second copies
    local from = A.dirty_at
    for i = 0, 63 do
      if #out == 4 then break end
      local g = (from + i) % 64
      if A.again[g] == turn and not used[g] then
        A.again[g] = turn - 1
        used[g] = true
        out[#out + 1] = packet(g, value[g])
        A.dirty_at = (g + 1) % 64
      end
    end
  end
  while #out < 4 do
    if not used[A.at] then out[#out + 1] = packet(A.at, value[A.at]) end
    A.at = (A.at + 1) % 64
  end
  return "a=" .. table.concat(out, ",")
end

local function update_arc()
  for ring = 1, 4 do
    local left = A.turn[ring]
    if left ~= 0 then
      -- spread each click over a few steps, so it moves like an arc
      local d = left > 0 and math.ceil(left / 2) or math.floor(left / 2)
      A.turn[ring] = left - d
      _norns.arc.delta(ARC_ID, ring, d)
    end
  end
  if cfg.ip == "" then return end
  local lights = arc_used() and A.lit or param_rings()
  osc.send({"127.0.0.1", RELAY_PORT}, "/lanes", {cfg.ip, arc_message(lights)})
end

local position = {} -- where each following knob is now, 0..1

local function update_visuals()
  if arc_on() then return end
  local any = false
  local out = {}
  for n = 1, 4 do
    local k = knob(n)
    local ok, v = pcall(read_source, k.follow)
    if k.follow and ok and v and v == v then
      any = true
      local target = (k.lo + (k.hi - k.lo) * v) / 100
      local pos = position[n] or target
      -- rise quickly, fall gently
      local seconds = k.smooth * (v > (heard["v" .. n] or 0) and 0.02 or 0.08)
      heard["v" .. n] = v
      if seconds > 0 then
        target = pos + (target - pos) * (1 - math.exp(-1 / (RATE * seconds)))
      end
      position[n] = target
      out[n] = string.format("%.3f", target)
    else
      position[n] = nil
      out[n] = "-"
    end
  end
  if any and cfg.ip ~= "" then
    osc.send({"127.0.0.1", RELAY_PORT}, "/lanes",
      {cfg.ip, "a=" .. table.concat(out, ",")})
  end
end

local m = {row = 1, sub = 1, open = nil, picking = nil, pick = 1, list = {}}

local function refresh_menu()
  if norns.menu.status() and _menu.page == NAME then _menu.redraw() end
end

local function handle(path, args)
  if path == "/patternflow/visuals" then -- from relay.py
    visuals, visuals_at = args[1], util.time()
    if not m.open then refresh_menu() end
    return
  end
  last_seen = util.time()
  local n = tonumber(path:match("^/patternflow/knob/([1-4])/delta$"))
  if n and arc_on() and arc_used() then
    A.turn[SWAP[n]] = A.turn[SWAP[n]] + args[1] * cfg.arc_step
  elseif n then
    local param = find_param(knob(n).play)
    if param then
      local d = args[1]
      if param.t == CONTROL or param.t == TAPER then d = d * cfg.speed end
      params:delta(param.id, d)
    end
  elseif path == "/patternflow/pattern/name" then
    pattern = args[1]
    A.turn = {0, 0, 0, 0}
    if arc_on() then add_arc() end
  elseif arc_on() and A.device then
    local b = tonumber(path:match("^/patternflow/button/([1-4])/held$"))
    if b then _norns.arc.key(ARC_ID, SWAP[b], args[1]) end
  end
  if not path:match("/clicks$") then refresh_menu() end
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

  listen(_norns, "vu", function(in1, in2, out1, out2)
    heard.inp, heard.out = math.max(in1, in2), math.max(out1, out2)
  end)
  listen(_norns, "send_command", on_engine)
  listen(_norns, "midi_send", function(_, data) on_midi(data) end)
  listen(_norns.midi, "event", function(_, data) on_midi(data) end)
end

---------------------------------------------------------------- hooks

mod.hook.register("system_post_startup", "patternflow", function()
  start_relay()
end)

load()
install()

mod.hook.register("script_post_init", "patternflow", function()
  if own_script() then return end
  reset_heard()
  position = {}
  A.turn = {0, 0, 0, 0}
  -- norns cancels these when the script is cleared
  clock.run(function()
    while true do
      if not connected() then send("ping") end
      clock.sleep(5)
    end
  end)
  clock.run(function()
    local tick = 0
    while true do
      local ok, err = pcall(update_visuals)
      if not ok and tick % (RATE * 10) == 0 then
        print("patternflow: " .. tostring(err))
      end
      tick = tick + 1
      if m.open and not m.picking and tick % 3 == 0 then refresh_menu() end
      clock.sleep(1 / RATE)
    end
  end)
end)

mod.hook.register("script_post_init", "patternflow arc", function()
  if own_script() then return end
  clock.run(function()
    local tick = 0
    while true do
      if arc_on() then
        local ok, err = pcall(update_arc)
        if not ok and tick % (ARC_RATE * 10) == 0 then
          print("patternflow arc: " .. tostring(err))
        end
        tick = tick + 1
      end
      clock.sleep(1 / ARC_RATE)
    end
  end)
end)

---------------------------------------------------------------- menu

local MAIN = 10 -- status, visuals, ip, knobs 1-4, speed, arc, arc speed
local SUB = 5  -- plays, follows, low, high, smooth
local FIRST_KNOB = 3

local function follow_name(id)
  if id == nil then return "-" end
  if SOURCE[id] then return SOURCE[id].name end
  local p = find_param(id:match("^param:(.+)$"))
  return p and p.name or "missing"
end

local function play_name(id)
  local p = find_param(id)
  return p and p.name or (id and "missing" or "-")
end

local function follows_any()
  for n = 1, 4 do if knob(n).follow then return true end end
  return false
end

local function visuals_text()
  if not arc_on() and not follows_any() then return "nothing followed" end
  if norns.state.script == "" then return "no script" end
  if visuals_at == nil or util.time() - visuals_at > 3 then return "waiting" end
  return ({[0] = "no connection", arc_on() and "arc" or "following", "turn AUD on"})[visuals]
end

local function main_row(i)
  if i == 1 then
    if cfg.ip == "" then return "status", "set ip first" end
    return "status", connected() and "connected" or "no signal"
  elseif i == 2 then
    return "visuals", visuals_text()
  elseif i == 3 then
    return "ip", cfg.ip == "" and "not set" or cfg.ip
  elseif i == 8 then
    return "speed", "x" .. cfg.speed
  elseif i == 9 then
    if not arc_on() then return "arc", "load " .. ARC_PATTERN end
    return "arc", arc_used() and "played by script" or "showing params"
  elseif i == 10 then
    return "arc speed", tostring(cfg.arc_step)
  end
  local k = knob(i - FIRST_KNOB)
  return "knob " .. (i - FIRST_KNOB) .. " >",
    play_name(k.play) .. " / " .. follow_name(k.follow)
end

local function sub_row(i)
  local k = knob(m.open)
  if i == 1 then return "plays", play_name(k.play) end
  if i == 2 then return "follows", follow_name(k.follow) end
  if i == 3 then return "low", k.lo .. "%" end
  if i == 4 then return "high", k.hi .. "%" end
  return "smooth", tostring(k.smooth)
end

local function build_list(what)
  m.list = {{name = "(none)"}}
  if what == "follow" then
    for _, s in ipairs(SOURCES) do
      table.insert(m.list, {id = s[2], name = s[1]})
    end
  end
  for i = 1, #params.params do
    local p = params.params[i]
    if TURNABLE[p.t] and params:visible(i) then
      local id = what == "follow" and "param:" .. p.id or p.id
      table.insert(m.list, {id = id, name = p.name or p.id})
    end
  end
  m.pick = 1
  for i, e in ipairs(m.list) do
    if e.id and e.id == knob(m.open)[what] then m.pick = i end
  end
  m.picking = what
end

function m.init()
  m.open, m.picking = nil, nil
end

function m.deinit()
  m.open, m.picking = nil, nil
  save()
end

function m.key(n, z)
  if z ~= 1 then return end
  if m.picking then
    if n == 3 then
      knob(m.open)[m.picking] = m.list[m.pick].id
      save()
    end
    if n == 2 or n == 3 then m.picking = nil end
  elseif m.open then
    if n == 2 then
      m.open = nil
      save()
    elseif n == 3 and m.sub <= 2 then
      build_list(m.sub == 1 and "play" or "follow")
    end
  elseif n == 2 then
    mod.menu.exit()
    return
  elseif n == 3 then
    if m.row <= 2 then
      start_relay()
      send("ping")
    elseif m.row == 3 then
      textentry.enter(function(txt)
        if txt then
          cfg.ip = txt:gsub("%s", "")
          save()
          send("ping")
        end
        _menu.redraw()
      end, cfg.ip, "PATTERNFLOW IP")
      return
    elseif m.row <= FIRST_KNOB + 4 then
      m.open, m.sub = m.row - FIRST_KNOB, 1
    end
  end
  mod.menu.redraw()
end

function m.enc(n, d)
  if m.picking then
    m.pick = util.clamp(m.pick + (n == 3 and d * 10 or d), 1, #m.list)
  elseif m.open then
    local k = knob(m.open)
    if n == 2 then
      m.sub = util.clamp(m.sub + d, 1, SUB)
    elseif m.sub == 3 then
      k.lo = util.clamp(k.lo + d, 0, 100)
    elseif m.sub == 4 then
      k.hi = util.clamp(k.hi + d, 0, 100)
    elseif m.sub == 5 then
      k.smooth = util.clamp(k.smooth + d, 0, 20)
    end
  elseif n == 2 then
    m.row = util.clamp(m.row + d, 1, MAIN)
  elseif m.row == 8 then
    cfg.speed = util.clamp(cfg.speed + d, 1, 10)
  elseif m.row == 10 then
    cfg.arc_step = util.clamp(cfg.arc_step + d, 1, 64)
  end
  mod.menu.redraw()
end

function m.redraw()
  screen.clear()
  screen.level(4)
  screen.move(0, 7)
  local count, pos, row
  if m.picking then
    screen.text("KNOB " .. m.open .. (m.picking == "play" and " PLAYS" or " FOLLOWS"))
    count, pos = #m.list, m.pick
    row = function(i) return m.list[i].name end
  elseif m.open then
    screen.text("KNOB " .. m.open)
    count, pos, row = SUB, m.sub, sub_row
    if position[m.open] then -- live position
      screen.rect(64, 2, 63, 5)
      screen.level(2)
      screen.fill()
      screen.rect(64, 2, 63 * util.clamp(position[m.open], 0, 1), 5)
      screen.level(12)
      screen.fill()
    end
  else
    screen.text("PATTERNFLOW")
    count, pos, row = MAIN, m.row, main_row
    if connected() then
      screen.move(127, 7)
      screen.text_right(util.trim_string_to_width(pattern, 60))
    end
  end
  local first = util.clamp(pos - 2, 1, math.max(1, count - 4))
  for i = first, math.min(count, first + 4) do
    local y = 19 + (i - first) * 10
    local label, value = row(i)
    screen.level(i == pos and 15 or 4)
    screen.move(0, y)
    screen.text(label)
    if value then
      screen.move(127, y)
      screen.text_right(util.trim_string_to_width(value, 88))
    end
  end
  screen.update()
end

mod.menu.register(NAME, m)
