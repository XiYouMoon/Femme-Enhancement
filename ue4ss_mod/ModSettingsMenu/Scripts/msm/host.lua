-- msm.host: the menu's host. Reads every mod's page and calls through shared variables (ModSettingsMenu.protocol),
-- checks them, keeps the saved values (msm.store), draws the menu and cards (msm.menu, msm.card), and tells each mod what
-- the player did. It never runs a mod's code and never reads a mod's files.
--
-- Safety: each mod has its own Lua state, so a mod's error cannot reach the host. Every spec and call is decoded under
-- pcall and checked (ModSettingsMenu.rows). A bad page is listed at home as "This page has a problem" with its first
-- reason, the other pages still work. A row that fails to build is left out. A mod that stops beating for 5 s shows
-- "This mod is not answering". At most 50 calls per mod per tick (the rest at the next ticks, more than 1000 waiting
-- are dropped) and one notice a second, logged once. Any host error inside a tick closes every window and gives the
-- input back.
local P = require("ModSettingsMenu.protocol")
local R = require("ModSettingsMenu.rows")
local U = require("ModSettingsMenu.ui.ue")
local Hold = require("ModSettingsMenu.ui.hold")
local Layout = require("ModSettingsMenu.ui.layout")
local Look = require("ModSettingsMenu.ui.look")
local Strings = require("ModSettingsMenu.ui.strings")
local Notice = require("ModSettingsMenu.ui.notice")
local Hotkeys = require("ModSettingsMenu.ui.hotkeys")
local Store = require("msm.store")
local Input = require("msm.input")
local Menu = require("msm.menu")
local Card = require("msm.card")

local H = {}
H.__index = H

H.MENU = "@menu"                 -- the menu's own page (never a mod id: "@" is not allowed there)
H.CALLS_PER_TICK = 50            -- calls of one mod handled per tick, the rest at the next ticks
H.CALLS_WAITING = 1000           -- more calls than this waiting: the mod floods, they are dropped
H.NOTICE_EVERY = 1
H.YIELD_WAIT = 0.5               -- the menu opens at the latest this long after a mod's window was asked to close
H.LOCALE_EVERY = 50              -- ticks between two reads of the game's culture

local function default_log(level, text)
  local p = rawget(_G, "print")
  if p then pcall(p, "[ModSettingsMenu] " .. tostring(level) .. " " .. tostring(text) .. "\n") end
end

-- o: log, clock (seconds), modRef, settingsPath, openFlagPath, fontPath, locale ("auto" or a code), version (this host's release)
function H.new(o)
  o = o or {}
  local self = setmetatable({ log = o.log or default_log, clock = o.clock, recs = {}, order = {}, active = false,
    standby = false, tickN = 0, localeMode = (o.locale == nil or o.locale == "auto") and "auto" or "fixed",
    openFlagPath = o.openFlagPath, recoverPending = o.openFlagPath ~= nil,
    clashSeen = {}, clashQueue = {},
    -- The host's own release (its main.lua), not the shared files': every copy of the host reads the one shared folder, so
    -- the shared version cannot tell an old renamed copy from a new one (live round 19, L6).
    version = type(o.version) == "string" and o.version ~= "" and o.version or P.VERSION }, H)
  self.id = P.session()
  self.store = P.store(o.modRef, self.log)
  self.settings = Store.new({ path = o.settingsPath, log = self.log })
  if self.localeMode == "fixed" then Strings.set_locale(o.locale) end
  local ctx = { now = 0, log = self.log, strings = Strings, fontPath = o.fontPath, colors = { background = "#08090b", text = "#eef0f2" } }
  self.ctx = ctx
  ctx.notice = Notice.new(ctx)
  self.notice = ctx.notice
  self.menu = Menu.new(ctx, self)
  self.card = Card.new(ctx, self)
  ctx.flashTarget = self.menu
  self.input = Input.new({ log = self.log, handle = function(a, seq) return self:_handle(a, seq) end })
  function ctx.pressSeq() return self.input:pressSeq() end
  function ctx.claim()
    if ctx.clickAt and ctx.now - ctx.clickAt < 0.25 then return false end
    ctx.clickAt = ctx.now
    return true
  end
  function ctx.closeOthers(except)
    if except ~= self.menu and self.menu:isOpen() then self.menu:close("other window") end
    if except ~= self.card and self.card:isOpen() then self.card:close("other window") end
  end
  function ctx.startCapture() self.input:bindAllPlain() end
  local chord = self.settings:menu("menuKey")
  if Hotkeys.parse_chord(chord) then self.input.chord = chord end
  Hold.listener = function(event, h)
    if event == "acquire" then pcall(self._write_flag, self, h) elseif Hold.count() == 0 then pcall(self._clear_flag, self) end
  end
  return self
end

function H:now()
  if self.clock then local ok, t = pcall(self.clock) if ok and tonumber(t) then return tonumber(t) end end
  return os.clock()
end

function H:_log(level, text) pcall(self.log, level, text) end

------------------------------------------------------------------------------------------------------------------------
-- Election: one host draws. A host that starts while a fresh one of the same or a newer release runs stands by. An
-- older one is taken over (it closes its windows and stops at its next tick, its key binds stay but do nothing).
------------------------------------------------------------------------------------------------------------------------
function H:_elect()
  local s = self.store
  local id = s.str(P.name("host", "id"))
  local beat = s.num(P.name("host", "beat"))
  local fresh = beat ~= nil and math.abs(self:now() - beat) < P.FRESH_SECONDS
  if self.active then
    if id ~= nil and id ~= self.id then
      self:_log("INFO", "another Mod Settings Menu took over, this copy stands by")
      self:_stand_down()
    end
    return self.active
  end
  if fresh and id ~= nil and id ~= self.id then
    local theirs = s.str(P.name("host", "version")) or "0"
    local theirApi = s.num(P.name("host", "api")) or 0
    if theirApi >= P.API and P.version_at_least(theirs, self.version) then
      if not self.standby then self:_log("INFO", "Mod Settings Menu " .. theirs .. " already runs, this copy stands by") end
      self.standby = true
      return false
    end
    self:_log("INFO", "an older Mod Settings Menu (" .. theirs .. ") runs, this copy takes over")
  end
  self:_take_over()
  return true
end

function H:_take_over()
  local s = self.store
  self.active, self.standby = true, false
  s.set(P.name("host", "id"), self.id)
  s.set(P.name("host", "api"), P.API)
  s.set(P.name("host", "version"), self.version)
  s.set(P.name("host", "menuKey"), self.input.chord)
  s.set(P.name("host", "locale"), Strings.locale())
  s.set(P.name("host", "beat"), self:now())
  self.input:bindKeys()
  -- Every mod gets the saved values again (they may have read the file before an earlier host wrote it).
  for _, rec in pairs(self.recs) do rec.sentValues = false rec.sentUnbound = "?" end   -- "?" never equals a real list
end

function H:_stand_down()
  self.active = false
  self.standby = true
  self:closeAll("stood down")
end

------------------------------------------------------------------------------------------------------------------------
-- Open flag: a file that exists while a window holds the game's input. If the Lua state dies with a window open, the
-- next load finds it and gives the input back.
------------------------------------------------------------------------------------------------------------------------
function H:_write_flag(h)
  if not self.openFlagPath then return end
  local f = io.open(self.openFlagPath, "wb")
  if not f then return end
  f:write(string.format("mode=%s\ncursor=%s\nreason=%s\n", h:restore_mode(), tostring(h.cursorWas), h.reason))
  if h.nav and h.nav.path then f:write("nav=" .. h.nav.path .. "\n") end
  if h.navComp then f:write("navInput=true\n") end
  local cap = h.captureWas
  if cap == nil then cap = U.capture_mode() end
  if type(cap) == "number" then f:write("capture=" .. cap .. "\n") end
  f:close()
end

function H:_clear_flag()
  if self.openFlagPath then os.remove(self.openFlagPath) end
end

function H:_recover()
  local f = self.openFlagPath and io.open(self.openFlagPath, "rb")
  if not f then return true end
  local text = f:read("a") or ""
  f:close()
  local pc = U.player_controller()
  if not pc then return false end
  local mode = text:match("mode=(%w+)") or "game"
  local cursor = text:match("cursor=(%w+)") == "true"
  local reason = text:match("reason=([%w_]+)")
  local wbl = U.wbl()
  if wbl then
    if mode == "gameAndUI" then U.call(wbl, "SetInputMode_GameAndUIEx", pc, nil, 0, false, true)
    else U.call(wbl, "SetInputMode_GameOnly", pc, true) end
  end
  U.set(pc, "bShowMouseCursor", cursor)
  local sub = U.game_instance_subsystem("BCS_InputLockSubsystem", pc)
  if sub then
    for _, r in ipairs({ reason or "ModSettingsMenu", "ModSettingsMenu", "ModSettingsMenuCard" }) do
      U.call(sub, "ReleaseLocksByOwner", pc, U.name(r))
    end
  end
  local navPath = text:match("nav=([^\r\n]+)")
  local nav = navPath and U.static(navPath)
  if nav then U.call(nav, "SetIsEnabled", true) end
  if text:find("navInput=true", 1, true) then
    local comp = U.first_of("UINavPCComponent")
    if comp then U.call(comp, "SetAllowAllMenuInput", true) end
  end
  local cap = tonumber(text:match("capture=(%d+)"))
  if cap and U.capture_mode() ~= cap then U.set_capture_mode(cap) end
  self:_log("WARN", "gave back input left held by an earlier load (" .. mode .. ")")
  self:_clear_flag()
  return true
end

------------------------------------------------------------------------------------------------------------------------
-- Pages: reading and checking
------------------------------------------------------------------------------------------------------------------------
local function str_or_label(v)
  if type(v) == "string" then return true end
  if type(v) == "table" and (type(v.id) == "string" or type(v.t) == "string") then return true end
  return false
end

-- A clean copy of a row, or nil and why (the row is left out).
local function clean_row(raw, n)
  if type(raw) ~= "table" then return nil, "row " .. n .. " is not a table" end
  local row = {}
  for k, v in pairs(raw) do row[k] = v end
  local t = row.type
  if t ~= "header" and t ~= "info" then
    if type(row.id) ~= "string" or not row.id:match(P.ROW_ID) or #row.id > 64 then return nil, "row " .. n .. " has no usable id" end
  elseif type(row.id) ~= "string" then
    row.id = "_" .. n
  end
  if not R.TYPES[t] then
    row.type, row.newer, row.text = "info", true, nil
  end
  if row.label ~= nil and not str_or_label(row.label) then return nil, "row " .. tostring(row.id) .. " has a label that is not text" end
  if row.type == "choice" then
    local cs = R.choices(row)
    if #cs == 0 then return nil, "choice row " .. row.id .. " has no choices" end
    if #cs > R.LIMITS.choices then return nil, "choice row " .. row.id .. " has too many choices" end
  end
  if row.type == "secret" and type(row.steps) == "table" then
    local s = {}
    for i = 1, math.min(R.LIMITS.steps, #row.steps) do s[i] = row.steps[i] end
    row.steps = s
  end
  return row
end

-- Checks a decoded spec against the rules. Returns the clean spec, or nil and the first reason.
function H.clean_spec(raw, id)
  if type(raw) ~= "table" then return nil, "the page is not readable" end
  if raw.mod ~= id then return nil, "the page names another mod" end
  local api = tonumber(raw.api) or P.API
  if api > P.API then return nil, "needs a newer Mod Settings Menu (protocol " .. api .. ")", "newer" end
  if type(raw.rows) ~= "table" then return nil, "the page has no rows" end
  if #raw.rows > R.LIMITS.rows then return nil, "the page has more than " .. R.LIMITS.rows .. " rows" end
  local spec = { mod = id, api = api, title = str_or_label(raw.title) and raw.title or id, version = type(raw.version) == "string" and raw.version:sub(1, 20) or "",
    accent = Look.is_color(raw.accent) and raw.accent or nil, strings = type(raw.strings) == "table" and raw.strings or {},
    values = type(raw.values) == "table" and raw.values or {}, rowStatus = type(raw.rowStatus) == "table" and raw.rowStatus or {},
    secrets = type(raw.secrets) == "table" and raw.secrets or {}, status = type(raw.status) == "table" and raw.status or nil,
    openRow = type(raw.openRow) == "string" and raw.openRow or nil,
    rows = {}, skipped = {} }
  local seen = {}
  for n, r in ipairs(raw.rows) do
    local row, why = clean_row(r, n)
    if row then
      if seen[row.id] then return nil, "two rows have the id " .. row.id end
      seen[row.id] = true
      spec.rows[#spec.rows + 1] = row
    else
      spec.skipped[#spec.skipped + 1] = why
    end
  end
  return spec
end

function H:_rec(id)
  local rec = self.recs[id]
  if rec then return rec end
  rec = { id = id, rev = nil, spec = nil, problem = nil, inbox = P.inbox(self.store, P.name("toHost", id)),
    out = P.outbox(self.store, P.name("toMod", id)), noticeAt = -10, dropLogged = false }
  self.recs[id] = rec
  self.order[#self.order + 1] = id
  return rec
end

function H:_load_spec(rec)
  local rev = self.store.num(P.name("page", rec.id, "rev"))
  if rev == nil or rev == rec.rev then return false end
  rec.rev = rev
  self.clashCache = nil
  local raw, err = P.decode(self.store.str(P.name("page", rec.id)))
  local spec, why, kind = nil, err, nil
  if raw then spec, why, kind = H.clean_spec(raw, rec.id) end
  if not spec then
    if rec.problem ~= why then self:_log("WARN", rec.id .. ": page refused: " .. tostring(why)) end
    rec.problem, rec.problemKind = why or "unknown", kind
    rec.title = type(raw) == "table" and raw.title or rec.id
    rec.strings = type(raw) == "table" and type(raw.strings) == "table" and raw.strings or {}
    return true
  end
  for _, why2 in ipairs(spec.skipped) do
    if not (rec.skipLogged and rec.skipLogged[why2]) then
      rec.skipLogged = rec.skipLogged or {}
      rec.skipLogged[why2] = true
      self:_log("WARN", rec.id .. ": " .. why2 .. ", left out")
    end
  end
  if not rec.spec then self:_log("INFO", rec.id .. ": page registered (" .. #spec.rows .. " rows)") end
  rec.modValues = spec.values
  spec.values = self:_with_pending(rec, spec.values)
  rec.spec, rec.problem, rec.problemKind = spec, nil, nil
  rec.title, rec.strings = spec.title, spec.strings
  return true
end

-- A change of a row the mod owns (store = false) is the truth for the host until the mod has read it: a page the mod
-- wrote before it read the change still has the old value, and showing that for a tick made a second press flip from
-- the wrong side. rec.pending[rowId] = {value, item}, kept while the change is unacked in rec.out.
function H:_with_pending(rec, values)
  if not (rec.pending and next(rec.pending)) then return values end
  local out = {}
  for k, v in pairs(values) do out[k] = v end
  for id, p in pairs(rec.pending) do out[id] = p.value end
  return out
end

-- Lets go of the changes the mod has acked: from then on the mod's own page is the truth again.
function H:_release_pending(rec)
  if not (rec.pending and next(rec.pending)) then return end
  rec.out.flush()               -- drops what the mod acked
  local live = {}
  for _, it in ipairs(rec.out.items) do live[it] = true end
  local freed = false
  for id, p in pairs(rec.pending) do
    if not live[p.item] then rec.pending[id] = nil freed = true end
  end
  if freed and rec.spec and rec.modValues then
    rec.spec.values = self:_with_pending(rec, rec.modValues)
    rec.refreshDue = true
  end
end

function H:_stale(rec)
  local beat = self.store.num(P.name("mod", rec.id, "beat"))
  return beat == nil or math.abs(self:now() - beat) > P.MOD_STALE_SECONDS
end

------------------------------------------------------------------------------------------------------------------------
-- What the menu asks
------------------------------------------------------------------------------------------------------------------------
-- The first n bytes of text, never ending inside a UTF-8 character (a cut Japanese text stays valid). With ellipsis the
-- result, "..." included, is at most n bytes. Returns the text and whether it was cut.
function H.cut(text, n, ellipsis)
  text = tostring(text or "")
  if #text <= n then return text, false end
  local keep = ellipsis and math.max(0, n - 3) or n
  -- byte keep + 1 must start a character: a continuation byte (10xxxxxx) means the cut is inside one, back up
  while keep > 0 do
    local b = text:byte(keep + 1)
    if b and b >= 0x80 and b < 0xC0 then keep = keep - 1 else break end
  end
  return text:sub(1, keep) .. (ellipsis and "..." or ""), true
end

-- An info row's text longer than this is cut when it is drawn. The card shows a row only when all of it fits the list
-- (Menu.LIST_BUDGET, 503 px): a row is 22 px a line, one line for the label and one per 70 bytes of text (menu.lua
-- _build), so 1200 bytes are 418 px and leave room for a row beside it. A longer one was never drawn (live round 19).
H.INFO_SHOWN = 1200

function H:t(rec, label)
  if label == nil then return "" end
  local strings = rec and (rec.spec and rec.spec.strings or rec.strings) or nil
  local text = Strings.page_t(label, strings, Strings.locale())
  return (H.cut(text, R.LIMITS.info))
end

function H:title(rec)
  if not rec then return "" end
  if rec.id == H.MENU then return Strings.t("menu.page") end
  local text = self:t(rec, rec.title or rec.id)
  return (H.cut(text, R.LIMITS.label))
end

-- The info row as the card draws it: text over INFO_SHOWN bytes is cut with an ellipsis (logged once per row).
function H:_short_info(rec, r)
  local full = self:t(rec, r.text)
  if #full <= H.INFO_SHOWN then return r end
  local row = {}
  for k, v in pairs(r) do row[k] = v end
  row.text = H.cut(full, H.INFO_SHOWN, true)
  rec.cutLogged = rec.cutLogged or {}
  if not rec.cutLogged[r.id] then
    rec.cutLogged[r.id] = true
    self:_log("WARN", rec.id .. ": info row " .. tostring(r.id) .. " has " .. #full .. " bytes of text, cut to " .. H.INFO_SHOWN .. " so the card can draw it")
  end
  return row
end


-- The keys hotkey rows with menuBase = false hold now (something outside UE4SS reads them): no menu chord may use one.
function H:_raw_keys()
  local keys = {}
  for _, rec in pairs(self.recs) do
    for _, r in ipairs(rec.spec and rec.spec.rows or {}) do
      if r.type == "hotkey" and r.menuBase == false then
        local v = self:value(rec, r)
        if v then keys[v] = true end
      end
    end
  end
  return keys
end

function H:_menu_rows()
  local chords, raw = {}, self:_raw_keys()
  for _, c in ipairs(Hotkeys.menu_chords()) do
    local _, key = Hotkeys.parse_chord(c)
    if c == self.input.chord or not raw[key] then chords[#chords + 1] = { value = c, label = Hotkeys.chord_label(c) } end
  end
  local count = 0
  for _, rec in pairs(self.recs) do if rec.spec or rec.problem then count = count + 1 end end
  return {
    { type = "header", id = "_general", label = Strings.t("menu.general") },
    { type = "choice", id = "menuKey", label = Strings.t("menu.key"), help = Strings.t("menu.keyHelp"), choices = chords, default = Hotkeys.MENU_DEFAULT },
    { type = "choice", id = "accent", label = Strings.t("menu.accent"), help = Strings.t("menu.accentHelp"),
      choices = { { value = "own", label = Strings.t("accent.own") }, { value = "one", label = Strings.t("accent.one") } }, default = "own" },
    { type = "header", id = "_about", label = Strings.t("menu.about") },
    { type = "info", id = "_version", label = Strings.t("menu.version"), text = Strings.t("menu.versionText", { version = self.version, count = count }) },
  }
end

function H:_menu_rec()
  if not self.menuRec then self.menuRec = { id = H.MENU, synthetic = true } end
  self.menuRec.spec = { mod = H.MENU, rows = self:_menu_rows(), values = {}, strings = {}, rowStatus = {}, secrets = {} }
  return self.menuRec
end

------------------------------------------------------------------------------------------------------------------------
-- Two mods with one default hotkey. The clash check at a pick (H:conflict) cannot see rows that only hold their default.
-- The mod registered first keeps the key. A key the player saved (or a mod owned row's value) comes before any default,
-- and a hotkey row that falls back to a default another mod holds is unbound: no value here, and the client library is
-- told (the "unbound" call) so it does not fire the row. The player picks a key for it. Nothing is saved for this.
------------------------------------------------------------------------------------------------------------------------
H.CLASH_SECONDS = 10

-- The key a hotkey row holds for sure (saved by the player, or a value the mod set for a row it owns), or nil while it falls to its default.
function H:_set_key(rec, row)
  local v
  if R.stored(row) then v = self.settings:get(rec.id, row.id)
  else
    v = rec.spec.values[row.id]
    if v == nil then return nil end
  end
  if v ~= nil then
    local ok, clean = R.check(row, v)
    if ok then return clean end
  end
  return nil
end

-- {unbound = {modId = {rowId = true}}, list = {{key, keeper, loser, row}}}, cached until a spec or a key changes.
function H:_clashes()
  if self.clashCache then return self.clashCache end
  local out = { unbound = {}, list = {} }
  local held, waiting = {}, {}
  for _, id in ipairs(self.order) do
    local rec = self.recs[id]
    for _, row in ipairs(rec and rec.spec and rec.spec.rows or {}) do
      if row.type == "hotkey" then
        local key = self:_set_key(rec, row)
        if key then
          if not held[key] then held[key] = rec end
        elseif Hotkeys.allowed(row.default) then
          waiting[#waiting + 1] = { rec = rec, row = row, key = row.default }
        end
      end
    end
  end
  for _, w in ipairs(waiting) do
    local keeper = held[w.key]
    if keeper == nil then held[w.key] = w.rec
    elseif keeper ~= w.rec and R.stored(w.row) then   -- a row the mod owns is never unbound
      out.unbound[w.rec.id] = out.unbound[w.rec.id] or {}
      out.unbound[w.rec.id][w.row.id] = true
      out.list[#out.list + 1] = { key = w.key, keeper = keeper, loser = w.rec, row = w.row }
    end
  end
  self.clashCache = out
  return out
end

-- Tells each mod which of its hotkey rows are unbound now (only when the list changed).
function H:_sync_unbound(rec)
  local ids = {}
  for id in pairs(self:_clashes().unbound[rec.id] or {}) do ids[#ids + 1] = id end
  table.sort(ids)
  local text = table.concat(ids, ",")
  if text ~= (rec.sentUnbound or "") then
    rec.sentUnbound = text
    rec.out.push({ op = "unbound", ids = text })
  end
end

-- One line on the screen and one log line for each clash, once per session. Lines wait while a window is open.
function H:_clash_notices()
  for _, cl in ipairs(self:_clashes().list) do
    local id = cl.loser.id .. ":" .. cl.row.id .. ":" .. cl.key
    if not self.clashSeen[id] then
      self.clashSeen[id] = true
      self.clashQueue[#self.clashQueue + 1] = { keeper = cl.keeper, loser = cl.loser, key = cl.key, tries = 0 }
      self:_log("WARN", cl.keeper.id .. " and " .. cl.loser.id .. " both wanted " .. cl.key .. ", it stays with " .. cl.keeper.id
        .. ", the key of " .. cl.loser.id .. " is unset until the player picks one")
    end
  end
  local q = self.clashQueue[1]
  if not q or self.notice:isShowing() or self.menu:isOpen() or self.card:isOpen() or self.ctx.now < (self.clashRetryAt or 0) then return end
  local text = Strings.t("hotkey.clash", { first = self:title(q.keeper), second = self:title(q.loser), key = Hotkeys.label(q.key) })
  if self.notice:show(text, H.CLASH_SECONDS) then
    table.remove(self.clashQueue, 1)
  else
    q.tries = q.tries + 1
    self.clashRetryAt = self.ctx.now + 3                  -- no world yet, try again in a moment
    if q.tries >= 5 then table.remove(self.clashQueue, 1) end
  end
end

function H:value(rec, row)
  if not rec or not row or not R.VALUED[row.type] then return nil end
  if row.type == "hotkey" and rec.id ~= H.MENU then
    local list = self:_clashes().unbound[rec.id]
    if list and list[row.id] then return nil end
  end
  local v
  if rec.id == H.MENU then
    v = self.settings:menu(row.id == "menuKey" and "menuKey" or "accent")
  elseif R.stored(row) then
    v = self.settings:get(rec.id, row.id)
  else
    v = rec.spec and rec.spec.values[row.id]
  end
  if v ~= nil then
    local ok, clean = R.check(row, v)
    if ok then return clean end
  end
  -- A choice the mod shows its own words for while no value of the list is picked ("Pick a voice"): no default then.
  if row.type == "choice" and row.display ~= nil and not R.stored(row) then return nil end
  return R.default(row)
end

-- Whether a row shows now: hidden rows, rows under a parent whose value does not match (one level, a hidden parent
-- hides its rows too).
function H:_shown(rec, row, byId, depth)
  if row.hidden == true then return false end
  if row.parent == nil then return true end
  local parent = byId[row.parent]
  if not parent or (depth or 0) > 4 then return true end
  if not self:_shown(rec, parent, byId, (depth or 0) + 1) then return false end
  local v = self:value(rec, parent)
  if row.parent_not ~= nil then return v ~= row.parent_not end
  if row.parent_value ~= nil then return v == row.parent_value end
  return v == true or (v ~= nil and v ~= false and v ~= "" and parent.type ~= "switch")
end

function H:_live_recs()
  local list = {}
  for _, id in ipairs(self.order) do
    local rec = self.recs[id]
    if rec.spec or rec.problem then list[#list + 1] = rec end
  end
  table.sort(list, function(a, b) return self:title(a):lower() < self:title(b):lower() end)
  return list
end

function H:view_rows(view)
  if view.kind == "home" then
    local rows = {}
    for _, rec in ipairs(self:_live_recs()) do
      local row = { type = "link", id = rec.id, label = self:title(rec) }
      if rec.problem then
        row.statusText, row.statusTone = Strings.t(rec.problemKind == "newer" and "home.newer" or "home.problem"), "bad"
        row.problem = self:title(rec) .. ": " .. tostring(rec.problem)
      elseif rec.dup then
        row.statusText, row.statusTone = Strings.t("home.dup"), "bad"
      elseif self:_stale(rec) then
        row.statusText, row.statusTone = Strings.t("home.notAnswering"), "warn"
      elseif rec.spec.status then
        row.statusText = self:t(rec, rec.spec.status.text or rec.spec.status.tag)
        if #row.statusText > 60 then row.statusText = self:t(rec, rec.spec.status.tag or rec.spec.status.text) end
        row.statusTone = rec.spec.status.tone
      end
      rows[#rows + 1] = row
    end
    if #rows == 0 then rows[#rows + 1] = { type = "info", id = "_empty", label = Strings.t("home.empty"), text = "" } end
    rows[#rows + 1] = { type = "link", id = H.MENU, label = Strings.t("menu.page") }
    return rows
  end
  local rec = view.rec
  if not (rec and rec.spec) then return {} end
  local byId = {}
  for _, r in ipairs(rec.spec.rows) do byId[r.id] = r end
  local rows = {}
  -- Two copies of this mod are installed: the player sees it at the top of the page.
  if rec.dup then rows[1] = { type = "info", id = "_dup", label = Strings.t("home.dup"), text = Strings.t("page.dup") } end
  for _, r in ipairs(rec.spec.rows) do
    if self:_shown(rec, r, byId) then
      if r.newer then r = { type = "info", id = r.id, label = r.label, text = Strings.t("row.newer") } end
      if r.type == "info" and r.text ~= nil then r = self:_short_info(rec, r) end
      rows[#rows + 1] = r
    end
  end
  if view.direct then
    rows[#rows + 1] = { type = "header", id = "_msm", label = Strings.t("menu.name") }
    rows[#rows + 1] = { type = "link", id = H.MENU, label = Strings.t("menu.page") }
  end
  return rows
end

function H:view_title(view)
  if view.kind == "home" then return Strings.t("home.title") end
  return self:title(view.rec)
end

function H:accent(rec)
  if not rec or rec.synthetic or not rec.spec then return Look.DEFAULT_ACCENT end
  if self.settings:menu("accent") == "one" then return Look.DEFAULT_ACCENT end
  return rec.spec.accent or Look.DEFAULT_ACCENT
end

function H:secret_state(rec, id) local t = rec and rec.spec and rec.spec.secrets return type(t) == "table" and type(t[id]) == "table" and t[id] or nil end
function H:row_status(rec, id) local t = rec and rec.spec and rec.spec.rowStatus return type(t) == "table" and type(t[id]) == "table" and t[id] or nil end
function H:page_status(rec)
  if not rec or rec.synthetic or not rec.spec then return nil end
  if self:_stale(rec) then return { tone = "warn", text = Strings.t("home.notAnswering") } end
  return rec.spec.status
end

function H:_send(rec, item)
  if rec and not rec.synthetic then rec.out.push(item) end
end

-- A change from the menu: checked, saved (or kept for the mod), and sent to the mod.
function H:change(rec, row, v)
  if not rec or not row then return false end
  local ok, clean = R.check(row, v)
  if not ok then return false, "value.refused" end
  if row.type == "hotkey" then
    local why, vars = self:conflict(rec, row, clean)
    if why then return false, why, vars end
  end
  if rec.id == H.MENU then
    if row.id == "menuKey" then
      self.settings:setMenu("menuKey", clean)
      self.input:setChord(clean)
      self.store.set(P.name("host", "menuKey"), clean)
    elseif row.id == "accent" then
      self.settings:setMenu("accent", clean)
    end
    self.menu:refresh(rec)
    return true
  end
  local old = self:value(rec, row)
  if R.stored(row) then self.settings:set(rec.id, row.id, clean)
  elseif rec.spec then rec.spec.values[row.id] = clean end
  if row.type == "hotkey" then self.clashCache = nil end
  local item = { op = "change", id = row.id, value = clean, old = old }
  self:_send(rec, item)
  if not R.stored(row) and rec.spec then
    rec.pending = rec.pending or {}
    rec.pending[row.id] = { value = clean, item = item }
  end
  self:_log("INFO", rec.id .. ": " .. row.id .. " changed")
  self.menu:refresh(rec)
  return true
end

function H:button(rec, row) self:_send(rec, { op = "button", id = row.id }) return true end

-- A secret from the entry page: handed to the mod once. Never logged.
function H:secret(rec, row, text)
  if not (rec and rec.spec) then return false end
  -- A mod that does not answer would never read it or ack it: the secret would sit in a shared variable every mod can
  -- read for the rest of the session. It is not handed over.
  if self:_stale(rec) then
    self:_log("WARN", rec.id .. ": a secret for " .. row.id .. " was not handed over, the mod is not answering")
    self.menu:flash(Strings.t("home.notAnswering"), 5)
    return false
  end
  self:_send(rec, { op = "secret", id = row.id, text = text })
  text = nil
  self:_log("INFO", rec.id .. ": a secret for " .. row.id .. " was handed over")
  return true
end

function H:remove(rec, row) self:_send(rec, { op = "remove", id = row.id }) return true end

function H:card_result(rec, cardId, button, text, reason)
  self:_send(rec, { op = "card", card = cardId, button = button, text = text, reason = reason })
  text = nil
end

-- Why a key cannot go on a hotkey row (a strings id and its words), or nil when it can.
function H:conflict(rec, row, key)
  if not Hotkeys.allowed(key) then return "hotkey.notAllowed" end
  local chordMod, chordKey = Hotkeys.parse_chord(self.input.chord)
  if row.menuBase == false and key == chordKey then
    return "hotkey.menuBase", { key = Hotkeys.label(key), chord = Hotkeys.chord_label(self.input.chord) }
  end
  for _, other in pairs(self.recs) do
    if other.spec then
      for _, r in ipairs(other.spec.rows) do
        if r.type == "hotkey" and not (other == rec and r.id == row.id) and self:value(other, r) == key then
          return "hotkey.taken", { key = Hotkeys.label(key), action = self:t(other, r.label), mod = self:title(other) }
        end
      end
    end
  end
  return nil
end

------------------------------------------------------------------------------------------------------------------------
-- Views
------------------------------------------------------------------------------------------------------------------------
function H:_home_view() return { kind = "home", title = Strings.t("home.title") } end

function H:_page_view(rec, back, direct)
  return { kind = "page", rec = rec, title = self:title(rec), back = back, direct = direct,
    crumb = back and (Menu.caps(Strings.t("home.title")) .. "  >  " .. Menu.caps(self:title(rec))) or nil }
end

function H:follow(view, row)
  if row.id == H.MENU then
    return self.menu:show({ kind = "page", rec = self:_menu_rec(), title = Strings.t("menu.page"), back = view,
      crumb = Menu.caps(view.title or "") .. "  >  " .. Menu.caps(Strings.t("menu.page")) })
  end
  local rec = self.recs[row.id]
  if not rec then return false end
  if rec.problem then self.menu:flash(row.problem or rec.problem, 5) return true end
  return self.menu:show(self:_page_view(rec, view), rec.spec and rec.spec.openRow)
end

function H:go_back(view)
  local back = view.back
  if not back then return self.menu:close("escape") end
  back.title = self:view_title(back)
  return self.menu:show(back, view.rec and view.rec.id or nil)
end

function H:enter_view(view)
  local rec = view.rec
  if rec and not rec.synthetic then
    self:_send(rec, { op = "open" })
    self.settings:setMenu("last", rec.id)
  end
end

function H:leave_view(view, reason)
  local rec = view.rec
  if rec and not rec.synthetic then self:_send(rec, { op = "close", reason = tostring(reason) }) end
end

-- The menu key: home when several mods have a page, a mod's page directly when it is the only one.
function H:openMenu(rec, rowId)
  local live = self:_live_recs()
  -- A page the host refused keeps its last good spec only for the other pages' sake: it is never shown, the home list
  -- shows it with its problem instead.
  if rec and rec.problem then rec = nil end
  if #live == 1 and live[1].problem then return self.menu:open(self:_home_view(), live[1].id) end
  if rec then
    local back = (#live > 1) and self:_home_view() or nil
    return self.menu:open(self:_page_view(rec, back, back == nil), rowId or (rec.spec and rec.spec.openRow))
  end
  if #live == 1 and live[1].spec then
    return self.menu:open(self:_page_view(live[1], nil, true), live[1].spec.openRow)
  end
  return self.menu:open(self:_home_view(), self.settings:menu("last"))
end

function H:menuKey()
  if self.card:isOpen() then self.card:close("menu key") end
  if self.menu:isOpen() then return self.menu:close("toggle") end
  local owner = self.store.str(P.name("input", "owner")) or ""
  local beat = self.store.num(P.name("input", "beat"))
  if owner ~= "" and beat and math.abs(self:now() - beat) < P.FRESH_SECONDS then
    local mod = owner:match("^([^:]+)")
    local rec = mod and self.recs[mod]
    if rec then
      self:_send(rec, { op = "yield" })
      self.pendingOpen = self.ctx.now
      self:_log("INFO", "menu key while " .. owner .. " holds the input: asked it to close")
      return true
    end
  end
  return self:openMenu()
end

------------------------------------------------------------------------------------------------------------------------
-- Keys
------------------------------------------------------------------------------------------------------------------------
function H:_handle(action, seq)
  if not self.active then return end
  local menu, card = self.menu, self.card
  local field = (menu.field:isOpen() and menu.field) or (card.field:isOpen() and card.field) or nil
  if card:isOpen() and not field and action ~= "menu" and not card:accepts(seq) then
    card:ignored(action)
    return
  end
  local keyName = type(action) == "string" and action:match("^key:(.+)$")
  if keyName == "DEL" and field and not menu:isCapturing() then return field:remove() end
  if keyName then
    if menu:isCapturing() then return menu:captureKey(keyName) end
    return
  end
  if action == "click" then
    if menu:isOpen() then return menu:click() end
    if card:isOpen() then return card:click() end
    return
  end
  if menu:isCapturing() then
    if action == "escape" then return menu:cancelCapture() end
    if action == "menu" then return menu:close("toggle") end
    return
  end
  if field then
    if action == "enter" then return field:enter() end
    if action == "escape" then return field:escape() end
    if action == "paste" then return field:paste() end
    if action == "menu" then return self:menuKey() end
    return
  end
  if action == "menu" then return self:menuKey() end
  if card:isOpen() then
    if action == "enter" then return card:enter() end
    if action == "escape" then return card:escape() end
    if action == "left" or action == "up" then return card:left() end
    if action == "right" or action == "down" then return card:right() end
    return
  end
  if menu:isOpen() then
    if action == "enter" then return menu:enter() end
    if action == "escape" then return menu:escape() end
    if action == "up" then return menu:up() end
    if action == "down" then return menu:down() end
    if action == "left" then return menu:left() end
    if action == "right" then return menu:right() end
  end
end

-- For the tests and the dev tools: a press, as the binds queue it ("menu", "enter", "escape", "up", "key:F9", ...).
function H:press(action)
  if action == "menu" then action = "chord:" .. self.input.chord end
  self.input:push(action)
end

------------------------------------------------------------------------------------------------------------------------
-- Calls from the mods
------------------------------------------------------------------------------------------------------------------------
function H:_op(rec, it)
  local op = it.op
  if op == "set" then
    local row
    for _, r in ipairs(rec.spec and rec.spec.rows or {}) do if r.id == it.id then row = r end end
    if row and R.stored(row) then
      local ok, clean = R.check(row, it.value)
      if ok then
        self.settings:set(rec.id, row.id, clean) rec.refreshDue = true   -- one refresh after this tick's calls
        if row.type == "hotkey" then self.clashCache = nil end
      else self:_log("WARN", rec.id .. ": set " .. tostring(it.id) .. " refused (" .. tostring(clean) .. ")") end
    end
  elseif op == "flash" then
    if self.menu:isOpen() and self.menu.view and self.menu.view.rec == rec then self.menu:flash(self:t(rec, it.text), tonumber(it.seconds)) end
  elseif op == "notice" then
    if self.ctx.now - rec.noticeAt < H.NOTICE_EVERY then
      self:_log("INFO", rec.id .. ": a notice was dropped (one a second)")
    else
      rec.noticeAt = self.ctx.now
      self.notice:show(self:t(rec, it.text), tonumber(it.seconds))
    end
  elseif op == "open" or op == "openSecret" then
    if rec.spec then
      local view = self.menu.view
      if not (self.menu:isOpen() and view and view.rec == rec) then self:openMenu(rec, it.row or it.id) end
      if op == "openSecret" then self.menu:openEntry(it.id) end
    end
  elseif op == "close" then
    if self.menu:isOpen() and self.menu.view and self.menu.view.rec == rec then self.menu:close("closed by " .. rec.id) end
  elseif op == "card" then
    if type(it.card) == "table" then
      -- A card that never shows: its mod hears it like any card that went for another reason.
      local notShown
      if self.pendingOpen then
        self:_log("INFO", rec.id .. ": card " .. tostring(it.card.id) .. " not shown, the menu is opening")
        notShown = "menu opening"
      else
        local ok, why = self.card:open(rec, it.card)
        if not ok then self:_log("WARN", rec.id .. ": card not shown (" .. tostring(why) .. ")") notShown = "not shown" end
      end
      if notShown and type(it.card.id) == "string" then self:card_result(rec, it.card.id, nil, nil, notShown) end
    end
  elseif op == "closeCard" then
    if self.card:isOpen() and self.card.rec == rec and (it.id == nil or self.card.spec.id == it.id) then self.card:close("closed by " .. rec.id) end
  elseif op == "secretRemoved" then
    self.menu:secretRemoved(rec, it.id)
  elseif op == "secretResult" then
    self.menu:secretAnswered(rec, it.id)
    if not it.ok and it.why ~= nil then
      local text = self:t(rec, it.why)
      if not self.menu:flash(text, 6) then self.notice:show(text) end
    end
  end
end

function H:_read_mod(rec)
  local _, left, dropped = rec.inbox.read(function(it)
    local ok, err = pcall(self._op, self, rec, it)
    if not ok then self:_log("ERROR", rec.id .. " " .. tostring(it.op) .. ": " .. tostring(err)) end
  end, H.CALLS_PER_TICK, H.CALLS_WAITING)
  if left > 0 and not rec.waitLogged then
    rec.waitLogged = true
    self:_log("INFO", rec.id .. ": more than " .. H.CALLS_PER_TICK .. " calls in one tick, the rest follow at the next ticks")
  end
  if dropped > 0 and not rec.dropLogged then
    rec.dropLogged = true
    self:_log("WARN", rec.id .. ": more than " .. H.CALLS_WAITING .. " calls waiting, " .. dropped .. " dropped")
  end
end

------------------------------------------------------------------------------------------------------------------------
-- Tick
------------------------------------------------------------------------------------------------------------------------
function H:closeAll(reason)
  pcall(self.card._force_close, self.card, reason)
  pcall(self.menu._force_close, self.menu, reason)
  pcall(Hold.release_all)
  self.pendingOpen = nil
  return true
end

function H:tick(dt)
  self.ctx.now = self.ctx.now + (tonumber(dt) or 0.1)
  self.tickN = self.tickN + 1
  if not self:_elect() then return false end
  local ok, err = pcall(self._tick, self)
  if not ok then
    self:_log("ERROR", "tick: " .. tostring(err))
    self:closeAll("tick error")
  end
  return true
end

function H:_tick()
  local s, now = self.store, self:now()
  Layout.tick()
  s.set(P.name("host", "beat"), now)
  if self.recoverPending then
    local okR, done = pcall(self._recover, self)
    if not okR or done then self.recoverPending = false end
  end
  if self.localeMode == "auto" and (self.tickN % H.LOCALE_EVERY == 1) then
    local culture = U.game_culture()
    if culture then
      local before = Strings.locale()
      local now2 = Strings.set_locale(culture)
      if now2 ~= before then
        s.set(P.name("host", "locale"), now2)
        if self.menu:isOpen() and self.menu.view then
          self.menu.view.title = self:view_title(self.menu.view)
          pcall(self.menu._rebuild, self.menu)
        end
      end
    end
  end
  for _, id in ipairs(P.mods(s)) do
    local rec = self:_rec(id)
    self:_release_pending(rec)
    if self:_load_spec(rec) then rec.refreshDue = true end
    if not rec.dup and (self.store.str(P.name("dup", id)) or "") ~= "" then
      rec.dup = true
      rec.refreshDue = true
      self:_log("WARN", id .. ": a second copy of this mod tried to register and was refused, two copies are installed")
    end
    if not rec.sentValues and rec.spec then
      rec.sentValues = true
      local vals = {}
      for _, r in ipairs(rec.spec.rows) do
        if R.stored(r) then local v = self.settings:get(id, r.id) if v ~= nil then vals[r.id] = v end end
      end
      if next(vals) then rec.out.push({ op = "values", values = vals }) end
    end
    self:_read_mod(rec)
    -- A new spec and the mod's set calls of this tick: the open card is refreshed once, not once per call.
    if rec.refreshDue then rec.refreshDue = nil self.menu:refresh(rec) end
  end
  -- Every spec is read now: which hotkey rows lost a default key to a mod registered before them.
  for _, id in ipairs(self.order) do
    local rec = self.recs[id]
    if rec.spec then self:_sync_unbound(rec) end
  end
  self:_clash_notices()
  self.input:drain()
  if self.pendingOpen then
    local owner = s.str(P.name("input", "owner")) or ""
    if owner == "" or self.ctx.now - self.pendingOpen >= H.YIELD_WAIT then
      self.pendingOpen = nil
      self:openMenu()
    end
  end
  self.menu:tick(self.ctx.now)
  self.card:tick(self.ctx.now)
  self.notice:tick(self.ctx.now)
  self.settings:flush()
  for _, rec in pairs(self.recs) do rec.out.flush() end
  local open = self.menu:isOpen() or self.card:isOpen()
  s.set(P.name("host", "open"), open and 1 or 0)
  s.set(P.name("host", "page"), (self.menu:isOpen() and self.menu.view and self.menu.view.rec and self.menu.view.rec.id) or "")
  s.set(P.name("host", "card"), (self.card:isOpen() and self.card.rec and self.card.rec.id) or "")
end

function H:cursorTick()
  for _, w in ipairs({ self.menu, self.card }) do
    local cur = w.isOpenFlag and w.parts and w.parts.cursor or nil
    if cur and cur.shown then pcall(cur.follow, cur) end
  end
end

function H:onMapChange()
  self:closeAll("map change")
end

return H
