-- The mod's pages in SYSTEM > MODS.
local mod = require 'core/mods'
local textentry = require 'textentry'
local here = (...):match("^(.*/)")
local settings = require(here .. "settings")
local listen = require(here .. "listen")
local link = require(here .. "link")
local visuals = require(here .. "visuals")
local arc_mode = require(here .. "arc")
local spectrum = require(here .. "spectrum")
local cfg = settings.cfg

local M = {open = nil} -- open: the knob whose page is showing
local page_name
local row, sub = "status", 1
local picking, pick, list = nil, 1, {}

function M.refresh()
  if picking then return end
  if norns.menu.status() and _menu.page == page_name then _menu.redraw() end
end

local function mode()
  return arc_mode.on() and "arc" or spectrum.on() and "spectrum" or "visuals"
end

---------------------------------------------------------------- main page

local function status_text()
  local job = link.busy()
  if job then return job .. "..." end
  if link.err then return link.err end
  if cfg.ip == "" then return "K3 to search" end
  if not link.connected() then return "no signal, K3" end
  if norns.state.script == "" then return "no script" end
  local fresh = link.lanes_at and util.time() - link.lanes_at < 3
  if fresh and link.lanes == 2 then return "AUD is off, K3" end
  if fresh and link.lanes == 0 then return "no visuals link" end
  if arc_mode.on() then
    return arc_mode.used() and "played by script" or "showing params"
  end
  if spectrum.on() then return spectrum.state() end
  return visuals.follows_any() and "following" or "connected"
end

local function status_act()
  if link.busy() then return end
  local fresh = link.lanes_at and util.time() - link.lanes_at < 3
  if cfg.ip == "" or not link.connected() then
    link.find()
  elseif fresh and link.lanes == 2 then
    link.aud_on()
  else
    link.err = nil
    link.greet()
  end
end

local function mode_act()
  if link.busy() or not link.connected() then return end
  local now = mode()
  if now == "visuals" then
    link.show_pattern(arc_mode.NAME, arc_mode.SLUG)
  elseif now == "arc" then
    link.show_pattern(spectrum.NAME, spectrum.SLUG)
  else
    link.show_pattern(cfg.visual or "-")
  end
end

local function enter_ip()
  textentry.enter(function(txt)
    if txt then
      cfg.ip = txt:gsub("%s", "")
      settings.save()
      link.greet()
    end
    _menu.redraw()
  end, cfg.ip, "PATTERNFLOW IP")
end

local ROWS = {
  status = {label = "status", text = status_text, act = status_act},
  mode = {
    label = "mode", act = mode_act, text = mode,
  },
  speed = {
    label = "speed",
    text = function() return "x" .. cfg.speed end,
    change = function(d) cfg.speed = util.clamp(cfg.speed + d, 1, 10) end,
  },
  arc_speed = {
    label = "arc speed",
    text = function() return tostring(cfg.arc_step) end,
    change = function(d) cfg.arc_step = util.clamp(cfg.arc_step + d, 1, 64) end,
  },
  ip = {
    label = "ip", act = enter_ip,
    text = function() return cfg.ip == "" and "not set" or cfg.ip end,
  },
}
for n = 1, 4 do
  ROWS["knob" .. n] = {
    label = "knob " .. n .. " >",
    act = function() M.open, sub = n, 1 end,
    text = function()
      local k = settings.knob(n)
      local p = listen.find_param(k.play)
      local plays = p and listen.label(p) or (k.play and "missing" or "-")
      if mode() ~= "visuals" then return plays end
      return plays .. " / " .. listen.source_name(k.follow)
    end,
  }
end

local VISUALS = {"status", "mode", "knob1", "knob2", "knob3", "knob4", "speed", "ip"}
local ARC = {"status", "mode", "arc_speed", "ip"}
-- the script doesn't use an arc, so the rings show what each knob plays
local ARC_PARAMS = {"status", "mode",
  "knob1", "knob2", "knob3", "knob4", "speed", "ip"}

local function main_rows()
  if not arc_mode.on() then return VISUALS end
  return arc_mode.used() and ARC or ARC_PARAMS
end

local function index_of(t, x)
  for i, v in ipairs(t) do if v == x then return i end end
  return 1
end

---------------------------------------------------------------- knob page

local function sub_rows()
  local k = settings.knob(M.open)
  local p = listen.find_param(k.play)
  local rows = {{"plays", p and listen.label(p) or (k.play and "missing" or "-"), "play"}}
  if mode() == "visuals" then
    rows[2] = {"follows", listen.source_name(k.follow), "follow"}
    rows[3] = {"amount", k.amount .. "%"}
    rows[4] = {"smooth", tostring(k.smooth)}
  end
  return rows
end

local function build_list(what)
  list = {{name = "(none)"}}
  if what == "follow" then
    for _, s in ipairs(listen.SOURCES) do
      table.insert(list, {id = s.id, name = s.name})
    end
  end
  -- the script's own parameters, then norns' settings
  local later = {}
  for i = 1, #params.params do
    local p = params.params[i]
    local fits = what == "play" or not listen.is_system(p) or listen.is_effect(p)
    if fits and listen.TURNABLE[p.t] and params:visible(i) then
      local id = what == "follow" and "param:" .. p.id or p.id
      local entry = {id = id, name = listen.label(p)}
      table.insert(listen.is_system(p) and later or list, entry)
    end
  end
  for _, entry in ipairs(later) do table.insert(list, entry) end
  pick = 1
  for i, e in ipairs(list) do
    if e.id and e.id == settings.knob(M.open)[what] then pick = i end
  end
  picking = what
end

---------------------------------------------------------------- controls

local m = {}

function m.init() M.open, picking = nil, nil end

function m.deinit()
  M.open, picking = nil, nil
  settings.save()
end

function m.key(n, z)
  if z ~= 1 then return end
  if picking then
    if n == 3 then
      settings.knob(M.open)[picking] = list[pick].id
      settings.save()
    end
    if n == 2 or n == 3 then picking = nil end
  elseif M.open then
    if n == 2 then
      M.open = nil
      settings.save()
    elseif n == 3 then
      local r = sub_rows()[sub]
      if r and r[3] then build_list(r[3]) end
    end
  elseif n == 2 then
    mod.menu.exit()
    return
  elseif n == 3 then
    local act = ROWS[row].act
    if act then act() end
    if row == "ip" then return end -- text entry draws itself
  end
  mod.menu.redraw()
end

function m.enc(n, d)
  if picking then
    pick = util.clamp(pick + (n == 3 and d * 10 or d), 1, #list)
  elseif M.open then
    local k = settings.knob(M.open)
    if n == 2 then
      sub = util.clamp(sub + d, 1, #sub_rows())
    elseif n == 3 and sub == 3 then
      k.amount = util.clamp(k.amount + d, -100, 100)
    elseif n == 3 and sub == 4 then
      k.smooth = util.clamp(k.smooth + d, 0, 20)
    end
  elseif n == 2 then
    local rows = main_rows()
    row = rows[util.clamp(index_of(rows, row) + d, 1, #rows)]
  elseif n == 3 and ROWS[row].change then
    ROWS[row].change(d)
  end
  mod.menu.redraw()
end

---------------------------------------------------------------- drawing

local function draw_position(pos)
  screen.rect(64, 2, 63, 5)
  screen.level(2)
  screen.fill()
  screen.rect(64, 2, 63 * util.clamp(pos, 0, 1), 5)
  screen.level(12)
  screen.fill()
end

function m.redraw()
  screen.clear()
  screen.level(4)
  screen.move(0, 7)
  local count, pos, get
  if picking then
    screen.text("KNOB " .. M.open .. (picking == "play" and " PLAYS" or " FOLLOWS"))
    count, pos = #list, pick
    get = function(i) return list[i].name end
  elseif M.open then
    screen.text("KNOB " .. M.open)
    local rows = sub_rows()
    sub = math.min(sub, #rows)
    count, pos = #rows, sub
    get = function(i) return rows[i][1], rows[i][2] end
    if visuals.position[M.open] and mode() == "visuals" then
      draw_position(visuals.position[M.open])
    end
  else
    screen.text("PATTERNFLOW")
    local rows = main_rows()
    pos = index_of(rows, row)
    row, count = rows[pos], #rows
    get = function(i) return ROWS[rows[i]].label, ROWS[rows[i]].text() end
    if link.connected() then
      screen.move(127, 7)
      screen.text_right(util.trim_string_to_width(link.pattern, 60))
    end
  end
  local first = util.clamp(pos - 2, 1, math.max(1, count - 4))
  for i = first, math.min(count, first + 4) do
    local y = 19 + (i - first) * 10
    local label, value = get(i)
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

function M.register(name)
  page_name = name
  mod.menu.register(name, m)
end

return M
