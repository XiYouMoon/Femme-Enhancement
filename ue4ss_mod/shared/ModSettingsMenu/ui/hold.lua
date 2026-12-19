-- ModSettingsMenu.ui.hold: takes the game's input while a menu window is open and always gives it back.
--
-- Taking (in this order, each step under pcall):
--   1. note whether the mouse cursor was shown (UE has no getter for the input mode, the cursor tells duel from search)
--   2. the game's own lock: BCS_InputLockSubsystem:AcquireLock(pc, FName(reason), leaseSeconds) [guess on the return]
--   3. WidgetBlueprintLibrary:SetInputMode_UIOnlyEx(pc, focusWidget, DoNotLock, flush=true), so keys reach our widget only
--   4. the cursor as asked, keyboard focus to the widget
-- If step 3 fails everything taken so far is given back and acquire returns nil.
--
-- Giving back (release, idempotent, every step runs even when an earlier one failed):
--   1. input mode: GameOnly(flush) or GameAndUIEx(flush) by the restore rule, the other one if the first call fails
--   2. the cursor as it was
--   3. the lock by its handle, by {ID = n}, and always ReleaseLocksByOwner(pc, reason) (only our reason)
-- The lock is a lease: it is taken for leaseSeconds (20) and renewed while the window stays open (new lock first, then
-- the old one released). A release that fails for any reason therefore blocks the game for 20 s at most.
--
-- The title screen (live tests, round 8 and 10): the game's menus are UINavigation 3.15
-- widgets. The active one keeps the keyboard focus, so typed letters never reached our fields there, and its own
-- navigation still saw Enter and the arrows behind our window. While a hold is taken (navGuard, on by default) the
-- UINavPCComponent's active widget is disabled (SetIsEnabled false: a disabled widget cannot hold the focus or be
-- pressed) and the component's menu input is switched off (SetAllowAllMenuInput false, when it reports it was on).
-- Release turns both back on and gives the focus back to that widget when it had it. Every step under pcall, the
-- widget's path goes into the open flag, so a dead Lua state's recovery turns it back on too.
--
-- The mouse (live round 14): during play the mouse did nothing on our panel. Hover never showed, and every click went
-- to the game (it took the key field's focus). The game's DefaultInput.ini sets the viewport's mouse capture to
-- CapturePermanently_IncludingInitialMouseDown, so once the game has the mouse its viewport gets every mouse event and
-- Slate never routes them to our widgets. While a hold is taken the viewport's capture mode is NoCapture
-- (UGameplayStatics SetViewportMouseCaptureMode). Each tick it is read again and set back when the game took it
-- (logged once). Release puts back the mode it had, after the input mode. A dead Lua state's recovery restores the
-- game's default (the open flag holds the mode).
--
-- The cursor (live round 16): in the bar the game takes the capture back every frame and Windows then draws no cursor.
-- Hold:game_hides_cursor says so, and ModSettingsMenu.ui.cursor draws our own on the card.
local U = require("ModSettingsMenu.ui.ue")

local Hold = {}
Hold.__index = Hold

local DO_NOT_LOCK = 0           -- EMouseLockMode::DoNotLock
local active = {}               -- every hold not yet released (safety net for release_all)
Hold.NAV_GUARD = true           -- take the game's UINavigation menu out of the way while a window is open

-- "Class /Path/To.Object" to "/Path/To.Object" (what StaticFindObject takes).
local function path_of(obj)
  local n = U.full_name(obj)
  return n and n:match("^%S+%s+(.+)$") or nil
end
Hold.path_of = path_of

-- Turns the game's UINavigation menu off for the time of the hold (see the top of this file).
-- late: the menu came up while our window was open (Hold:_nav_watch). It took the focus then, so it gets it back at
-- release even when our field has it by now.
function Hold:_nav_off(late)
  local comp = U.first_of("UINavPCComponent")
  if not comp then return end
  local w = U.get(comp, "ActiveWidget")
  if U.valid(w) and not self.nav then
    local okE, enabled = U.call(w, "GetIsEnabled")
    if okE and enabled == true then
      local _, kf = U.call(w, "HasKeyboardFocus")
      local _, df = U.call(w, "HasFocusedDescendants")
      local _, uf = U.call(w, "HasAnyUserFocus")
      if U.call(w, "SetIsEnabled", false) then
        self.nav = { widget = w, path = path_of(w), hadFocus = (late == true or kf == true or df == true or uf == true) }
        self.log("INFO", "game menu " .. tostring(self.nav.path) .. " held while our window is open")
      end
    end
  end
  if not self.navComp then
    local okA, allow = U.call(comp, "AllowsAllMenuInput")
    if okA and allow == true and U.call(comp, "SetAllowAllMenuInput", false) then self.navComp = comp end
  end
  -- Live round 9 also paused the component's tick here (the title still took the focus off our field). It did not
  -- help: the cause was UINavWidget::HandleOnFocusChanging (ModSettingsMenu.ui.ue U.focus_field), so the pause is gone (round 10).
end

-- Gives the game's menu back: input on, enabled, and its focus when it had it.
function Hold:_nav_on()
  local comp, nav = self.navComp, self.nav
  self.navComp, self.nav = nil, nil
  if comp and U.valid(comp) then U.call(comp, "SetAllowAllMenuInput", true) end
  if nav and U.valid(nav.widget) then
    U.call(nav.widget, "SetIsEnabled", true)
    if nav.hadFocus then U.call(nav.widget, "SetFocus") end
  end
end

-- The viewport's mouse capture off while the window shows the cursor (see the top of this file). first: at acquire,
-- the mode before is kept for release. now: the tick's time, for Hold:game_hides_cursor.
function Hold:_free_mouse(first, now)
  local mode = U.capture_mode()
  if first then
    self.captureWas = mode
    self.freeMouse = true
  elseif mode == 1 or mode == 2 then
    -- The game took a permanent capture back since the last tick (the bar, live round 16): Windows draws no cursor.
    self.gameCaptureAt = now or 0
    self.gameCaptureMode = mode
  end
  if mode == nil or mode == U.NO_CAPTURE then
    if first then self.log("INFO", "mouse capture " .. tostring(mode) .. " at open") end
    return
  end
  if U.set_capture_mode(U.NO_CAPTURE) then
    if first then
      self.log("INFO", "mouse capture " .. tostring(mode) .. " at open, set to none while our window is open")
    elseif not self.captureRetaken then
      self.captureRetaken = true
      self.log("INFO", "the game took the mouse capture again (" .. tostring(mode) .. "), set to none again")
    end
  elseif first then
    self.log("WARN", "mouse capture " .. tostring(mode) .. " could not be turned off")
  end
end

local function lock_subsystem(pc)
  return U.game_instance_subsystem("BCS_InputLockSubsystem", pc)
end

local function handle_id(h)
  if h == nil then return nil end
  if type(h) == "number" then return h end
  local ok, id = pcall(function() return h.ID end)
  if ok and type(id) == "number" then return id end
  return nil
end

-- opts: reason (FName text), focus (widget), menuHadFocus (true: the game menu had the focus before the caller moved it
--       to its own card, so it gets it back at release), showCursor (bool), useGameLock (bool, default true), leaseSeconds (20),
--       restore ("auto", "game", "gameAndUI", or a function(hold) returning one of those), log(level, text), now (seconds)
function Hold.acquire(opts)
  opts = opts or {}
  local log = opts.log or function() end
  local pc = U.player_controller()
  if not pc then return nil, "no player controller" end
  local wbl = U.wbl()
  if not wbl then return nil, "no WidgetBlueprintLibrary" end

  local h = setmetatable({
    pc = pc, reason = opts.reason or "ModSettingsMenu", log = log, restore = opts.restore or "auto",
    useGameLock = opts.useGameLock ~= false, leaseSeconds = opts.leaseSeconds or 20,
    locks = {}, released = false, problems = {},
  }, Hold)

  local c = U.get(pc, "bShowMouseCursor")
  h.cursorWas = (c == true)

  if h.useGameLock then h:_take_lock(opts.now or 0) end

  -- The game's menu first, while it still shows whether it has the focus (release gives it back only then).
  h.navGuard = Hold.NAV_GUARD and opts.navGuard ~= false
  h.navCheckAt = (opts.now or 0) + Hold.NAV_CHECK_SECONDS
  if h.navGuard then
    local okN, errN = pcall(h._nav_off, h, opts.menuHadFocus == true)
    if not okN then log("WARN", "game menu not held: " .. tostring(errN)) end
  end

  local ok, err = U.call(wbl, "SetInputMode_UIOnlyEx", pc, opts.focus, DO_NOT_LOCK, true)
  if not ok then
    h.modeTaken = false        -- the input mode was never changed, so release leaves it alone
    h:release()
    return nil, "SetInputMode_UIOnlyEx failed: " .. tostring(err)
  end
  h.modeTaken = true
  active[h] = true
  if Hold.listener then pcall(Hold.listener, "acquire", h) end
  if opts.showCursor ~= nil then U.set(pc, "bShowMouseCursor", opts.showCursor == true) end
  if opts.showCursor == true then pcall(h._free_mouse, h, true) end
  if opts.focus then U.call(opts.focus, "SetKeyboardFocus") end
  return h
end

function Hold:_take_lock(now)
  local sub = lock_subsystem(self.pc)
  if not sub then
    self.log("WARN", "input lock subsystem not found, typing holds input by input mode only")
    self.leaseAt = now + self.leaseSeconds
    return false
  end
  self.sub = sub
  local ok, handle = U.call(sub, "AcquireLock", self.pc, U.name(self.reason), self.leaseSeconds)
  if not ok then
    self.log("WARN", "AcquireLock failed: " .. tostring(handle))
    self.leaseAt = now + self.leaseSeconds
    return false
  end
  table.insert(self.locks, { handle = handle, id = handle_id(handle) })
  self.leaseAt = now + self.leaseSeconds * 0.5
  return true
end

local function release_one(self, entry)
  local sub = self.sub
  if not U.valid(sub) then sub = lock_subsystem(self.pc) end
  if not sub then return false end
  if entry.handle ~= nil and U.call(sub, "ReleaseLock", entry.handle) then return true end
  if entry.id ~= nil and U.call(sub, "ReleaseLock", { ID = entry.id }) then return true end
  return false
end

-- Live round 9: a box opened during the opening movie stayed open when the title came up, and the title menu was live
-- behind it (the menu did not exist at open). So while a hold is taken the game menu is looked for again every
-- NAV_CHECK_SECONDS and held when one shows up (the open flag is written again so a dead Lua state gives it back too).
Hold.NAV_CHECK_SECONDS = 0.5
function Hold:_nav_watch(now)
  if not self.navGuard or (self.nav and self.navComp) then return end
  if now < (self.navCheckAt or 0) then return end
  self.navCheckAt = now + Hold.NAV_CHECK_SECONDS
  local hadNav, hadComp = self.nav, self.navComp
  local ok, err = pcall(self._nav_off, self, true)
  if not ok then self.log("WARN", "game menu check failed: " .. tostring(err)) return end
  if (self.nav and not hadNav) or (self.navComp and not hadComp) then
    if Hold.listener then pcall(Hold.listener, "acquire", self) end
  end
end

-- Called every tick while the window is open: the game menu check above, and the lease renewal (a new lock first,
-- then the older ones go).
function Hold:refresh(now)
  if self.released then return end
  self:_nav_watch(now)
  if self.freeMouse then pcall(self._free_mouse, self, false, now) end
  if not self.useGameLock then return end
  if now < (self.leaseAt or 0) then return end
  local old = self.locks
  self.locks = {}
  self:_take_lock(now)
  for _, e in ipairs(old) do
    if not release_one(self, e) then self.problems[#self.problems + 1] = "lease release" end
  end
end

-- Whether the game hides the system cursor now: it took a permanent mouse capture back (mode 1 or 2, its GameOnly
-- input mode) on a tick within CURSOR_HIDDEN_SECONDS (live round 16: the bar, Windows drew no cursor). In a
-- duel and at the title it does not, and the system cursor shows. ModSettingsMenu.ui.cursor draws our own only while this is true.
Hold.CURSOR_HIDDEN_SECONDS = 0.6
function Hold:game_hides_cursor(now)
  if self.released or not self.freeMouse or self.gameCaptureAt == nil then return false end
  return (now or 0) - self.gameCaptureAt <= Hold.CURSOR_HIDDEN_SECONDS
end

-- "game" or "gameAndUI".
function Hold:restore_mode()
  local r = self.restore
  if type(r) == "function" then
    local ok, v = pcall(r, self)
    r = ok and v or "auto"
  end
  if r == "game" or r == "gameAndUI" then return r end
  return self.cursorWas and "gameAndUI" or "game"
end

local function set_mode(wbl, pc, mode)
  if mode == "gameAndUI" then
    return U.call(wbl, "SetInputMode_GameAndUIEx", pc, nil, DO_NOT_LOCK, false, true)
  end
  return U.call(wbl, "SetInputMode_GameOnly", pc, true)
end

-- Gives everything back. Returns true when every step worked. Never throws, safe to call twice.
function Hold:release()
  if self.released then return true end
  self.released = true
  active[self] = nil
  local allOk = true
  if Hold.listener then pcall(Hold.listener, "release", self) end
  local pc = self.pc
  if U.valid(pc) and self.modeTaken then
    local wbl = U.wbl()
    local mode = self:restore_mode()
    local ok = wbl and set_mode(wbl, pc, mode)
    if not ok and wbl then
      ok = set_mode(wbl, pc, mode == "game" and "gameAndUI" or "game")
    end
    if not ok then allOk = false; self.log("ERROR", "could not restore the game's input mode") end
    if not U.set(pc, "bShowMouseCursor", self.cursorWas) then allOk = false end
    -- The viewport's mouse capture as it was before (the input mode call above may have set its own).
    if self.freeMouse and type(self.captureWas) == "number" and U.capture_mode() ~= self.captureWas then
      if not U.set_capture_mode(self.captureWas) then self.log("WARN", "could not put back the mouse capture " .. tostring(self.captureWas)) end
    end
  elseif self.modeTaken then
    -- The map changed under us: the new world set its own input mode, leave it alone.
    self.log("WARN", "player controller gone at release (map change?), input mode left to the new map")
  end
  if self.nav or self.navComp then
    local okN = pcall(self._nav_on, self)
    if not okN then allOk = false; self.log("ERROR", "could not give the game menu back") end
  end
  for _, e in ipairs(self.locks) do
    if not release_one(self, e) then allOk = false end
  end
  local sub = U.valid(self.sub) and self.sub or (U.valid(pc) and lock_subsystem(pc)) or nil
  if sub and U.valid(pc) and self.useGameLock then
    U.call(sub, "ReleaseLocksByOwner", pc, U.name(self.reason))
  end
  self.locks = {}
  if not allOk then self.log("WARN", "input given back with problems (the lock lease ends by itself within " .. self.leaseSeconds .. " s)") end
  return allOk
end

-- Safety net: releases every hold still open (on a Lua error, a map change, or a mod unload).
function Hold.release_all()
  local list = {}
  for h in pairs(active) do list[#list + 1] = h end
  for _, h in ipairs(list) do pcall(h.release, h) end
  return #list
end

function Hold.count()
  local n = 0
  for _ in pairs(active) do n = n + 1 end
  return n
end

return Hold
