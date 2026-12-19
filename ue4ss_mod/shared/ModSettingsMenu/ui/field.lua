-- ModSettingsMenu.ui.field: a text field inside a menu card, masked (a secret) or plain (a text row, a card's field).
--
-- A real UMG EditableTextBox. With masked = true IsPassword is on, so Slate shows dots, and selection and the caret work
-- as in any text field. The card that opens it builds the field with Field.build_field and hands it to field:open. The
-- card holds the game's input (ModSettingsMenu.ui.hold), so no key press reaches the game while the player types. The
-- menu's own key binds stay quiet while it is open (the input queue sends it Enter, Esc, Delete and Ctrl+V only).
--
-- The text is handled like this (for secrets, and the same way for plain text):
--   - a secret is never read back and never prefilled: the field always opens empty, the menu shows only "Saved (ends
--     in 9f2c)". A plain field may open with its current value (opts.text).
--   - read once, on Enter or Save, and the field is emptied at once, before anything else happens,
--   - every other way out (Esc, Back, idle, the card closing, a map change, a Lua error) empties the field too,
--   - an empty entry changes nothing,
--   - the text goes to the card's onSubmit callback and this file keeps no reference to it,
--   - never logged: log lines name the field's id only.
-- If a masked field cannot be masked (SetIsPassword missing in a game build) build_field gives no field and the card
-- does not offer the entry: a secret is never shown.
--
-- Ctrl+V: Slate's own paste never reaches a field in this game (live round 8), so the menu binds Ctrl+V itself and
-- field:paste() puts the clipboard (the game's Low Entry ClipboardGet) into the field.
--
-- API (methods never throw):
--   Field.build_field(K, opts) -> box | nil, "cannot mask"        K: look parts, opts {masked, hint, sizePx, colors}
--   field:open{id, box, masked, text, maxChars, buttons = {{btn, action = "save"|"back"|"remove"}},
--              onSubmit = function(id, text) end, onClose = function(reason) end, onRemove = function(id) return close end,
--              focusBack = widget} -> ok, why
-- A "remove" button never reads the field: it calls onRemove(id), and when that returns true the entry closes (the
-- field emptied). The card keeps its own confirm step.
--   field:isOpen()   field:enter()   field:escape()   field:paste()   field:remove()   field:close(reason)   field:tick(now)
local U = require("ModSettingsMenu.ui.ue")
local Layout = require("ModSettingsMenu.ui.layout")

local Field = {}
Field.__index = Field

local DEFAULTS = {
  idleSeconds = 300,      -- the entry closes (and empties) this long after it opened: time to fetch a key in a browser
  maxChars = 4096,        -- the longest text a field takes
}

function Field.new(ctx)
  local s = setmetatable({ ctx = ctx, opts = {}, isOpenFlag = false }, Field)
  for k, v in pairs(DEFAULTS) do s.opts[k] = v end
  return s
end

function Field:setOptions(o)
  for k, v in pairs(o or {}) do if DEFAULTS[k] ~= nil then self.opts[k] = v end end
  return true
end

function Field:isOpen() return self.isOpenFlag end

local function log(self, level, text) pcall(self.ctx.log, level, "field: " .. text) end
local function notice(self, id)
  pcall(function() self.ctx.notice:showId(id) end)
end

-- The field masks its text: SetIsPassword(true), and the IsPassword property as a second way. Proven by reading the
-- property back when the build lets Lua read it, else by the setter having run.
local function mask(box)
  local okCall = U.call(box, "SetIsPassword", true)
  U.set(box, "IsPassword", true)
  local v = U.get(box, "IsPassword")
  if v == true then return true end
  if v == false then return false end
  return okCall == true
end
Field.mask = mask

local function unmask(box)
  U.call(box, "SetIsPassword", false)
  U.set(box, "IsPassword", false)
end

-- Builds a field (the card adds it to its page). opts: masked (default true), hint (text), sizePx (22), colors (default
-- true). Returns the EditableTextBox, or nil and "cannot mask".
function Field.build_field(K, opts)
  opts = opts or {}
  local box = K.b.new("EditableTextBox", "Field")
  if opts.masked ~= false then
    if not mask(box) then return nil, "cannot mask" end
  end
  U.set(box, "ClearKeyboardFocusOnCommit", false)   -- Enter is read by our key bind, focus stays in the field
  U.set(box, "RevertTextOnEscape", false)
  U.set(box, "SelectAllTextWhenFocused", false)
  if opts.hint then U.call(box, "SetHintText", U.text(opts.hint)) end
  if K.font then U.set_path(box, { "WidgetStyle", "TextStyle", "Font", "FontObject" }, K.font) end
  U.set_path(box, { "WidgetStyle", "TextStyle", "Font", "Size" }, K.pt(opts.sizePx or 22))
  if opts.colors ~= false then
    if U.set_path(box, { "WidgetStyle", "BackgroundColor", "SpecifiedColor" }, U.color("#040506")) then
      U.set_path(box, { "WidgetStyle", "ForegroundColor", "SpecifiedColor" }, U.color("#eef0f2"))
      U.set_path(box, { "WidgetStyle", "TextStyle", "ColorAndOpacity", "SpecifiedColor" }, U.color("#eef0f2"))
    end
  end
  U.call(box, "SetText", U.text(""))              -- never prefilled here
  return box
end

-- Keyboard focus into the field (the card's input hold stays the owner of the input mode). root: the card's focusable
-- root, the first step of U.focus_field (the game's title menu sends a focus on a text box straight back).
function Field:_focus(widget, root)
  local pc, wbl = U.player_controller(), U.wbl()
  if root then U.call(root, "SetKeyboardFocus") end      -- the title menu leaves the focus path first (U.focus_field)
  if pc and wbl and widget then U.call(wbl, "SetInputMode_UIOnlyEx", pc, widget, 0, false) end   -- Slate refocuses this one
  if widget then U.call(widget, "SetKeyboardFocus") end   -- the order proven live in round 10
end

function Field:open(spec)
  if self.isOpenFlag then return true end
  spec = spec or {}
  local ok, a, b2 = pcall(function()
    if type(spec.id) ~= "string" or type(spec.onSubmit) ~= "function" then return false, "bad spec" end
    if not U.valid(spec.box) then return false, "no field" end
    local masked = spec.masked ~= false
    if masked then
      if not mask(spec.box) then return false, "cannot mask" end
      U.call(spec.box, "SetText", U.text(""))      -- a secret is never prefilled
    else
      unmask(spec.box)
      U.call(spec.box, "SetText", U.text(type(spec.text) == "string" and spec.text or ""))
    end
    if spec.hint then U.call(spec.box, "SetHintText", U.text(spec.hint)) end
    local buttons = {}
    for _, e in ipairs(spec.buttons or {}) do buttons[#buttons + 1] = { btn = e.btn, action = e.action, was = true } end
    self.parts = { box = spec.box, buttons = buttons, worldAddr = U.world_addr(), focusRetakes = 0 }
    self.spec = { id = spec.id, masked = masked, maxChars = tonumber(spec.maxChars) or self.opts.maxChars,
      onSubmit = spec.onSubmit, onClose = spec.onClose, onRemove = spec.onRemove, focusBack = spec.focusBack,
      allowEmpty = spec.allowEmpty == true and not masked }
    self.isOpenFlag = true
    self.openedAt = self.ctx.now
    self:_focus(spec.box, U.valid(spec.focusBack) and spec.focusBack or nil)
    log(self, "INFO", "opened for " .. spec.id .. (masked and " (masked)" or ""))
    return true
  end)
  if ok then
    if a ~= true then self.parts, self.spec, self.isOpenFlag = nil, nil, false end
    return a, b2
  end
  log(self, "ERROR", "open failed: " .. tostring(a))
  self:_force_close("error")
  return false, "error"
end

-- Empties the field. Every way out runs it first.
function Field:_clear()
  local p = self.parts
  if p and U.valid(p.box) then U.call(p.box, "SetText", U.text("")) end
end

-- Every step on its own, never throws: the field emptied, the card told (it shows its page again), focus back.
function Field:_force_close(reason)
  local parts, spec = self.parts, self.spec
  pcall(Field._clear, self)
  local was = self.isOpenFlag
  self.isOpenFlag = false
  self.parts, self.spec = nil, nil
  if spec and spec.onClose then
    local ok, err = pcall(spec.onClose, reason)
    if not ok then log(self, "ERROR", "onClose raised: " .. tostring(err)) end
  end
  if spec and spec.focusBack and U.valid(spec.focusBack) then pcall(Field._focus, self, spec.focusBack) end
  if was then
    local retakes = parts and parts.focusRetakes or 0
    log(self, "INFO", "closed (" .. tostring(reason) .. ")" .. (retakes > 0 and (", focus taken back " .. retakes .. " times") or ""))
  end
  return true
end

function Field:close(reason)
  if not self.isOpenFlag then return true end
  return self:_force_close(reason or "close")
end

-- A pasted or typed secret: trimmed, no spaces or line breaks inside, no quotes around it ('' when it cannot be one).
local function clean_secret(text)
  local v = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  v = v:gsub("^[\"'`]+", ""):gsub("[\"'`]+$", "")
  if v == "" or v:find("%s") then return "" end
  return v
end
-- Plain text: trimmed, line breaks and other control characters become spaces.
local function clean_text(text)
  local v = tostring(text or ""):gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", "")
  return v
end
Field.clean_secret, Field.clean_text = clean_secret, clean_text
Field.clean = clean_secret

-- Enter or Save: read the field once, empty it, close, hand the text on. Empty changes nothing.
function Field:enter()
  if not self.isOpenFlag then return false end
  local spec, parts = self.spec, self.parts
  local okR, text, readOk = pcall(function()
    local okG, t = U.call(parts.box, "GetText")
    local s = okG and U.to_string(t) or nil
    return s or "", s ~= nil
  end)
  self:_force_close("submit")
  if not okR then
    notice(self, "ui.error")
    return false
  end
  local value = spec.masked and clean_secret(text) or clean_text(text)
  local wasEmpty = (text == nil or text == "")
  text = nil
  if value == "" and spec.allowEmpty and readOk then
    -- A plain field the player emptied (it opened with the value): empty is the new value. Only on a real read.
    local ok = pcall(spec.onSubmit, spec.id, "")
    if not ok then log(self, "ERROR", "submit callback for " .. spec.id .. " raised") end
    return ok
  end
  if value == "" or #value > spec.maxChars then
    -- Which way it failed, never the text: an empty read means nothing reached the field.
    log(self, "INFO", wasEmpty and "nothing to save (the field read empty)" or "nothing to save (not taken)")
    value = nil
    notice(self, "field.unchanged")
    return false
  end
  local ok = pcall(spec.onSubmit, spec.id, value)
  value = nil
  if not ok then log(self, "ERROR", "submit callback for " .. spec.id .. " raised (not logged, it could hold a secret)") end
  return ok
end

-- Ctrl+V while the entry is open (the menu's own key bind): the clipboard goes into the field, replacing what is there,
-- so the player sees it (dots for a secret) and Enter saves it. Replacing, not appending, keeps it right when Slate's
-- paste does work too. The text is cleaned first and never logged.
function Field:paste()
  if not self.isOpenFlag then return false end
  local parts, spec = self.parts, self.spec
  local okR, text, why = pcall(U.clipboard)
  if not okR then text, why = nil, "clipboard read failed" end
  local value = spec.masked and clean_secret(text) or clean_text(text)
  text = nil
  if value == "" or #value > spec.maxChars then
    value = nil
    log(self, "INFO", "paste: " .. (why or "the clipboard holds nothing to paste"))
    notice(self, why == "no clipboard reader" and "field.typeIt" or "field.noClip")
    return false
  end
  local okS = U.call(parts.box, "SetText", U.text(value))
  value = nil
  if not okS then
    log(self, "ERROR", "paste: the field did not take the text")
    return false
  end
  U.focus_field(spec and U.valid(spec.focusBack) and spec.focusBack or nil, parts.box)
  log(self, "INFO", "pasted from the clipboard into the field")
  return true
end

-- The remove button: the card's onRemove(id) runs (it never sees the field), and the entry closes when it says so.
function Field:_remove()
  local spec = self.spec
  if not (spec and spec.onRemove) then return false end
  local ok, close = pcall(spec.onRemove, spec.id)
  if not ok then
    log(self, "ERROR", "remove callback for " .. spec.id .. " raised: " .. tostring(close))
    return false
  end
  if close == true then self:_force_close("remove") end
  return true
end

-- The keyboard route to the remove button (Delete, live round 14): the same press as a click, only when the entry has a
-- remove button. The card decides whether it acts (a confirm press).
function Field:remove()
  if not self.isOpenFlag then return false end
  for _, e in ipairs(self.parts and self.parts.buttons or {}) do
    if e.action == "remove" then return self:_remove() end
  end
  return false
end

function Field:escape()
  if not self.isOpenFlag then return false end
  return self:_force_close("escape")
end

local function act(self, e)
  if e.action == "save" then return self:enter() end
  if e.action == "back" then return self:_force_close("button") end
  if e.action == "remove" then return self:_remove() end
  return false
end

function Field:tick(now)
  if not self.isOpenFlag then return end
  local ok, err = pcall(function()
    local p = self.parts
    if not p or p.worldAddr ~= U.world_addr() then return self:_force_close("map change") end
    if not U.valid(p.box) then return self:_force_close("widget lost") end
    if self.opts.idleSeconds and now - (self.openedAt or now) >= self.opts.idleSeconds then return self:_force_close("idle") end
    for _, e in ipairs(p.buttons) do
      local okP, pressed = U.call(e.btn, "IsPressed")
      if okP then
        if pressed == true and not e.was then
          e.was = true
          if self.ctx.claim and not self.ctx.claim() then return end   -- the mouse bind already acted on this click
          return act(self, e)
        elseif pressed ~= true then
          e.was = false
        end
      end
    end
    -- The text box's own Slate widget forwards focus to the inner text field, so HasKeyboardFocus is false while the
    -- player types: HasFocusedDescendants says the inner field has it. Focus is taken back only when neither holds it.
    if U.field_focused(p.box) == false then
      local root = self.spec and U.valid(self.spec.focusBack) and self.spec.focusBack or nil
      p.focusRetakes = (p.focusRetakes or 0) + 1
      if p.focusRetakes == 1 then log(self, "INFO", "the field had no keyboard focus (" .. U.focus_owner(root) .. " had it), taken back") end
      U.focus_field(root, p.box)
    end
  end)
  if not ok then
    log(self, "ERROR", "tick failed: " .. tostring(err))
    self:_force_close("error")
  end
end

-- A click (the mouse bind) on one of the entry's buttons. Returns true when it acted.
function Field:click()
  if not self.isOpenFlag then return false end
  local list = {}
  for _, e in ipairs(self.parts.buttons) do list[#list + 1] = e.btn end
  local i = Layout.pick(list)
  local e = i and self.parts.buttons[i]
  if not e then return false end
  e.was = true    -- the press poll does not act on the same click again
  if self.ctx.claim and not self.ctx.claim() then return true end
  return act(self, e)
end

return Field
