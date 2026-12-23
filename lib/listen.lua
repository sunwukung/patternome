-- Everything a knob can follow: levels, notes, the clock and parameters.
local L = {}

-- paramset types that make sense on an endless knob
local NUMBER, OPTION, CONTROL, TAPER = 1, 2, 3, 5
L.TURNABLE = {[NUMBER] = true, [OPTION] = true, [CONTROL] = true, [TAPER] = true}

function L.is_continuous(p) return p.t == CONTROL or p.t == TAPER end

function L.find_param(id)
  if id == nil or params.lookup[id] == nil then return nil end
  return params:lookup_param(id)
end

-- norns puts its own mixer, effect and clock settings in front of every
-- script's parameters, clock last. Whatever is there by then is its own.
local system = {}
local function note_system_params()
  system = {}
  for _, p in ipairs(params.params) do
    if p.id then system[p.id] = true end
  end
end
function L.is_system(p) return system[p.id] == true end

-- norns' effects are worth following. Its levels and clock are not: they
-- are easily taken for the sound itself, and "tempo" is already a source.
function L.is_effect(p)
  return L.is_system(p) and (p.id:match("^rev") or p.id:match("^comp")) ~= nil
end

-- norns relies on its menu groups to explain names like "mix"
function L.label(p)
  local name = p.name or p.id
  if not L.is_system(p) then return name end
  if p.id:match("^rev_") then return "reverb " .. name:gsub("^rev ", "") end
  if p.id:match("^comp_") then return "comp " .. name end
  if p.id:match("^cut_") then return "softcut " .. name end
  if p.id:match("_level$") then return name .. " level" end
  return name
end

-- where a parameter is in its range, 0..1
function L.read_param(p)
  local v
  if p.t == NUMBER then
    v = (p:get() - p.min) / math.max(1, p.max - p.min)
  elseif p.t == OPTION then
    v = (p:get() - 1) / math.max(1, p.count - 1)
  else
    v = p:get_raw()
  end
  return util.clamp(v, 0, 1)
end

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

local heard
function L.reset()
  heard = {out = 0, inp = 0, pitch = 0.5, note_at = -100}
  heard.scale_out = auto_range(16)
  heard.scale_in = auto_range(16)
  heard.scale_pitch = auto_range(12)
end
L.reset()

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
local function tap(tbl, key, before)
  local original = tbl[key]
  tbl[key] = function(...)
    pcall(before, ...)
    return original(...)
  end
end

function L.install()
  local add_clock_params = clock.add_params
  clock.add_params = function(...)
    add_clock_params(...)
    pcall(note_system_params)
  end
  tap(_norns, "vu", function(in1, in2, out1, out2)
    heard.inp, heard.out = math.max(in1, in2), math.max(out1, out2)
  end)
  tap(_norns, "send_command", on_engine)
  tap(_norns, "midi_send", function(_, data) on_midi(data) end)
  tap(_norns.midi, "event", function(_, data) on_midi(data) end)
end

local function level(v, scale)
  if v < 2 then return 0 end -- silence
  return scale(v)
end

L.SOURCES = {
  {id = "level_out", name = "level out",
    read = function() return level(heard.out, heard.scale_out) end},
  {id = "level_in", name = "level in",
    read = function() return level(heard.inp, heard.scale_in) end},
  {id = "pitch", name = "note pitch", read = function() return heard.pitch end},
  {id = "hit", name = "note hit",
    read = function() return math.exp(-(util.time() - heard.note_at) / 0.2) end},
  {id = "beat", name = "beat",
    read = function() return (1 - clock.get_beats() % 1) ^ 2 end},
  {id = "bar", name = "bar sweep",
    read = function() return 1 - math.abs(clock.get_beats() % 4 / 2 - 1) end},
  {id = "tempo", name = "tempo",
    read = function() return util.clamp((clock.get_tempo() - 60) / 120, 0, 1) end},
}
local by_id = {}
for _, s in ipairs(L.SOURCES) do by_id[s.id] = s end

local function followed_param(id)
  return L.find_param(id and id:match("^param:(.+)$"))
end

-- the value of a source, 0..1, or nil if there is nothing to follow
function L.read(id)
  if by_id[id] then return by_id[id].read() end
  local p = followed_param(id)
  return p and L.read_param(p) or nil
end

function L.source_name(id)
  if id == nil then return "-" end
  if by_id[id] then return by_id[id].name end
  local p = followed_param(id)
  return p and L.label(p) or "missing"
end

return L
