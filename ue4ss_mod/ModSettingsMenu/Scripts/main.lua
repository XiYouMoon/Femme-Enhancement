-- Mod Settings Menu: one shared settings menu for every UE4SS Lua mod of PUKEY GODDESS SHOT TRICK (UE4SS v4, Lua 5.4).
-- MIT licence (LICENSE.txt in this folder). This is the host: it draws the menu (Ctrl+F10 by default) and the cards,
-- holds the keys, the saved values and the languages. Mods talk to it through the client library
-- (Mods\shared\ModSettingsMenu\ModSettingsMenu.lua), see MODDERS.md. On its own it shows nothing until a mod adds a page,
-- the menu key then opens an empty list with the menu's own settings.
local VERSION = "1.0.3"

-- require("msm.x") from this Scripts folder and require("ModSettingsMenu.x") from Mods\shared, whatever package.path
-- UE4SS sets.
do
  local info = type(debug) == "table" and debug.getinfo and debug.getinfo(1, "S")
  local src = info and info.source or ""
  if src:sub(1, 1) == "@" then
    local dir = src:sub(2):match("^(.*)[/\\][^/\\]*$")
    if dir and not package.path:find(dir .. "\\?.lua", 1, true) then
      package.path = dir .. "\\?.lua;" .. dir .. "/?.lua;" .. package.path
    end
    local shared = dir and (dir .. "/../../shared")
    if shared and not package.path:find(shared, 1, true) then
      package.path = package.path .. ";" .. shared .. "/?.lua;" .. shared .. "/?/?.lua"
    end
  end
end

local function echo(line)
  local p = rawget(_G, "print")
  if p then pcall(p, line .. "\n") end
end
local function log(level, text) echo("[ModSettingsMenu] " .. tostring(level) .. " " .. tostring(text)) end

local okH, Host = pcall(require, "msm.host")
if not okH then
  log("ERROR", "did not load: " .. tostring(Host))
  return
end

local P = require("ModSettingsMenu.protocol")
if P.VERSION ~= VERSION then log("WARN", "the shared files are " .. P.VERSION .. ", the host is " .. VERSION .. ": install one release of both folders") end

local base = os.getenv("LOCALAPPDATA") or "."
local host = Host.new({ log = log, locale = "auto", version = VERSION, openFlagPath = base .. "\\ModSettingsMenu-open.flag" })
MOD_SETTINGS_MENU = { version = VERSION, host = host }

local busy = false
local function tick()
  if busy then return end
  busy = true
  local ok, err = pcall(host.tick, host, 0.1)
  if not ok then log("ERROR", "tick: " .. tostring(err)) pcall(host.closeAll, host, "tick error") end
  busy = false
end

-- The host's loop on the game thread (UE4SS v4), never per frame. The clock for the menu's timers is the wall time
-- (os.clock is wall time on Windows): at 30 fps a 100 ms loop runs about every 133 ms.
local last = nil
local function step()
  local now = os.clock()
  local dt = last and (now - last) or 0.1
  last = now
  if dt < 0 then dt = 0 elseif dt > 1 then dt = 1 end
  return dt
end
local LoopInGameThreadWithDelay = rawget(_G, "LoopInGameThreadWithDelay")
if LoopInGameThreadWithDelay then
  local ok, err = pcall(LoopInGameThreadWithDelay, 100, function()
    if busy then return false end
    busy = true
    local okT, errT = pcall(host.tick, host, step())
    if not okT then log("ERROR", "tick: " .. tostring(errT)) pcall(host.closeAll, host, "tick error") end
    busy = false
    return false
  end)
  if not ok then log("ERROR", "no game thread loop: " .. tostring(err)) end
  -- Our own cursor follows the mouse between ticks while it is drawn (a cheap check while it is not).
  pcall(LoopInGameThreadWithDelay, 16, function() pcall(host.cursorTick, host) return false end)
else
  local LoopAsync, ExecuteInGameThread = rawget(_G, "LoopAsync"), rawget(_G, "ExecuteInGameThread")
  if LoopAsync and ExecuteInGameThread then
    local queued = false
    LoopAsync(100, function()
      if not queued then
        queued = true
        ExecuteInGameThread(function() tick() queued = false end)
      end
      return false
    end)
  else
    log("ERROR", "no game thread timer: the menu stays idle")
  end
end
log("INFO", "Mod Settings Menu " .. VERSION .. " ready")
