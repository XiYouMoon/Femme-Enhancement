-- ModSettingsMenu.protocol: how the host and every client talk across UE4SS Lua states. Mods never use this file.
--
-- UE4SS gives every Lua mod its own Lua state. The only bridge between them is ModRef:SetSharedVariable(name, value)
-- and ModRef:GetSharedVariable(name), and the UE4SS v4.0.0 DLL refuses tables, functions, threads and userdata other
-- than a UObject. So everything here is a string (JSON) or a number. All reads and writes run on the game thread, one
-- callback at a time, so a read, change and write of one variable is never interleaved with another mod's.
--
-- Names (all start with "MSM."):
--   MSM.host.api, .version, .id     the running host: protocol, release, a per load id (host election)
--   MSM.host.beat                   the host's clock each tick (fresh: under 2 s old)
--   MSM.host.locale                 the locale the menu shows now ("ja")
--   MSM.host.open                   1 while the menu or a card is open, else 0
--   MSM.host.menuKey                the menu chord now ("CONTROL+F10")
--   MSM.mods                        comma list of mod ids, each client appends its own once
--   MSM.page.<mod>, .rev            the page spec as JSON, and a number bumped on every change
--   MSM.toHost.<mod>, .ack          calls from the mod: {"s": session, "items": [{n, op, ...}]}, the host's "session:n" ack
--   MSM.toMod.<mod>, .ack           the same the other way: changes, buttons, secrets, cards, open, close, locale, yield, unbound hotkey rows
--   MSM.mod.<mod>.beat              the mod's clock each tick ("This mod is not answering" after 5 s)
--   MSM.claim.<mod>, .at            which copy of the mod (its script path) registered the id, and when
--   MSM.dup.<mod>                   set when a second copy tried to register the id (the host shows it)
--   MSM.input.owner, .beat          "<mod>:<reason>" while a mod's own window holds the game's input, "" when free
--
-- A mailbox writer keeps its items until the reader's ack names them, then drops them at its next write. A secret thus
-- leaves the variable at the host's next write after the mod read it. Sessions: each writer load has its own session
-- id, so a reader that sees a new session starts counting again (a writer that came back after a restart).
local json = require("ModSettingsMenu.json")

local P = { API = 1, VERSION = "1.0.3", PREFIX = "MSM." }
P.json = json

P.FRESH_SECONDS = 2        -- a host beat younger than this is a running host
P.MOD_STALE_SECONDS = 5    -- a mod beat older than this: "This mod is not answering"

P.ID = "^[a-z0-9_%-]+$"
P.ROW_ID = "^[%w_%.%-]+$"

-- The one file the host saves (msm.store) and every client reads once at register.
function P.settings_path()
  local over = rawget(_G, "MSM_SETTINGS_PATH")
  if type(over) == "string" and over ~= "" then return over end
  return (os.getenv("LOCALAPPDATA") or ".") .. "\\ModSettingsMenu-settings.json"
end

function P.name(...)
  return P.PREFIX .. table.concat({ ... }, ".")
end

------------------------------------------------------------------------------------------------------------------------
-- The shared store: ModRef's shared variables, or a stand in (no ModRef: an older UE4SS or the offline tests).
------------------------------------------------------------------------------------------------------------------------
local fallback = {}
local warned = false

-- The ModRef to use: the given one (tests), else the global UE4SS sets in every mod.
function P.store(modRef, log)
  local ref = modRef or ModRef   -- the global UE4SS sets in every mod (a plain global lookup: the mod's own state)
  local s = {}
  function s.get(name)
    if ref then
      local ok, v = pcall(function() return ref:GetSharedVariable(name) end)
      if ok then return v end
      return nil
    end
    return fallback[name]
  end
  function s.set(name, value)
    if ref then
      local ok, err = pcall(function() ref:SetSharedVariable(name, value) end)
      if not ok and log then pcall(log, "WARN", "shared variable " .. name .. " not set: " .. tostring(err)) end
      return ok
    end
    if not warned and log then
      warned = true
      pcall(log, "WARN", "no ModRef: shared variables stay inside this mod")
    end
    fallback[name] = value
    return true
  end
  function s.str(name)
    local v = s.get(name)
    if type(v) == "string" then return v end
    return nil
  end
  function s.num(name)
    local v = s.get(name)
    if type(v) == "number" then return v end
    if type(v) == "string" then return tonumber(v) end
    return nil
  end
  s.ref = ref
  return s
end

function P.encode(v)
  local ok, s = pcall(json.encode, v)
  if ok then return s end
  return nil, s
end

function P.decode(s)
  if type(s) ~= "string" or s == "" then return nil, "empty" end
  local ok, v, err = pcall(json.decode, s)
  if not ok then return nil, v end
  if v == nil then return nil, err or "bad json" end
  return v
end

-- A session id for this load: unique enough across loads (a table address and the clock).
local sessionSeq = 0
function P.session()
  sessionSeq = sessionSeq + 1
  local addr = (tostring({}):match("(%x+)$") or "0"):sub(-6)
  return string.format("%s%x%x", addr, os.time() % 0xfffff, sessionSeq)
end

------------------------------------------------------------------------------------------------------------------------
-- Mailboxes
------------------------------------------------------------------------------------------------------------------------
-- The writing end: items with rising n, kept until acked.
function P.outbox(store, name)
  local o = { store = store, name = name, session = P.session(), n = 0, items = {}, dirty = false }
  function o.push(item)
    o.n = o.n + 1
    item.n = o.n
    o.items[#o.items + 1] = item
    o.dirty = true
    return o.n
  end
  -- Drops what the reader acked, writes the rest (only when something changed). Returns the count left.
  function o.flush()
    local ack = store.str(name .. ".ack")
    if ack then
      local s, n = ack:match("^(%w+):(%d+)$")
      n = tonumber(n)
      if s == o.session and n then
        local keep = {}
        for _, it in ipairs(o.items) do if it.n > n then keep[#keep + 1] = it end end
        if #keep ~= #o.items then o.items = keep o.dirty = true end
      end
    end
    if o.dirty then
      if #o.items == 0 then
        store.set(name, "")
      else
        local text = P.encode({ s = o.session, items = o.items })
        if text then store.set(name, text) end
      end
      o.dirty = false
    end
    return #o.items
  end
  return o
end

-- The reading end: hands each new item to handle(item) once, then writes the ack. max (optional): at most this many
-- items per read, the rest stay unacked and come at the next reads. dropOver (optional, with max): when more than this
-- many are left, they are acked unhandled (a mod that floods). Returns handled, left, dropped.
function P.inbox(store, name)
  local r = { store = store, name = name, session = nil, last = 0, raw = nil }
  function r.read(handle, max, dropOver)
    local text = store.str(name)
    if text == nil or text == "" then return 0, 0, 0 end
    if text == r.raw then return 0, 0, 0 end      -- nothing new since the last read
    r.raw = text
    local box = P.decode(text)
    if type(box) ~= "table" or type(box.items) ~= "table" or type(box.s) ~= "string" then return 0, 0, 0 end
    if box.s ~= r.session then r.session, r.last = box.s, 0 end
    local count, left, top = 0, 0, r.last
    for _, it in ipairs(box.items) do
      if type(it) == "table" and type(it.n) == "number" and it.n > r.last then
        if max and count >= max then
          left = left + 1
          if it.n > top then top = it.n end
        else
          r.last = it.n
          count = count + 1
          handle(it)
        end
      end
    end
    local dropped = 0
    if left > 0 and dropOver and left > dropOver then
      dropped, left, r.last = left, 0, top
    end
    if left > 0 then r.raw = nil end         -- read the same text again next time, from the first item left
    if count > 0 or dropped > 0 then store.set(name .. ".ack", r.session .. ":" .. r.last) end
    return count, left, dropped
  end
  return r
end

-- Appends id to the comma list in MSM.mods (once).
function P.add_mod(store, id)
  local list = store.str(P.name("mods")) or ""
  for m in list:gmatch("[^,]+") do if m == id then return end end
  store.set(P.name("mods"), list == "" and id or (list .. "," .. id))
end

function P.mods(store)
  local out, seen = {}, {}
  for m in (store.str(P.name("mods")) or ""):gmatch("[^,]+") do
    if m:match(P.ID) and not seen[m] then seen[m] = true out[#out + 1] = m end
  end
  return out
end

-- "1.2.0" >= "1.1"? Missing parts count as 0.
function P.version_at_least(have, want)
  local function parts(v)
    local t = {}
    for n in tostring(v or ""):gmatch("%d+") do t[#t + 1] = tonumber(n) end
    return t
  end
  local a, b = parts(have), parts(want)
  for i = 1, math.max(#a, #b) do
    local x, y = a[i] or 0, b[i] or 0
    if x ~= y then return x > y end
  end
  return true
end

return P
