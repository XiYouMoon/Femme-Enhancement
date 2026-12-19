-- Mod Settings Menu: the client library. Any UE4SS Lua mod for PUKEY GODDESS SHOT TRICK requires it to get a page in
-- the shared settings menu (Ctrl+F10 by default). MIT licence, see LICENSE.txt in Mods\ModSettingsMenu.
--
--   local ok, MSM = pcall(require, "ModSettingsMenu")
--   if not ok then MSM = nil end              -- not installed: the mod keeps its defaults and still runs
--   local page = MSM.register{ mod = "happy-hour", title = "Happy Hour", version = "1.0.0", api = 1, rows = {...} }
--   page:onChange(function(id, value, old) end)
--   page:get("speed")
--
-- The guide for modders is MODDERS.md. This file runs inside the calling mod's own Lua state and talks to the host mod
-- (Mods\ModSettingsMenu) through shared variables (ModSettingsMenu.protocol). Every call is safe before the host is up:
-- it is queued and the host picks it up when it starts. Every callback runs under pcall, an error is logged and never
-- reaches the host or the game.
local P = require("ModSettingsMenu.protocol")
local R = require("ModSettingsMenu.rows")
local Strings = require("ModSettingsMenu.ui.strings")
local Hotkeys = require("ModSettingsMenu.ui.hotkeys")
local json = P.json

local M = { API = P.API, VERSION = P.VERSION }

local env = {
  log = nil, clock = os.clock, store = nil, pages = {}, order = {}, ticking = false, locale = "en",
  localeCbs = {}, yieldCbs = {}, owner = nil, settings = nil, settingsPath = nil, binds = {}, queue = {},
}
M._env = env

local function default_log(level, text)
  local p = rawget(_G, "print")
  if p then pcall(p, "[ModSettingsMenu] " .. tostring(level) .. " " .. tostring(text) .. "\n") end
end
local function log(level, text) pcall(env.log or default_log, level, text) end

local function now() local ok, t = pcall(env.clock) return ok and tonumber(t) or 0 end

local function store()
  if not env.store then env.store = P.store(env.modRef, log) end
  return env.store
end

-- Options for tests and special hosts: log(level, text), clock (seconds), modRef (a ModRef stand in), settingsPath.
function M.setup(o)
  o = o or {}
  if type(o.log) == "function" then env.log = o.log end
  if type(o.clock) == "function" then env.clock = o.clock end
  if o.modRef ~= nil then env.modRef = o.modRef env.store = nil end
  if type(o.settingsPath) == "string" then env.settingsPath = o.settingsPath env.settings = nil end
  if type(o.origin) == "string" and o.origin ~= "" then env.origin = o.origin end   -- tests: which copy of the mod this is
  return true
end

------------------------------------------------------------------------------------------------------------------------
-- Saved values: one file the host writes, read here once per mod at register.
------------------------------------------------------------------------------------------------------------------------
local function saved_values(mod)
  if not env.settings then
    env.settings = {}
    local path = env.settingsPath or P.settings_path()
    local f = io.open(path, "rb")
    if f then
      local text = f:read("a")
      f:close()
      local data = P.decode(text)
      if type(data) == "table" and type(data.mods) == "table" then env.settings = data.mods end
    end
  end
  local v = env.settings[mod]
  return type(v) == "table" and v or {}
end

------------------------------------------------------------------------------------------------------------------------
-- Host facts
------------------------------------------------------------------------------------------------------------------------
function M.hostReady()
  local s = store()
  local beat = s.num(P.name("host", "beat"))
  return beat ~= nil and math.abs(now() - beat) < P.FRESH_SECONDS
end

function M.hostInfo()
  if not M.hostReady() then return nil end
  local s = store()
  return { api = s.num(P.name("host", "api")), version = s.str(P.name("host", "version")), locale = s.str(P.name("host", "locale")) or "en",
    menuKey = s.str(P.name("host", "menuKey")) or Hotkeys.MENU_DEFAULT }
end

-- true when the running host is at least this release. false and a reason when it is older, nil while no host answers.
function M.require(version)
  local info = M.hostInfo()
  if not info then return nil, "Mod Settings Menu is not running yet" end
  if P.version_at_least(info.version, version) then return true end
  return false, "Mod Settings Menu " .. tostring(info.version) .. " is older than " .. tostring(version)
end

function M.locale() return env.locale end
function M.onLocale(cb) if type(cb) == "function" then env.localeCbs[#env.localeCbs + 1] = cb end return true end

-- Whether the menu (or one of its cards) is open now.
function M.menuOpen()
  return M.hostReady() and store().num(P.name("host", "open")) == 1
end

-- The menu key now, as a label ("Ctrl+F10").
function M.menuKeyLabel()
  local chord = store().str(P.name("host", "menuKey")) or Hotkeys.MENU_DEFAULT
  return Hotkeys.chord_label(chord)
end

------------------------------------------------------------------------------------------------------------------------
-- Pages
------------------------------------------------------------------------------------------------------------------------
local Page = {}
Page.__index = Page

local function copy(v, depth)
  depth = depth or 0
  if type(v) ~= "table" or depth > 12 then
    if type(v) == "function" or type(v) == "userdata" or type(v) == "thread" then return nil end
    return v
  end
  if getmetatable(v) == getmetatable(json.null) and v == json.null then return v end
  local out = {}
  for k, x in pairs(v) do
    if type(k) == "string" or type(k) == "number" then out[k] = copy(x, depth + 1) end
  end
  return out
end

-- The rows as a plain list. A row that is not a table (false from `cond and {...}`) is left out and logged, and holes
-- (nil from `cond and {...} or nil`) close up. JSON has no holes: a list with one went over as an object and the host
-- saw no rows at all, and a false row broke register itself.
local function row_list(rows, mod)
  if type(rows) ~= "table" then return {} end
  local keys = {}
  for k in pairs(rows) do if math.type(k) == "integer" and k >= 1 then keys[#keys + 1] = k end end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do
    local r = rows[k]
    if type(r) == "table" then out[#out + 1] = copy(r, 1)
    else log("WARN", tostring(mod) .. ": row " .. k .. " is not a table (" .. tostring(r) .. "), left out") end
  end
  return out
end

local function guard(page, what, fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b = pcall(fn, ...)
  if not ok then log("ERROR", page.mod .. " " .. what .. ": " .. tostring(a)) return nil end
  return a, b
end

function Page:_rows_by_id()
  local map = {}
  for _, r in ipairs(self.rows) do if type(r) == "table" and type(r.id) == "string" then map[r.id] = r end end
  return map
end

function Page:_row(id) return self.byId[id] end

function Page:_dirty()
  self.dirty = true
end

-- The spec the host reads (only plain data: no function, no UObject).
function Page:_spec()
  return {
    api = self.api, mod = self.mod, title = self.title, version = self.version, accent = self.accent,
    strings = self.strings, rows = self.rows, values = self.values, status = self.status, rowStatus = self.rowStatus,
    secrets = self.secrets, openRow = self.openRow, lib = M.VERSION,
  }
end

function Page:get(id)
  local row = self.byId[id]
  if not row then return nil end
  local v
  if R.stored(row) then v = self.cache[id] else v = self.values[id] end
  -- A hotkey row whose default key another mod holds: no key until the player picks one (the host says which rows).
  if v == nil and row.type == "hotkey" and self.unbound[id] and R.stored(row) then return nil end
  if v ~= nil then
    local ok, clean = R.check(row, v)
    if ok then return clean end
  end
  return R.default(row)
end

function Page:set(id, value)
  local row = self.byId[id]
  if not row then log("WARN", self.mod .. " set: no row " .. tostring(id)) return false end
  if R.VALUED[row.type] then
    local ok, clean = R.check(row, value)
    if not ok then log("WARN", self.mod .. " set " .. tostring(id) .. ": " .. tostring(clean)) return false end
    value = clean
  end
  if R.stored(row) then
    self.cache[id] = value
    self.out.push({ op = "set", id = id, value = value })
  else
    self.values[id] = value
    self:_dirty()
  end
  if row.type == "hotkey" then self:_bind(value) end
  return true
end

-- Sets every value of the rows the mod owns (store = false) at once: the map replaces them all. Values are the mod's
-- own truth, so they are sent as given (the host still checks each against its row before it shows or uses it).
function Page:setValues(map)
  self.values = {}
  for id, v in pairs(type(map) == "table" and map or {}) do
    local row = self.byId[id]
    if row and not R.stored(row) then self.values[id] = copy(v) end
  end
  self:_dirty()
  return true
end

-- Sets every row status line at once: {id = {text = ..., tone = ...}}, the map replaces them all.
function Page:setStatuses(map)
  self.rowStatus = {}
  for id, st in pairs(type(map) == "table" and map or {}) do
    if type(st) == "table" and st.text ~= nil and st.text ~= "" then self.rowStatus[id] = { text = copy(st.text), tone = st.tone } end
  end
  self:_dirty()
  return true
end

function Page:setStatus(id, text, tone)
  if text == nil or text == "" then self.rowStatus[id] = nil
  else self.rowStatus[id] = { text = copy(text), tone = tone } end
  self:_dirty()
  return true
end

function Page:setPageStatus(tone, text, tag)
  if tone == nil and text == nil then self.status = nil
  else self.status = { tone = tone, text = copy(text), tag = copy(tag) } end
  self:_dirty()
  return true
end

-- The mod's own truth about a secret row: {saved, last4, refused, busy, busyText}.
function Page:setSecretState(id, st)
  if type(st) ~= "table" then self.secrets[id] = nil
  else
    self.secrets[id] = { saved = st.saved == true, last4 = type(st.last4) == "string" and st.last4:sub(1, 8) or nil,
      refused = st.refused == true, busy = st.busy == true, busyText = copy(st.busyText) }
  end
  self:_dirty()
  return true
end

function Page:secretRemoved(id, ok)
  self.out.push({ op = "secretRemoved", id = id, ok = ok == true })
  return true
end

function Page:updateRow(id, fields)
  local row = self.byId[id]
  if not row or type(fields) ~= "table" then return false end
  for k, v in pairs(fields) do
    if k ~= "id" and k ~= "type" then row[k] = copy(v) end
  end
  self:_dirty()
  return true
end

function Page:setRows(rows)
  if type(rows) ~= "table" then return false end
  self.rows = row_list(rows, self.mod)
  self.byId = self:_rows_by_id()
  self:_dirty()
  self:_bind_all()
  return true
end

function Page:setTitle(title) self.title = copy(title) self:_dirty() return true end
-- The row the menu selects when it opens this page (nil: the first row, or where the player was).
function Page:setOpenRow(id) self.openRow = type(id) == "string" and id or nil self:_dirty() return true end
function Page:setAccent(hex) self.accent = hex self:_dirty() return true end
function Page:setStrings(strings) self.strings = copy(strings) self:_dirty() return true end

function Page:flash(text, seconds) self.out.push({ op = "flash", text = copy(text), seconds = seconds }) return true end
function Page:notice(text, seconds) self.out.push({ op = "notice", text = copy(text), seconds = seconds }) return true end
function Page:open(rowId) self.out.push({ op = "open", row = rowId }) return true end
function Page:openSecret(id) self.out.push({ op = "openSecret", id = id }) return true end
function Page:close() self.out.push({ op = "close" }) return true end
function Page:card(spec)
  if type(spec) ~= "table" or type(spec.id) ~= "string" then return false end
  self.out.push({ op = "card", card = copy(spec) })
  return true
end
function Page:closeCard(id) self.out.push({ op = "closeCard", id = id }) return true end

-- Whether the menu shows this page now (as the host last said).
function Page:isOpen()
  if not M.menuOpen() then return false end
  return store().str(P.name("host", "page")) == self.mod
end

-- Whether one of this page's cards is open now.
function Page:cardOpen()
  if not M.menuOpen() then return false end
  return store().str(P.name("host", "card")) == self.mod
end

function Page:t(id, vars)
  return Strings.page_t(vars and { id = id, vars = vars } or id, self.strings, env.locale)
end

function Page:onChange(cb) self.cbs.change = cb return true end
function Page:onButton(cb) self.cbs.button = cb return true end
function Page:onSecret(cb) self.cbs.secret = cb return true end
function Page:onRemove(cb) self.cbs.remove = cb return true end
function Page:onCard(cb) self.cbs.card = cb return true end
function Page:onOpen(cb) self.cbs.open = cb return true end
function Page:onClose(cb) self.cbs.close = cb return true end
function Page:onLocale(cb) self.cbs.locale = cb return true end

-- Runs fn on each press of the key the hotkey row `id` holds now.
function Page:hotkey(id, fn)
  local row = self.byId[id]
  if not (row and row.type == "hotkey") then return false end
  self.hotkeyFns[id] = fn
  self:_bind(self:get(id))
  return true
end

------------------------------------------------------------------------------------------------------------------------
-- Hotkeys: one plain UE4SS bind per key, once per Lua state (UE4SS cannot remove a bind). The handler asks at press time
-- which hotkey rows hold that key now. Presses are queued and run on the next tick. While the menu is open, or when the
-- menu chord came in the same tick (Ctrl+F10 also fires a plain F10 bind), they are dropped.
------------------------------------------------------------------------------------------------------------------------
local function bind_key(name, mods, action)
  local RegisterKeyBind, Key, ModifierKey = rawget(_G, "RegisterKeyBind"), rawget(_G, "Key"), rawget(_G, "ModifierKey")
  if not (RegisterKeyBind and type(Key) == "table" and Key[name] ~= nil) then return false end
  local cb = function() env.queue[#env.queue + 1] = action end
  local ok, err
  if mods and #mods > 0 and type(ModifierKey) == "table" then
    local m = {}
    for _, n in ipairs(mods) do if ModifierKey[n] ~= nil then m[#m + 1] = ModifierKey[n] end end
    ok, err = pcall(RegisterKeyBind, Key[name], m, cb)
  else
    ok, err = pcall(RegisterKeyBind, Key[name], cb)
  end
  if not ok then log("WARN", "key bind " .. tostring(name) .. " failed: " .. tostring(err)) end
  return ok
end

-- The menu chord now (the host's, else the default).
local function menu_chord() return store().str(P.name("host", "menuKey")) or Hotkeys.MENU_DEFAULT end

-- The menu chord's own key, when this state binds that key plain: a bind for the chord too, so a plain press that came
-- with it can be dropped. Runs again whenever the chord changes (the host announces it after the mods registered, and the
-- player can pick another one), since a plain key is bound only once.
local function bind_chord()
  local chord = menu_chord()
  if env.chordChecked == chord then return end
  env.chordChecked = chord
  local mod, key = Hotkeys.parse_chord(chord)
  if not (mod and env.binds[key]) then return end
  local id = "chord:" .. mod .. "+" .. key
  if not env.binds[id] and bind_key(key, { mod }, id) then env.binds[id] = true end
end

function Page:_bind(name)
  if not Hotkeys.allowed(name) or env.binds[name] then return end
  -- A mod that binds its keys itself (bind = false on every row) gets none from here.
  local wanted = false
  for _, r in ipairs(self.rows) do
    if r.type == "hotkey" and r.bind ~= false and self:get(r.id) == name then wanted = true end
  end
  if not wanted then return end
  if bind_key(name, nil, "key:" .. name) then env.binds[name] = true end
  env.chordChecked = nil
  bind_chord()
end

function Page:_bind_all()
  for _, r in ipairs(self.rows) do
    if r.type == "hotkey" and r.bind ~= false then self:_bind(self:get(r.id)) end
  end
end

-- For the tests and the dev tools: a press of a plain key, as the bind would queue it.
function M.press(name) env.queue[#env.queue + 1] = "key:" .. tostring(name) end

local function drain()
  if #env.queue == 0 then return end
  local batch = env.queue
  env.queue = {}
  local menuChord = menu_chord()
  local chord = false
  for _, a in ipairs(batch) do if a == "chord:" .. menuChord then chord = true end end   -- an old menu chord opens nothing
  if M.menuOpen() then return end
  local _, chordKey = Hotkeys.parse_chord(menuChord)
  for _, a in ipairs(batch) do
    local name = type(a) == "string" and a:match("^key:(.+)$")
    if name and not (chord and name == chordKey) then
      for _, mod in ipairs(env.order) do
        local page = env.pages[mod]
        for _, r in ipairs(page.rows) do
          if r.type == "hotkey" and r.bind ~= false and page:get(r.id) == name and page.hotkeyFns[r.id] then
            guard(page, "hotkey " .. r.id, page.hotkeyFns[r.id])
          end
        end
      end
    end
  end
end

------------------------------------------------------------------------------------------------------------------------
-- Events from the host
------------------------------------------------------------------------------------------------------------------------
function Page:_event(e)
  local op, cbs = e.op, self.cbs
  if op == "change" then
    local row = self.byId[e.id]
    if not row then return end
    local old = self:get(e.id)
    if R.stored(row) then self.cache[e.id] = e.value else self.values[e.id] = e.value self:_dirty() end
    if row.type == "hotkey" then self:_bind(e.value) end
    guard(self, "onChange", cbs.change, e.id, e.value, old)
  elseif op == "button" then
    guard(self, "onButton", cbs.button, e.id)
  elseif op == "secret" then
    local text = e.text
    e.text = nil
    local ok, why = true, nil
    if cbs.secret then
      local okC, a, b = pcall(cbs.secret, e.id, text)
      if not okC then log("ERROR", self.mod .. " onSecret failed (the text is not logged)") ok, why = false, nil
      else ok, why = a ~= false, b end
    else
      ok = false
    end
    text = nil
    self.out.push({ op = "secretResult", id = e.id, ok = ok, why = copy(why) })
  elseif op == "remove" then
    guard(self, "onRemove", cbs.remove, e.id)
  elseif op == "card" then
    guard(self, "onCard", cbs.card, e.card, e.button, e.text, e.reason)
    e.text = nil
  elseif op == "open" then
    guard(self, "onOpen", cbs.open)
  elseif op == "close" then
    guard(self, "onClose", cbs.close, e.reason)
  elseif op == "values" then
    -- The host's saved values at its start (it may have read a newer file than this mod did).
    for id, v in pairs(type(e.values) == "table" and e.values or {}) do
      local row = self.byId[id]
      if row and R.stored(row) then self.cache[id] = v end
    end
    self:_bind_all()
  elseif op == "unbound" then
    -- Hotkey rows that fell back to a default key another mod holds (comma list of row ids): they hold no key.
    self.unbound = {}
    for id in tostring(e.ids or ""):gmatch("[^,]+") do self.unbound[id] = true end
    self:_bind_all()
  elseif op == "yield" then
    for _, cb in ipairs(env.yieldCbs) do guard(self, "onYield", cb) end
    M.input.release()
  end
end

------------------------------------------------------------------------------------------------------------------------
-- Register
------------------------------------------------------------------------------------------------------------------------
-- Which copy of a mod is calling: the script that called register (its path, the same after a reload of that mod and
-- different for a copy in another folder). nil when this Lua has no debug library: then no copy is ever refused.
-- env.origin overrides it (the tests).
-- This file's own chunk name, read by a direct getinfo(1) at load (level 1 is the function below, in this file).
-- Live round 20: the old loop called getinfo through pcall, which adds a C frame at level 1, so this file's own frame
-- was taken for the mod's script and every copy claimed the same origin.
local MY_SOURCE = (function()
  local dbg = rawget(_G, "debug")
  if type(dbg) ~= "table" or type(dbg.getinfo) ~= "function" then return nil end
  local ok, src = pcall(function() local info = dbg.getinfo(1, "S") return info and info.source end)
  return ok and src or nil
end)()

local function claim_origin()
  if env.origin then return env.origin end
  local dbg = rawget(_G, "debug")
  if type(dbg) ~= "table" or type(dbg.getinfo) ~= "function" or not MY_SOURCE then return nil end
  for level = 1, 12 do   -- C frames (pcall) and this file's frames are skipped, the first other script is the mod
    local ok, info = pcall(dbg.getinfo, level, "S")
    if not (ok and type(info) == "table") then return nil end
    local src = info.source
    if type(src) == "string" and src ~= MY_SOURCE and src:sub(1, 1) == "@" and #src > 1 then return src end
  end
  return nil
end

-- spec: mod, title, version, api, accent, strings, rows, autoTick (default true). Returns the page, or nil and why
-- (a bad id, or a second copy of a mod that is registered already).
function M.register(spec)
  if type(spec) ~= "table" then return nil, "register needs a table" end
  local mod = spec.mod
  if type(mod) ~= "string" or not mod:match(P.ID) or #mod > 40 then
    log("ERROR", "register: mod id must be lower case letters, numbers, - or _, up to 40 characters, got " .. tostring(mod))
    return nil, "bad mod id"
  end
  if env.pages[mod] then return env.pages[mod] end
  local s = store()
  -- Two copies of one mod (the same id from two folders) would write one page and one mailbox from two states, so the
  -- calls repeat or get lost. The first copy to register keeps the id, the second is refused and the host shows why.
  local origin = claim_origin()
  if origin then
    local owner = s.str(P.name("claim", mod))
    if owner and owner ~= origin then
      local alive = math.max(s.num(P.name("claim", mod, "at")) or -math.huge, s.num(P.name("mod", mod, "beat")) or -math.huge)
      if math.abs(now() - alive) < P.MOD_STALE_SECONDS then
        log("ERROR", "register: the mod id " .. mod .. " is already registered by another copy of this mod (" .. tostring(owner)
          .. "), this copy (" .. origin .. ") is refused, remove one of them")
        s.set(P.name("dup", mod), origin)
        return nil, "two copies of this mod are installed"
      end
    end
    s.set(P.name("claim", mod), origin)
    s.set(P.name("claim", mod, "at"), now())
  end
  local page = setmetatable({
    mod = mod, api = tonumber(spec.api) or P.API, title = copy(spec.title) or mod, version = tostring(spec.version or ""),
    accent = spec.accent, strings = copy(spec.strings) or {}, rows = row_list(spec.rows, mod), values = {}, cache = {},
    status = nil, rowStatus = {}, secrets = {}, cbs = {}, hotkeyFns = {}, dirty = true, written = nil, rev = 0, unbound = {},
  }, Page)
  page.byId = page:_rows_by_id()
  for id, v in pairs(saved_values(mod)) do
    local row = page.byId[id]
    if row and R.stored(row) then page.cache[id] = v end
  end
  page.out = P.outbox(s, P.name("toHost", mod))
  page.inbox = P.inbox(s, P.name("toMod", mod))
  env.pages[mod] = page
  env.order[#env.order + 1] = mod
  P.add_mod(s, mod)
  page:_flush()
  page:_bind_all()
  if spec.autoTick ~= false then M._autoTick() end
  return page
end

function Page:_flush()
  local s = store()
  if self.dirty then
    self.dirty = false
    local text, err = P.encode(self:_spec())
    if not text then log("ERROR", self.mod .. ": page could not be sent: " .. tostring(err))
    elseif text ~= self.written then
      self.written = text
      self.rev = (s.num(P.name("page", self.mod, "rev")) or 0) + 1
      s.set(P.name("page", self.mod), text)
      s.set(P.name("page", self.mod, "rev"), self.rev)
    end
  end
  self.out.flush()
end

------------------------------------------------------------------------------------------------------------------------
-- Input owner: a mod's own window (a typing box) that holds the game's input while the menu is closed.
------------------------------------------------------------------------------------------------------------------------
M.input = {}

-- Takes the game's input for this mod's own window. false and a reason while the menu is open or another mod holds it.
function M.input.acquire(reason)
  local s = store()
  local me = (env.order[1] or "mod") .. ":" .. tostring(reason or "window")
  if M.menuOpen() then return false, "menu open" end
  local owner = s.str(P.name("input", "owner")) or ""
  local beat = s.num(P.name("input", "beat"))
  if owner ~= "" and owner ~= me and beat and math.abs(now() - beat) < P.FRESH_SECONDS then return false, "held by " .. owner end
  env.owner = me
  s.set(P.name("input", "owner"), me)
  s.set(P.name("input", "beat"), now())
  return true
end

function M.input.release()
  if not env.owner then return true end
  local s = store()
  if (s.str(P.name("input", "owner")) or "") == env.owner then s.set(P.name("input", "owner"), "") end
  env.owner = nil
  return true
end

function M.input.held() return env.owner ~= nil end

-- fn runs when the menu wants the input (its key was pressed while this mod's window is open): close the window.
function M.input.onYield(fn) if type(fn) == "function" then env.yieldCbs[#env.yieldCbs + 1] = fn end return true end

------------------------------------------------------------------------------------------------------------------------
-- Tick
------------------------------------------------------------------------------------------------------------------------
function M.tick()
  local s = store()
  local t = now()
  local loc = s.str(P.name("host", "locale"))
  if loc and loc ~= env.locale and M.hostReady() then
    env.locale = Strings.locale_of(loc)
    for _, cb in ipairs(env.localeCbs) do local ok, err = pcall(cb, env.locale) if not ok then log("ERROR", "onLocale: " .. tostring(err)) end end
    for _, mod in ipairs(env.order) do
      local page = env.pages[mod]
      guard(page, "onLocale", page.cbs.locale, env.locale)
    end
  end
  if env.owner then s.set(P.name("input", "beat"), t) end
  bind_chord()
  drain()
  for _, mod in ipairs(env.order) do
    local page = env.pages[mod]
    s.set(P.name("mod", mod, "beat"), t)
    page.inbox.read(function(e) local ok, err = pcall(page._event, page, e) if not ok then log("ERROR", mod .. " event: " .. tostring(err)) end end)
    page:_flush()
  end
  return true
end

-- One game thread loop per Lua state (100 ms), started by the first register that wants it.
function M._autoTick()
  if env.ticking then return end
  local loop = rawget(_G, "LoopInGameThreadWithDelay")
  if type(loop) ~= "function" then return end
  env.ticking = true
  local ok, err = pcall(loop, 100, function()
    local okT, errT = pcall(M.tick)
    if not okT then log("ERROR", "tick: " .. tostring(errT)) end
    return false
  end)
  if not ok then env.ticking = false log("WARN", "no game thread loop: call ModSettingsMenu.tick() from your own loop (" .. tostring(err) .. ")") end
end

-- One instance whichever name loaded it.
package.loaded["ModSettingsMenu"] = M
package.loaded["ModSettingsMenu.ModSettingsMenu"] = M
return M
