-- msm.card: a small card over the game in the menu's look, for a mod's first start message or a question (page:card).
--
--   {id = "welcome", kicker = "...", title = "...", body = "...", steps = {"...", "..."}, pips = {at = 1, of = 2},
--    field = nil | {masked = true, hint = "...", note = "..."},
--    buttons = {{id = "copied", label = "...", primary = true}, {id = "later", label = "..."}},
--    escape = "later", footer = "..."}
--
-- Labels are a mod's page labels (a string id of its strings or plain text). Without a field: Left and Right pick a
-- button, Enter presses the picked one (the primary one at first), Esc presses the escape button, a click presses the
-- button under the mouse. With a field: Ctrl+V pastes, Enter presses the primary button with the text, Esc presses the
-- escape button. The card closes on any button and the mod hears onCard(cardId, buttonId, text). A card that goes for
-- another reason (a map change, the menu key) tells the mod onCard(cardId, nil, nil, reason).
--
-- Live round 14: a card opened over the game's alcohol notice and the first Enter pressed it. A card acts only on a press
-- made after it opened and at least ARM_SECONDS after it showed (keys, clicks and the buttons' press poll alike).
local U = require("ModSettingsMenu.ui.ue")
local Hold = require("ModSettingsMenu.ui.hold")
local Look = require("ModSettingsMenu.ui.look")
local Field = require("ModSettingsMenu.ui.field")
local Layout = require("ModSettingsMenu.ui.layout")
local Cursor = require("ModSettingsMenu.ui.cursor")
local Menu = require("msm.menu")

local Card = {}
Card.__index = Card
Card.ARM_SECONDS = 0.35

function Card.new(ctx, host)
  return setmetatable({ ctx = ctx, host = host, isOpenFlag = false, field = Field.new(ctx),
    opts = { zOrder = 9200, leaseSeconds = 20, lockReason = "ModSettingsMenuCard" } }, Card)
end

local function log(self, level, text) pcall(self.ctx.log, level, "card: " .. text) end
function Card:isOpen() return self.isOpenFlag end
function Card:fieldOpen() return self.field:isOpen() end

function Card:_guard(name, fn, ...)
  local ok, a, b = pcall(fn, self, ...)
  if ok then return a, b end
  log(self, "ERROR", name .. " failed: " .. tostring(a))
  self:_force_close("error")
  return false, "error"
end

function Card:_tr(label) return self.host:t(self.rec, label) end

-- The card's buttons, cleaned: at most 3, ids and labels. The primary one, else the first.
local function buttons_of(spec)
  local out = {}
  for _, b in ipairs(type(spec.buttons) == "table" and spec.buttons or {}) do
    if type(b) == "table" and type(b.id) == "string" and #out < 3 then out[#out + 1] = { id = b.id, label = b.label or b.id, primary = b.primary == true } end
  end
  if #out == 0 then out[1] = { id = "ok", label = "OK", primary = true } end
  local primary = 1
  for i, b in ipairs(out) do if b.primary then primary = i break end end
  return out, primary
end

function Card:_build()
  local ctx, spec = self.ctx, self.spec
  local tt = function(id, vars) return ctx.strings.t(id, vars) end
  local b, err = U.new_user_widget("MSMCard")
  if not b then error(err) end
  local K = Look.kit(b, U.ui_scale(), U.game_font(ctx.fontPath), Look.palette(self.host:accent(self.rec)))
  local canvas = b.new("CanvasPanel", "Canvas")
  U.set(b.tree, "RootWidget", canvas)
  Look.dim(K, canvas, 0.72)
  local cardSize, col = K.card(700)
  K.place_center(canvas, cardSize)
  local parts = { widget = b.widget, K = K, buttons = {} }

  local body = K.border("black", 0, 34, 22, 34, 8, nil, "Body")
  local bv = K.vbox("BodyRows")
  K.set_child(body, bv, Look.FILL, Look.START)
  if spec.kicker or type(spec.pips) == "table" then
    local h = K.hbox("Kick")
    if spec.kicker then K.add_h(h, K.text(Menu.caps(self:_tr(spec.kicker)), 15, "accentSoft", { spacing = 160 })) end
    local pips = type(spec.pips) == "table" and spec.pips or nil
    local of = pips and math.max(1, math.min(6, math.floor(tonumber(pips.of) or 1))) or 0
    local at = pips and math.floor(tonumber(pips.at) or 1) or 0
    for i = 1, of do
      K.add_h(h, K.size(28, 5, K.border(i <= at and "accent" or "pip", 1, 0, 0, 0, 0, 2, "Pip")), { i == 1 and 10 or 6, 0, 0, 0 })
    end
    K.add_v(bv, h)
  end
  if spec.title then K.add_v(bv, K.text(self:_tr(spec.title), 36, "accentText", { wrap = true }), { 0, 6, 0, 8 }) end
  if spec.body then K.add_v(bv, K.text(self:_tr(spec.body), 18, "cream", { wrap = true }), { 0, 0, 0, 16 }) end
  if type(spec.steps) == "table" and #spec.steps > 0 then
    local boxEdge, boxInner = K.outline("line", 1, 1, "stepBg", 1, { 16, 14, 16, 4 }, 5)
    local sv = K.vbox("Steps")
    K.set_child(boxInner, sv, Look.FILL, Look.START)
    for n, s in ipairs(spec.steps) do
      if n > 5 then break end
      K.add_v(sv, (K.step(n, self:_tr(s))), { 0, 0, 0, 10 })
    end
    K.add_v(bv, boxEdge)
  end
  if type(spec.field) == "table" then
    local field, why = Field.build_field(K, { masked = spec.field.masked ~= false,
      hint = spec.field.hint and self:_tr(spec.field.hint) or tt(spec.field.masked ~= false and "secret.hint" or "text.hint"), sizePx = 22 })
    if field then
      local fEdge, fInner = K.outline("accent", 1, 2, "fieldBg", 1, { 12, 0, 12, 0 }, 4)
      K.set_child(fInner, K.size(nil, 48, field), Look.FILL, Look.CENTER)
      K.add_v(bv, fEdge)
      parts.field = field
    else
      log(self, "WARN", "field not built (" .. tostring(why) .. ")")
    end
    local note = spec.field.note and self:_tr(spec.field.note) or (spec.field.masked ~= false and tt("secret.lock") or nil)
    if note then K.add_v(bv, K.text(note, 15, "muted", { wrap = true }), { 0, 8, 0, 0 }) end
  end
  local row = K.hbox("Buttons")
  for i, bt in ipairs(self.buttons) do
    local cb = K.card_button(self:_tr(bt.label))
    K.add_h(row, cb.button, { i > 1 and 14 or 0, 0, 0, 0 })
    parts.buttons[i] = cb
  end
  K.add_v(bv, row, { 0, 22, 0, 6 }, Look.START)
  K.add_v(col, body)

  K.add_v(col, K.rule())
  local foot = K.border("foot", 1, 26, 10, 26, 12, 6, "Foot")
  local fv = K.vbox("FootRows")
  K.set_child(foot, fv, Look.FILL, Look.CENTER)
  parts.help = K.text(spec.footer and self:_tr(spec.footer) or "", 17, "cream", { wrap = true })
  K.show(parts.help, spec.footer ~= nil)
  K.add_v(fv, parts.help, { 0, 0, 0, 8 })
  local escLabel = nil
  for _, bt in ipairs(self.buttons) do if bt.id == spec.escape then escLabel = self:_tr(bt.label) end end
  local hints
  if parts.field then
    hints = { { caps = { "Ctrl", "V" }, word = tt("hint.paste") }, { caps = { "Enter" }, word = self:_tr(self.buttons[self.primary].label) } }
  else
    hints = { { caps = { "Left", "Right" }, word = tt("hint.pick") }, { caps = { "Enter" }, word = tt("hint.select") } }
  end
  if escLabel then hints[#hints + 1] = { caps = { "Esc" }, word = escLabel } end
  hints[#hints + 1] = { caps = { tt("cap.mouse") }, word = tt("hint.click") }
  K.add_v(fv, K.hints(hints), nil, Look.START)
  K.add_v(col, foot)

  parts.cursor = Cursor.build(b, canvas, K.k, function(l, text) log(self, l, text) end)
  U.focusable(b.widget)
  local okV = U.call(b.widget, "AddToViewport", self.opts.zOrder)
  if not okV then U.remove(b.widget) error("AddToViewport failed") end
  parts.worldAddr = U.world_addr()
  return parts
end

function Card:_refresh()
  local p = self.parts
  if not p then return end
  for i, cb in ipairs(p.buttons) do p.K.style_card_button(cb, i == self.choice) end
end

-- rec: the mod record (its strings, its accent). spec: the card. Returns ok, why.
function Card:open(rec, spec)
  if type(spec) ~= "table" or type(spec.id) ~= "string" then return false, "bad card" end
  if self.isOpenFlag then self:close("another card") end   -- the card it replaces: its mod hears why
  return self:_guard("open", function()
    local ctx, o = self.ctx, self.opts
    if ctx.closeOthers then ctx.closeOthers(self) end
    self.rec, self.spec = rec, spec
    self.buttons, self.primary = buttons_of(spec)
    self.choice = self.primary
    self.openSeq = ctx.pressSeq and ctx.pressSeq() or 0
    self.openedAt = ctx.now
    self.ignoredLogged = false
    local okP, parts = pcall(self._build, self)
    if not okP then
      log(self, "ERROR", "build failed: " .. tostring(parts))
      self.rec, self.spec = nil, nil
      return false, "build failed"
    end
    self.parts = parts
    local hold, err = Hold.acquire({
      reason = o.lockReason, focus = parts.widget, showCursor = true, useGameLock = true,
      leaseSeconds = o.leaseSeconds, restore = "auto", now = ctx.now, log = function(l, tx) log(self, l, tx) end,
    })
    if not hold then
      log(self, "ERROR", "input hold failed: " .. tostring(err))
      U.remove(parts.widget)
      self.parts, self.rec, self.spec = nil, nil, nil
      return false, "input hold failed"
    end
    self.hold = hold
    self.isOpenFlag = true
    self.mouse = nil
    self:_refresh()
    if parts.field then self:_open_field() end
    log(self, "INFO", "opened " .. tostring(rec and rec.id) .. "/" .. spec.id)
    return true
  end)
end

function Card:_open_field()
  local p = self.parts
  local fieldButtons = {}
  for i, cb in ipairs(p.buttons) do
    local id = self.buttons[i].id
    fieldButtons[#fieldButtons + 1] = { btn = cb.button, action = (i == self.primary) and "save" or "back", id = id }
  end
  self.backId = self.spec.escape
  local ok, why = self.field:open({
    id = self.spec.id, box = p.field, masked = self.spec.field.masked ~= false, focusBack = p.widget, buttons = fieldButtons,
    onSubmit = function(_, text) return self:_done(self.buttons[self.primary].id, text) end,
    onClose = function(reason)
      if self.closing or not self.isOpenFlag or reason == "submit" then return end
      self:_done(self.lastBack or self.spec.escape, nil, reason == "button" and nil or reason)
    end,
  })
  if not ok then log(self, "WARN", "field not opened: " .. tostring(why)) end
  return ok
end

function Card:_force_close(reason)
  self.closing = true
  if self.field:isOpen() then pcall(self.field._force_close, self.field, "card " .. tostring(reason)) end
  self.closing = false
  local parts, hold = self.parts, self.hold
  local was = self.isOpenFlag
  self.isOpenFlag = false
  self.parts, self.hold = nil, nil
  if parts then pcall(U.remove, parts.widget) end
  if hold then
    local ok, err = pcall(hold.release, hold)
    if not ok then log(self, "ERROR", "release raised: " .. tostring(err)) pcall(Hold.release_all) end
  end
  if was then log(self, "INFO", "closed (" .. tostring(reason) .. ")") end
  return true
end

-- Closes for a reason that is not a button: the mod hears it (cardId, nil, nil, reason).
function Card:close(reason)
  if not self.isOpenFlag then return true end
  local rec, spec = self.rec, self.spec
  self:_force_close(reason or "close")
  if spec then pcall(self.host.card_result, self.host, rec, spec.id, nil, nil, reason or "close") end
  return true
end

-- A button pressed: the card closes, the mod hears which (and the text of the field, never logged).
function Card:_done(buttonId, text, reason)
  local rec, spec = self.rec, self.spec
  self:_force_close(buttonId and ("button " .. buttonId) or tostring(reason))
  if spec then pcall(self.host.card_result, self.host, rec, spec.id, buttonId, text, reason) end
  text = nil
  return true
end

function Card:accepts(seq)
  if not self.isOpenFlag then return true end
  if seq ~= nil and seq <= (self.openSeq or 0) then return false end
  return (self.ctx.now - (self.openedAt or 0)) >= Card.ARM_SECONDS
end

function Card:ignored(action)
  if self.ignoredLogged then return end
  self.ignoredLogged = true
  log(self, "INFO", "a press made before it showed was ignored (" .. tostring(action) .. ")")
end

function Card:_pick(d)
  if self.field:isOpen() then return end
  local n = #self.buttons
  local i = ((self.choice - 1 + d) % n) + 1
  if i == self.choice then return end
  self.choice = i
  self:_refresh()
end
function Card:left() if self.isOpenFlag then self:_pick(-1) end return true end
function Card:right() if self.isOpenFlag then self:_pick(1) end return true end

function Card:enter()
  if not self.isOpenFlag or self.field:isOpen() then return false end
  return self:_guard("enter", function() return self:_done(self.buttons[self.choice].id) end)
end

function Card:escape()
  if not self.isOpenFlag then return false end
  if self.spec.escape then return self:_done(self.spec.escape) end
  return self:close("escape")
end

function Card:click()
  if not self.isOpenFlag then return false end
  return self:_guard("click", function()
    if self.field:isOpen() then
      -- which field button: the primary one saves, any other is pressed as itself
      local list = {}
      for i, cb in ipairs(self.parts.buttons) do list[i] = cb.button end
      local i = Layout.pick(list)
      if i and i ~= self.primary then self.lastBack = self.buttons[i].id end
      return self.field:click()
    end
    local list = {}
    for i, cb in ipairs(self.parts.buttons) do list[i] = cb.button end
    local i = Layout.pick(list)
    local cb = i and self.parts.buttons[i]
    if not cb then return false end
    cb.was = true
    if self.ctx.claim and not self.ctx.claim() then return true end
    return self:_done(self.buttons[i].id)
  end)
end

function Card:tick(now)
  if self.field:isOpen() then pcall(self.field.tick, self.field, now) end
  if not self.isOpenFlag then return end
  return self:_guard("tick", function()
    local p = self.parts
    if not p or p.worldAddr ~= U.world_addr() then return self:close("map change") end
    if not U.valid(p.widget) then return self:close("widget lost") end
    if self.hold then self.hold:refresh(now) end
    if p.cursor then p.cursor:update(self.hold ~= nil and self.hold:game_hides_cursor(now)) end
    if self.field:isOpen() then return end
    local armed = self:accepts(nil)
    for i, cb in ipairs(p.buttons) do
      local ok, pressed = U.call(cb.button, "IsPressed")
      if ok then
        if pressed == true and not cb.was then
          cb.was = true
          if not armed then self:ignored("button " .. i)
          elseif not self.ctx.claim or self.ctx.claim() then return self:_done(self.buttons[i].id) end
        elseif pressed ~= true then
          cb.was = false
        end
      end
    end
  end)
end

return Card
