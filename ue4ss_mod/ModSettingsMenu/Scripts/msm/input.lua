-- msm.input: the host's key binds and its press queue.
--
-- Presses are queued by the UE4SS key binds and handled at the start of the next host tick, so every UE call runs on the
-- game thread inside the host's loop. Each press gets a number (a card acts only on a press made after it showed).
-- UE4SS cannot remove a bind, so each key is bound once per Lua state and its handler asks at press time what it means.
-- The menu chord (Ctrl+F10) also fires a plain F10 bind: in one batch the chord wins and the plain press is dropped.
local Hotkeys = require("ModSettingsMenu.ui.hotkeys")

local I = {}
I.__index = I

function I.new(o)
  local self = setmetatable({ log = o.log or function() end, handle = o.handle, queue = {}, seq = 0, bound = false,
    binds = {}, chord = Hotkeys.MENU_DEFAULT }, I)
  return self
end

function I:push(action)
  self.seq = self.seq + 1
  self.queue[#self.queue + 1] = { a = action, seq = self.seq }
end

function I:pressSeq() return self.seq end

function I:_bind(keyName, mods, action)
  local RegisterKeyBind, Key, ModifierKey = rawget(_G, "RegisterKeyBind"), rawget(_G, "Key"), rawget(_G, "ModifierKey")
  if not (RegisterKeyBind and type(Key) == "table") then return false end
  local k = Key[keyName]
  if k == nil then self.log("WARN", "no key " .. tostring(keyName)) return false end
  local cb = function() self:push(action) end
  local ok, err
  if mods and #mods > 0 and type(ModifierKey) == "table" then
    local m = {}
    for _, name in ipairs(mods) do if ModifierKey[name] ~= nil then m[#m + 1] = ModifierKey[name] end end
    ok, err = pcall(RegisterKeyBind, k, m, cb)
  else
    ok, err = pcall(RegisterKeyBind, k, cb)
  end
  if not ok then self.log("WARN", "key bind " .. keyName .. " failed: " .. tostring(err)) end
  return ok
end

-- A plain bind for a key the menu offers for hotkey rows (once per state).
function I:bindPlain(name)
  if not self.bound or self.binds[name] or not Hotkeys.allowed(name) then return end
  if self:_bind(name, nil, "key:" .. name) then self.binds[name] = true end
end

-- Waiting for a new hotkey: every key the menu offers gets its plain bind (the first time only).
function I:bindAllPlain()
  for _, name in ipairs(Hotkeys.KEYS) do self:bindPlain(name) end
end

-- The menu chord: bound the first time it is picked, its handler checks it is still the menu key.
function I:setChord(chord)
  local mod, key = Hotkeys.parse_chord(chord)
  if not mod then return false end
  self.chord = chord
  if self.bound and not self.binds["chord:" .. chord] then
    if self:_bind(key, { mod }, "chord:" .. chord) then self.binds["chord:" .. chord] = true end
  end
  return true
end

function I:bindKeys()
  if self.bound then return true end
  local RegisterKeyBind, Key = rawget(_G, "RegisterKeyBind"), rawget(_G, "Key")
  if not (RegisterKeyBind and type(Key) == "table") then
    self.log("WARN", "RegisterKeyBind or Key missing: no menu keys")
    return false
  end
  self.bound = true
  self:setChord(self.chord)
  self:_bind("RETURN", nil, "enter")
  self:_bind("ESCAPE", nil, "escape")
  self:_bind("UP_ARROW", nil, "up")
  self:_bind("DOWN_ARROW", nil, "down")
  self:_bind("LEFT_ARROW", nil, "left")
  self:_bind("RIGHT_ARROW", nil, "right")
  -- Ctrl+V: Slate's own paste does not reach our fields in this game (live round 8). Only an open field uses it.
  self:_bind("V", { "CONTROL" }, "paste")
  -- Delete: Remove on a secret's entry page (live round 14). Also a hotkey key, so it shares the one plain bind.
  self:bindPlain("DEL")
  -- The left mouse button: a quick click the 100 ms button poll would miss still acts.
  if Key.LEFT_MOUSE_BUTTON ~= nil then self:_bind("LEFT_MOUSE_BUTTON", nil, "click") end
  return true
end

-- Hands every queued press to handle(action, seq). The menu chord wins over the plain press of its own key.
function I:drain()
  if #self.queue == 0 then return end
  local batch = self.queue
  self.queue = {}
  local menu = false
  for _, e in ipairs(batch) do
    if e.a == "chord:" .. self.chord then menu = true end
  end
  local _, chordKey = Hotkeys.parse_chord(self.chord)
  for _, e in ipairs(batch) do
    local a = e.a
    local chordName = type(a) == "string" and a:match("^chord:(.+)$")
    if chordName then
      if chordName == self.chord then a = "menu" else a = nil end   -- an old menu key does nothing now
    end
    if a and not (menu and a == "key:" .. tostring(chordKey)) then
      local ok, err = pcall(self.handle, a, e.seq)
      if not ok then self.log("ERROR", "key " .. tostring(a) .. ": " .. tostring(err)) end
    end
  end
end

return I
