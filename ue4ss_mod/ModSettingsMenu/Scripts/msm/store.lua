-- msm.store: the one file the menu saves, %LOCALAPPDATA%\ModSettingsMenu-settings.json.
--
--   {"version": 1, "menu": {"menuKey": "CONTROL+F10", "accent": "own", "last": "happy-hour"},
--    "mods": {"happy-hour": {"enabled": false, "speed": 120}}}
--
-- Only values a player changed are in it (a value equal to its default is still kept once changed). Keys the menu does
-- not know are kept, so a file other code wrote is safe. The host is the only writer: through a temporary file and a
-- rename, with retries on the next ticks when Windows refuses (a reader may have the file open). The client library
-- reads it once when a mod registers. Pure Lua: no folder is ever created, so the file sits in Local AppData itself
-- (a mod manager's virtual folder or a reinstall never touches it there).
local P = require("ModSettingsMenu.protocol")

local Store = {}
Store.__index = Store

function Store.new(o)
  o = o or {}
  local self = setmetatable({ path = o.path or P.settings_path(), log = o.log or function() end, data = nil, dirty = false,
    failures = 0 }, Store)
  self:load()
  return self
end

function Store:load()
  self.data = { version = 1, menu = {}, mods = {} }
  local f = io.open(self.path, "rb")
  if not f then return false end
  local text = f:read("a")
  f:close()
  local data = P.decode(text)
  if type(data) ~= "table" then
    self.log("WARN", "settings file unreadable, the menu starts from defaults (the old file is kept as .bad)")
    pcall(os.rename, self.path, self.path .. ".bad")
    return false
  end
  if type(data.menu) ~= "table" then data.menu = {} end
  if type(data.mods) ~= "table" then data.mods = {} end
  data.version = 1
  self.data = data
  return true
end

function Store:menu(key) return self.data.menu[key] end
function Store:setMenu(key, value)
  if self.data.menu[key] == value then return end
  self.data.menu[key] = value
  self.dirty = true
end

function Store:values(mod)
  local v = self.data.mods[mod]
  if type(v) ~= "table" then v = {} self.data.mods[mod] = v end
  return v
end

function Store:get(mod, id)
  local v = self.data.mods[mod]
  if type(v) ~= "table" then return nil end
  return v[id]
end

function Store:set(mod, id, value)
  local v = self:values(mod)
  if v[id] == value then return end
  v[id] = value
  self.dirty = true
end

-- Writes when something changed. Returns true when the file is current.
function Store:flush()
  if not self.dirty then return true end
  local text, err = P.encode(self.data)
  if not text then self.log("ERROR", "settings not saved: " .. tostring(err)) self.dirty = false return false end
  local tmp = self.path .. ".tmp"
  local f = io.open(tmp, "wb")
  if not f then return self:_failed("cannot write " .. tmp) end
  f:write(text)
  f:close()
  os.remove(self.path)                  -- a Windows rename does not replace
  local ok, rerr = os.rename(tmp, self.path)
  if not ok then return self:_failed(tostring(rerr)) end
  self.dirty = false
  self.failures = 0
  return true
end

function Store:_failed(why)
  self.failures = self.failures + 1
  if self.failures == 1 or self.failures % 50 == 0 then self.log("WARN", "settings not saved yet (" .. why .. "), trying again") end
  return false
end

return Store
