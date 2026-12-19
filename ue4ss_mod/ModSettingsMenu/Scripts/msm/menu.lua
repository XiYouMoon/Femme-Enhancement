-- msm.menu: the menu card ("Bar menu" design): the home list of mods, a mod's page, the menu's own page, and the entry
-- page of a secret or text row inside the same card.
--
-- One centred card over a dim: a header (a breadcrumb, the page title, Close or Back with Esc, a status tag with a dot
-- and one sentence), the rows, and a footer with one line about the selected row and the keys that work now. The entry
-- page replaces the rows inside the same card (two pages, one visible), so nothing ever overlaps. A page longer than the
-- card scrolls: the selected row is always inside the window, and a slim scroll bar at the card's right edge shows how
-- much of the page the window holds and where it is (hidden when every row fits).
--
-- Row types (ModSettingsMenu.rows): header, switch, choice, slider, text, secret, button, info, hotkey, plus "link" (a
-- home row, or the way to the menu's own page). One selected row in the accent colour: the arrows, a mouse hover and a
-- click all move it. Changes apply at once. Lua cannot bind UMG delegates, so the row buttons are polled each tick
-- (IsHovered moves the selection, an IsPressed edge acts), and the left mouse button is also bound so a quick click is
-- never missed (ctx.claim stops a double). In the bar the game keeps the mouse, so our own layout mirror finds the row
-- under the cursor and our own cursor is drawn (ui.layout, ui.cursor).
--
-- The host owns values, checks and the mods' mailboxes. This file only draws and turns input into host calls:
--   host:view_rows(view) host:value(rec, row) host:change(rec, row, v) host:button(rec, row) host:secret(rec, row, text)
--   host:remove(rec, row) host:conflict(rec, row, key) host:t(rec, label) host:secret_state(rec, id) host:row_status(rec, id)
--   host:page_status(rec) host:accent(rec) host:enter_view(view) host:leave_view(view, reason)
local U = require("ModSettingsMenu.ui.ue")
local Hold = require("ModSettingsMenu.ui.hold")
local Look = require("ModSettingsMenu.ui.look")
local Hotkeys = require("ModSettingsMenu.ui.hotkeys")
local Field = require("ModSettingsMenu.ui.field")
local Layout = require("ModSettingsMenu.ui.layout")
local Cursor = require("ModSettingsMenu.ui.cursor")
local R = require("ModSettingsMenu.rows")

local Menu = {}
Menu.__index = Menu

Menu.LIST_BUDGET = 503                 -- design px of rows the card shows at 720p (the rest scrolls)
Menu.ITEM_PX = { header = 30, row = 36, line = 29, infoLine = 22 }
-- The scroll bar, in design px: its width, the edge of the card it keeps and the gap to the rows (edge + width + gap is
-- the 18 px the rows always kept from the card's right edge, so the rows never change width), and the smallest share of
-- its rail the thumb takes (a very long page keeps a thumb that can be seen).
Menu.BAR = { width = 4, edge = 6, gap = 8, minThumb = 0.08, weight = 1000 }
-- The footer help, in design px. The card was tuned for a help of FREE_LINES lines. Every line past that takes its height
-- from the rows, so the card keeps fitting the window (live round 23: a three line Japanese help pushed the card's top
-- edge out of a 1280 x 720 window). A help past the free lines also leaves a small MARGIN (the card was already full). WIDTH is the card (740) less its edge (3) and the footer's side padding (52).
-- The line count is a word wrap like Slate's: WRAP px of room (live, a line of 680 px fit and one of 681 did not), each
-- word on the line where it fits whole. Letter widths in em, measured on the help lines of the round 23 and 24 frames
-- (English and German, every measured line within 1.5 percent): a space 0.18, narrow letters (i l j t f r I and marks)
-- 0.31, m and w 0.81, other capitals 0.50, other letters 0.48, Japanese, Chinese and Korean 1.0. SCALE leans a little to
-- more lines (a line too many costs one row, a line too few cut the card's edge in round 24, German "Voice" help).
-- FREE_LINES is one since live round 25: a list filled to its budget (the voice rows and a key's status line) with a one
-- line help already made the card 718 px tall, so a second line put its top bar 12 px above the window.
-- What the design numbers still miss (a status sentence of two or three lines, a font drawn taller) the menu measures
-- (Menu:_keep_inside).
Menu.HELP = { px = 17, width = 685, wrap = 680, scale = 1.02, freeLines = 1, linePx = 25, margin = 10,
  em = { space = 0.18, narrow = 0.31, broad = 0.81, capital = 0.50, letter = 0.48, wide = 1.0 }, minBudget = 144 }
Menu.REMOVE_CONFIRM_SECONDS = 8        -- the second press of Remove must come within this long
Menu.WAIT_SECONDS = 15                 -- "Checking..." or "Removing..." at most this long when the mod never answers
Menu.SLIDER_REST = 0.4                 -- a slider's change is sent once the keys rested this long

local TONE = { ok = "green", warn = "amber", bad = "red", busy = "grey" }
Menu.TONE = TONE

-- How many lines the footer help takes once it wraps at the card's width: an estimate from the text (Slate's own answer
-- comes a frame late and not at all offline). A word wrap with the letter widths of HELP.em. Japanese and Chinese may
-- break after any letter, Korean and the rest only at a space. A word longer than a line breaks inside. Every line break
-- of the text starts a new line.
local NARROW = {}
for _, c in utf8.codes("iljtfrI!.,:;'()|-\"") do NARROW[c] = true end
local BROAD = { [109] = true, [119] = true, [77] = true, [87] = true }   -- m w M W

local function letter_px(c)
  local H = Menu.HELP
  local em = H.em
  local e
  if c == 32 then e = em.space
  elseif c >= 0x2E80 then e = em.wide
  elseif NARROW[c] then e = em.narrow
  elseif BROAD[c] then e = em.broad
  elseif (c >= 65 and c <= 90) or (c >= 0xC0 and c <= 0xDE and c ~= 0xD7) then e = em.capital
  else e = em.letter end
  return e * H.px * H.scale
end

-- Japanese and Chinese letters (and their marks) break anywhere, Hangul only at spaces like Latin words.
local function breaks_anywhere(c)
  return c >= 0x2E80 and not (c >= 0x1100 and c <= 0x11FF) and not (c >= 0xAC00 and c <= 0xD7AF) and not (c >= 0x3130 and c <= 0x318F)
end

local function wrap_count(para)
  local room = Menu.HELP.wrap
  local lines, line, word, gap = 1, 0, 0, 0
  local function place()
    if word <= 0 then return end
    if line > 0 and line + gap + word > room then
      lines, line = lines + 1, 0
    elseif line > 0 then
      line = line + gap
    end
    line = line + word
    while line > room do           -- a word longer than a line breaks inside it
      lines, line = lines + 1, line - room
    end
    word, gap = 0, 0
  end
  for _, c in utf8.codes(para) do
    if c == 32 then
      place()
      gap = gap + letter_px(c)
    elseif breaks_anywhere(c) then
      place()
      word = letter_px(c)
      place()
    else
      word = word + letter_px(c)
    end
  end
  place()
  return lines
end

function Menu.help_lines(text)
  local lines = 0
  for para in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
    local ok, n = pcall(wrap_count, para)
    if not ok then n = math.max(1, math.ceil(#para * Menu.HELP.em.letter * Menu.HELP.px / Menu.HELP.wrap)) end
    lines = lines + n
  end
  return lines
end

function Menu.new(ctx, host)
  return setmetatable({ ctx = ctx, host = host, isOpenFlag = false, page = "list", view = nil, sel = 1, winTop = 1,
    field = Field.new(ctx), pending = {}, removing = {}, removeArm = nil, opts = { zOrder = 9100, leaseSeconds = 20,
    lockReason = "ModSettingsMenu" } }, Menu)
end

local function log(self, level, text) pcall(self.ctx.log, level, "menu: " .. text) end
function Menu:isOpen() return self.isOpenFlag end
function Menu:isCapturing() return self.isOpenFlag and self.capturing ~= nil end
function Menu:fieldOpen() return self.field:isOpen() end

local function t(self, id, vars) return self.ctx.strings.t(id, vars) end

-- ASCII only words go upper case (Lua's upper would break other scripts).
local function caps(s)
  s = tostring(s or "")
  if s:find("[\128-\255]") then return s end
  return s:upper()
end
Menu.caps = caps

local function cut(s, n)
  s = tostring(s or "")
  if #s <= n then return s end
  local out = s:sub(1, n)
  -- never cut inside a UTF-8 character
  while #out > 0 and out:byte(#out) >= 0x80 and out:byte(#out) < 0xC0 do out = out:sub(1, #out - 1) end
  if #out > 0 and out:byte(#out) >= 0xC0 then out = out:sub(1, #out - 1) end
  return out .. "..."
end
Menu.cut = cut

function Menu:_guard(name, fn, ...)
  local ok, a, b = pcall(fn, self, ...)
  if ok then return a, b end
  log(self, "ERROR", name .. " failed: " .. tostring(a))
  self:_force_close("error")
  pcall(function() self.ctx.notice:showId("ui.error") end)
  return false, "error"
end

------------------------------------------------------------------------------------------------------------------------
-- What the current view shows
------------------------------------------------------------------------------------------------------------------------
function Menu:_rec() return self.view and self.view.rec or nil end
function Menu:_tr(label) return self.host:t(self:_rec(), label) end

-- The rows shown now (the host filters hidden rows and adds the links).
function Menu:_rows() return self.rows or {} end

local function selectable(row) return row ~= nil and R.SELECTABLE[row.type] ~= false and row.type ~= "header" and row.type ~= "info" end
Menu.selectable = selectable

function Menu:_value(row)
  if row.type == "slider" and self.pending[row.id] then return self.pending[row.id].value end
  return self.host:value(self:_rec(), row)
end

function Menu:_slider_text(row, v)
  local s = tostring(v)
  if type(v) == "number" and v ~= math.floor(v) then s = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "") end
  if row.unit then s = s .. tostring(row.unit) end
  return s
end

-- The secret row's state: add, busy, refused, saved (plus its words).
function Menu:_secret(row)
  local rec = self:_rec()
  local st = self.host:secret_state(rec, row.id) or {}
  local waiting = self.pending[row.id]
  if self.removing[row.id] and self.ctx.now < self.removing[row.id] then return "busy", t(self, "secret.removing") end
  if (waiting and self.ctx.now < waiting.untilAt) or st.busy then
    return "busy", st.busy and st.busyText and self:_tr(st.busyText) or t(self, "secret.busy")
  end
  if st.refused then return "refused", t(self, "secret.refused") end
  if st.saved then
    if type(st.last4) == "string" and st.last4 ~= "" then return "saved", t(self, "secret.savedEnds", { last4 = st.last4 }) end
    return "saved", t(self, "secret.saved")
  end
  return "add", row.addLabel and self:_tr(row.addLabel) or t(self, "secret.add")
end

-- The plain words of a row's value.
function Menu:_display(row)
  local k = row.type
  if k == "secret" then local _, words = self:_secret(row) return words end
  if k == "button" then return row.button and self:_tr(row.button) or t(self, "btn.go") end
  if k == "info" then return row.text and self:_tr(row.text) or "" end
  if k == "link" then return row.statusText or "" end
  if k == "hotkey" then
    if self.capturing == row.id then return t(self, "hotkey.press") end
    local v = self:_value(row)
    return v and Hotkeys.label(v) or "-"
  end
  local v = self:_value(row)
  if k == "switch" then return t(self, v and "value.on" or "value.off") end
  if k == "slider" then return self:_slider_text(row, v) end
  if k == "text" then
    if v == nil or v == "" then return row.emptyLabel and self:_tr(row.emptyLabel) or t(self, "text.notSet") end
    return cut(v, 40)
  end
  if k == "choice" then
    for _, c in ipairs(R.choices(row)) do
      if c.value == v then return self:_tr(c.label) end
    end
    if row.display ~= nil then return self:_tr(row.display) end
  end
  if v == nil then return "" end
  return tostring(v)
end

function Menu:_hotkey_action(row) return self:_tr(row.label) end

-- The footer line about the selected row (or the entry page, or the key being changed), or a flash for its time.
function Menu:_flashing()
  return self.flashText ~= nil and self.flashUntil ~= nil and self.ctx.now < self.flashUntil
end

function Menu:_help()
  if self:_flashing() then return self.flashText end
  return self:_row_help()
end

-- The footer line under any flash: the selected row's help (or the entry page's, or the key being changed).
function Menu:_row_help()
  if self.page == "entry" then
    local row = self.entryRow
    if row and (row.entryHelp or row.help) then return self:_tr(row.entryHelp or row.help) end
    return t(self, row and row.type == "secret" and "secret.help" or "text.help")
  end
  local row = self:_rows()[self.sel]
  if not row then
    if self.view and self.view.kind == "home" then return t(self, "home.help") end
    return ""
  end
  if self.capturing == row.id then return t(self, "help.capture", { action = self:_hotkey_action(row) }) end
  if row.type == "choice" then
    local v = self:_value(row)
    for _, c in ipairs(R.choices(row)) do
      if c.value == v and c.help then return self:_tr(c.help) end
    end
  end
  if row.problem then return row.problem end
  if row.help then return self:_tr(row.help) end
  if row.disabled then return t(self, "row.disabled") end
  if self.view and self.view.kind == "home" then return t(self, "home.help") end
  return ""
end

------------------------------------------------------------------------------------------------------------------------
-- Building the card
------------------------------------------------------------------------------------------------------------------------
local function hints_main(tt, back)
  return { { caps = { "Up", "Down" }, word = tt("hint.move") }, { caps = { "Left", "Right" }, word = tt("hint.change") },
    { caps = { "Enter" }, word = tt("hint.select") }, { caps = { "Esc" }, word = tt(back and "btn.back" or "btn.close") },
    { caps = { tt("cap.mouse") }, word = tt("hint.click") } }
end
local function hints_home(tt)
  return { { caps = { "Up", "Down" }, word = tt("hint.move") }, { caps = { "Enter" }, word = tt("hint.open") },
    { caps = { "Esc" }, word = tt("btn.close") }, { caps = { tt("cap.mouse") }, word = tt("hint.click") } }
end
local function hints_entry(tt, removable)
  local list = { { caps = { "Ctrl", "V" }, word = tt("hint.paste") }, { caps = { "Enter" }, word = tt("btn.save") } }
  if removable then list[#list + 1] = { caps = { "Delete" }, word = tt("btn.remove") } end
  list[#list + 1] = { caps = { "Esc" }, word = tt("btn.back") }
  list[#list + 1] = { caps = { tt("cap.mouse") }, word = tt("hint.click") }
  return list
end
local function hints_capture(tt)
  return { { caps = { tt("cap.anyKey") }, word = tt("hint.setIt") }, { caps = { "Esc" }, word = tt("hint.cancel") } }
end
Menu.hints_main, Menu.hints_home, Menu.hints_entry, Menu.hints_capture = hints_main, hints_home, hints_entry, hints_capture

-- One row: the accent bar, the marker, the label and the value parts of its type. Returns the row parts.
function Menu:_build_row(K, row)
  local r = { row = row }
  if row.type == "info" then
    local v = K.vbox("Info")
    r.label = K.text(self:_tr(row.label), 18, "cream", { name = "Label" })
    K.add_v(v, r.label, { 10, 4, 10, 0 })
    r.val = K.text(self:_display(row), 16, "muted", { name = "InfoText", wrap = true })
    K.add_v(v, r.val, { 10, 2, 10, 4 })
    r.widget = v
    return r
  end
  r.bg = K.border("accent", 0, 10, 0, 10, 0, 4, "Row")
  local h = K.hbox("RowBox")
  K.set_child(r.bg, h, Look.FILL, Look.CENTER)
  r.marker = K.size(9, 14, K.border("white", 1, 0, 0, 0, 0, nil, "Marker"))
  K.add_h(h, r.marker, { 0, 0, 10, 0 })
  r.label = K.text(self:_tr(row.label), 20, "cream", { name = "Label" })
  K.add_h(h, r.label, { 0, 0, 16, 0 }, true)
  local v = K.hbox("Value")
  K.add_h(h, v)
  local k = row.type
  if k == "choice" then
    r.lt = K.text("<", 18, "accentText")
    r.val = K.text("", 18, "cream", { name = "Val" })
    r.gt = K.text(">", 18, "accentText")
    K.add_h(v, r.lt, { 0, 0, 8, 0 })
    K.add_h(v, r.val)
    K.add_h(v, r.gt, { 8, 0, 0, 0 })
  elseif k == "switch" then
    local edge, inner = K.outline("swEdge", 1, 1.5, "black", 0, { 0, 0, 0, 0 }, 4)
    local sw = K.hbox("Switch")
    K.set_child(inner, sw)
    r.swEdge = edge
    r.onB = K.border("accent", 1, 11, 2, 11, 2, 2, "On")
    r.onT = K.text(t(self, "value.on"), 15, "white")
    K.set_child(r.onB, r.onT, Look.CENTER, Look.CENTER)
    r.offB = K.border("swOff", 1, 11, 2, 11, 2, 2, "Off")
    r.offT = K.text(t(self, "value.off"), 15, "white")
    K.set_child(r.offB, r.offT, Look.CENTER, Look.CENTER)
    K.add_h(sw, r.onB)
    K.add_h(sw, r.offB)
    K.add_h(v, edge)
  elseif k == "slider" then
    r.val = K.text("", 18, "cream", { name = "Val" })
    K.add_h(v, r.val, { 0, 0, 12, 0 })
    local track = K.hbox("Track")
    r.fill = K.border("accent", 1, 0, 0, 0, 0, 2, "Fill")
    r.fillSize = K.size(1, 6, r.fill)
    r.restSize = K.size(1, 6, K.border("swOff", 1, 0, 0, 0, 0, 2, "Rest"))
    K.add_h(track, r.fillSize)
    K.add_h(track, r.restSize)
    K.add_h(v, track)
  elseif k == "text" then
    r.val = K.text("", 18, "cream", { name = "Val" })
    K.add_h(v, r.val)
  elseif k == "secret" then
    r.keyText = K.text("", 18, "cream", { name = "SecretState" })
    K.add_h(v, r.keyText, { 0, 0, 8, 0 })
    r.pill = K.border("accent", 1, 14, 3, 14, 3, 4, "Pill")
    r.pillText = K.text("", 17, "white")
    K.set_child(r.pill, r.pillText, Look.CENTER, Look.CENTER)
    K.add_h(v, r.pill)
  elseif k == "button" then
    local edge, inner = K.outline("olEdge", 1, 1.5, "black", 0, { 14, 2, 14, 2 }, 4)
    r.olEdge, r.olInner = edge, inner
    r.olText = K.text(self:_display(row), 17, "cream")
    K.set_child(inner, r.olText, Look.CENTER, Look.CENTER)
    K.add_h(v, edge)
  elseif k == "hotkey" then
    local edge, inner = K.outline("capEdge", 1, 1.5, "capBg", 1, { 10, 1, 10, 1 }, 4, 3)
    r.capEdge, r.capInner = edge, inner
    r.capText = K.text("", 17, "cream")
    K.set_child(inner, r.capText, Look.CENTER, Look.CENTER)
    local sized = K.size(nil, nil, edge)
    K.min_width(sized, 46)
    K.add_h(v, sized)
  elseif k == "link" then
    local dotSize, dot = K.dot("grey", 9)
    r.dotSize, r.dot = dotSize, dot
    K.add_h(v, dotSize, { 0, 0, 8, 0 })
    r.val = K.text("", 16, "muted", { name = "LinkStatus" })
    K.add_h(v, r.val, { 0, 0, 12, 0 })
    r.gt = K.text(">", 18, "accentText")
    K.add_h(v, r.gt)
  end
  r.button = K.button(K.size(nil, 36, r.bg))
  r.widget = r.button
  r.was, r.hovered = false, false
  return r
end

-- A line under a row (the row's status from the mod): a dot and a sentence.
function Menu:_build_line(K)
  local h = K.hbox("Line")
  local dotSize, dot = K.dot("grey", 9)
  K.add_h(h, dotSize, { 0, 0, 10, 0 })
  local tb = K.text("", 17, "grey", { name = "LineText" })
  K.add_h(h, tb, nil, true)
  local wrap = K.size(nil, nil, h)
  return { box = wrap, dot = dot, text = tb }
end

function Menu:_build()
  local ctx = self.ctx
  local tt = function(id, vars) return t(self, id, vars) end
  local b, err = U.new_user_widget("MSMMenu")
  if not b then error(err) end
  local K = Look.kit(b, U.ui_scale(), U.game_font(ctx.fontPath), Look.palette(self.host:accent(self:_rec())))
  local canvas = b.new("CanvasPanel", "Canvas")
  U.set(b.tree, "RootWidget", canvas)
  Look.dim(K, canvas, 0.55)
  local cardSize, col = K.card(740)
  K.place_center(canvas, cardSize)
  local parts = { widget = b.widget, rows = {}, K = K, worldAddr = 0, items = {} }

  -- Header: the breadcrumb, the title, Close or Back with Esc, the status tag and its sentence.
  local head = K.border("black", 0, 26, 12, 26, 12, nil, "Head")
  local hv = K.vbox("HeadRows")
  K.set_child(head, hv, Look.FILL, Look.CENTER)
  parts.crumb = K.text("", 14, "muted", { name = "Crumb", spacing = 120 })
  K.add_v(hv, parts.crumb, { 0, 0, 0, 2 })
  local titleRow = K.hbox("TitleRow")
  parts.title = K.text("", 30, "accentText", { name = "Title" })
  K.add_h(titleRow, parts.title, nil, false, Look.END)
  parts.version = K.text("", 14, "faint", { name = "Version" })
  K.add_h(titleRow, parts.version, { 10, 0, 0, 4 }, true, Look.END)
  local closeBox = K.hbox("Close")
  parts.closeWord = K.text(tt("btn.close"), 15, "muted")
  K.add_h(closeBox, parts.closeWord, { 0, 0, 6, 0 })
  K.add_h(closeBox, (K.cap("Esc")))
  parts.closeBtn = { button = K.button(closeBox), was = false }
  K.add_h(titleRow, parts.closeBtn.button, nil, false, Look.CENTER)
  K.add_v(hv, titleRow)
  local statusRow = K.hbox("Status")
  local tagEdge, tagInner = K.outline("grey", 0.45, 1, "tagBg", 1, { 10, 3, 12, 3 }, 4)
  local tagRow = K.hbox("Tag")
  K.set_child(tagInner, tagRow)
  local dotSize, dot = K.dot("grey", 11)
  K.add_h(tagRow, dotSize, { 0, 0, 8, 0 })
  parts.tagText = K.text("", 17, "grey", { name = "TagText" })
  K.add_h(tagRow, parts.tagText)
  parts.tagEdge, parts.tagDot = tagEdge, dot
  K.add_h(statusRow, tagEdge)
  parts.statusLine = K.text("", 17, "cream", { name = "StatusLine", wrap = true })
  K.add_h(statusRow, parts.statusLine, { 12, 0, 0, 0 }, true)
  parts.statusRow = statusRow
  K.add_v(hv, statusRow, { 0, 8, 0, 0 })
  K.add_v(col, head)
  K.add_v(col, K.rule())

  -- The rows.
  local list = K.border("black", 0, 18, 6, Menu.BAR.edge, 6, nil, "List")
  local lh = K.hbox("ListBody")
  K.set_child(list, lh, Look.FILL, Look.START)
  local lv = K.vbox("ListRows")
  K.add_h(lh, lv, nil, true, Look.START)
  parts.bar = K.scrollbar(Menu.BAR.width)
  K.add_h(lh, parts.bar.box, { Menu.BAR.gap, 0, 0, 0 }, false, Look.FILL)
  for i, row in ipairs(self:_rows()) do
    if row.type == "header" then
      local gh = K.hbox("Group")
      local label = K.text(caps(self:_tr(row.label)), 14, "accentSoft", { spacing = 160 })
      K.add_h(gh, label, nil, false)
      K.add_h(gh, K.rule(), { 10, 0, 0, 0 }, true)
      local header = K.size(nil, 27, gh)
      K.add_v(lv, header, { 10, 3, 10, 0 })
      parts.rows[i] = { row = row, widget = header, label = label }
      parts.items[#parts.items + 1] = { kind = "header", w = header, i = i }
    else
      local ok, r = pcall(self._build_row, self, K, row)
      if ok then
        K.add_v(lv, r.widget)
        parts.rows[i] = r
        local px = Menu.ITEM_PX.row
        if row.type == "info" then
          local text = self:_display(row)
          px = Menu.ITEM_PX.infoLine * (1 + math.max(1, math.ceil(#text / 70)))
        end
        parts.items[#parts.items + 1] = { kind = "row", w = r.widget, i = i, px = px }
        local line = self:_build_line(K)
        K.add_v(lv, line.box, { 34, 2, 10, 2 })
        r.line = line
        parts.items[#parts.items + 1] = { kind = "line", w = line.box, i = i }
      else
        log(self, "WARN", "row " .. tostring(row.id) .. " left out: " .. tostring(r))
        parts.rows[i] = { row = row, broken = true }
      end
    end
  end
  parts.list = list
  K.add_v(col, list)

  -- The entry page of a secret or text row: steps, the field, a note, Save, Back and Remove. Built once, shown instead
  -- of the rows.
  local entry = K.border("black", 0, 34, 22, 34, 4, nil, "Entry")
  local env = K.vbox("EntryRows")
  K.set_child(entry, env, Look.FILL, Look.START)
  parts.steps = {}
  for n = 1, 3 do
    local stepRow, stepText = K.step(n, "")
    parts.steps[n] = { row = stepRow, text = stepText }
    K.add_v(env, stepRow, { 0, 0, 0, 10 })
  end
  local field = Field.build_field(K, { masked = false, sizePx = 22 })
  if field then
    local fEdge, fInner = K.outline("accent", 1, 2, "fieldBg", 1, { 12, 0, 12, 0 }, 4)
    K.set_child(fInner, K.size(nil, 48, field), Look.FILL, Look.CENTER)
    K.add_v(env, fEdge, { 0, 8, 0, 0 })
    parts.field = field
  else
    log(self, "WARN", "text field not built: the entry page stays off")
  end
  parts.note = K.text("", 15, "muted", { name = "Note", wrap = true })
  K.add_v(env, parts.note, { 0, 8, 0, 0 })
  local btnRow = K.hbox("EntryButtons")
  parts.saveBtn = K.card_button(tt("btn.save"))
  parts.backBtn2 = K.card_button(tt("btn.back"))
  K.style_card_button(parts.saveBtn, true)
  K.style_card_button(parts.backBtn2, false)
  K.add_h(btnRow, parts.saveBtn.button)
  K.add_h(btnRow, parts.backBtn2.button, { 14, 0, 0, 0 })
  K.add_h(btnRow, K.text("", 15, "muted", { name = "BtnGap" }), nil, true)
  parts.removeBtn = K.card_button(tt("btn.remove"))
  K.style_card_button(parts.removeBtn, false)
  K.add_h(btnRow, parts.removeBtn.button, { 28, 0, 0, 0 })
  K.add_v(env, btnRow, { 0, 22, 0, 14 }, Look.FILL)
  parts.entry = entry
  K.add_v(col, entry)

  -- Footer: one line about the selected row, then the keys that work now.
  local foot = K.border("foot", 1, 26, 10, 26, 12, 6, "Foot")
  local fv = K.vbox("FootRows")
  K.set_child(foot, fv, Look.FILL, Look.CENTER)
  K.add_v(col, K.rule())
  parts.help = K.text("", 17, "cream", { name = "Help", wrap = true })
  K.add_v(fv, parts.help, { 0, 0, 0, 8 })
  local back = self.view and self.view.back ~= nil
  parts.hintsMain = K.hints(hints_main(tt, back))
  parts.hintsHome = K.hints(hints_home(tt))
  parts.hintsEntry = K.hints(hints_entry(tt, false))
  parts.hintsEntryRemove = K.hints(hints_entry(tt, true))
  parts.hintsCapture = K.hints(hints_capture(tt))
  for _, h in ipairs({ parts.hintsMain, parts.hintsHome, parts.hintsEntry, parts.hintsEntryRemove, parts.hintsCapture }) do
    K.add_v(fv, h, nil, Look.START)
  end
  K.add_v(col, foot)

  -- Our own cursor above the card, shown only while the game hides the system one (ui.cursor, live round 16).
  parts.cursor = Cursor.build(b, canvas, K.k, function(l, text) log(self, l, text) end)

  U.focusable(b.widget)
  local okV = U.call(b.widget, "AddToViewport", self.opts.zOrder)
  if not okV then U.remove(b.widget) error("AddToViewport failed") end
  parts.worldAddr = U.world_addr()
  return parts
end

------------------------------------------------------------------------------------------------------------------------
-- Showing a state
------------------------------------------------------------------------------------------------------------------------
function Menu:_refresh_row(i)
  local p = self.parts
  local r = p and p.rows[i]
  if not r or r.broken then return end
  local K, row = p.K, (self:_rows()[i] or r.row)   -- the row as the spec says now (a refresh in place keeps the widgets)
  r.row = row
  if row.type == "header" then K.set_text(r.label, caps(self:_tr(row.label))) return end
  if row.type == "info" then
    K.set_text(r.label, self:_tr(row.label))
    K.set_text(r.val, self:_display(row))
    self:_refresh_line(i)
    return
  end
  local sel = (i == self.sel) and self.page == "list"
  local off = row.disabled == true or row.problem ~= nil
  K.set_brush(r.bg, "accent", sel and 1 or 0)
  K.show(r.marker, sel)
  K.set_text(r.label, self:_tr(row.label))
  K.set_color(r.label, sel and "white" or (off and "faint" or "cream"))
  local k = row.type
  if k == "choice" then
    K.set_text(r.val, self:_display(row))
    K.set_color(r.val, sel and "white" or "cream")
    K.set_color(r.lt, sel and "white" or "accentText")
    K.set_color(r.gt, sel and "white" or "accentText")
  elseif k == "switch" then
    local on = self:_value(row) == true
    K.set_brush(r.swEdge, sel and "white" or "swEdge", sel and 0.7 or 1)
    if on then
      K.set_brush(r.onB, sel and "white" or "accent", 1)
      K.set_color(r.onT, sel and "accent" or "white")
      K.set_brush(r.offB, "black", 0)
      K.set_color(r.offT, sel and "white" or "faint", sel and 0.75 or 1)
    else
      K.set_brush(r.onB, "black", 0)
      K.set_color(r.onT, sel and "white" or "faint", sel and 0.75 or 1)
      K.set_brush(r.offB, sel and "white" or "swOff", 1)
      K.set_color(r.offT, sel and "accent" or "white")
    end
  elseif k == "slider" then
    local v = self:_value(row)
    K.set_text(r.val, self:_display(row))
    K.set_color(r.val, sel and "white" or "cream")
    local min, max = R.range(row)
    local frac = (tonumber(v) or min) - min
    frac = math.max(0, math.min(1, frac / (max - min)))
    local full = 120
    local a = math.max(1, math.floor(full * frac + 0.5))
    U.call(r.fillSize, "SetWidthOverride", K.px(a))
    U.call(r.restSize, "SetWidthOverride", K.px(math.max(1, full - a)))
    local nf, nr = Layout.get(r.fillSize), Layout.get(r.restSize)
    if nf then nf.wo = K.px(a) end
    if nr then nr.wo = K.px(math.max(1, full - a)) end
    Layout.version = (Layout.version or 0) + 1
    K.set_brush(r.fill, sel and "white" or "accent", 1)
  elseif k == "text" then
    local v = self:_value(row)
    K.set_text(r.val, self:_display(row))
    K.set_color(r.val, sel and "white" or ((v == nil or v == "") and "muted" or "cream"))
  elseif k == "secret" then
    local s, words = self:_secret(row)
    local pill = (s == "add" and words) or (s == "refused" and (row.newLabel and self:_tr(row.newLabel) or t(self, "secret.addNew"))) or nil
    K.show(r.pill, pill ~= nil)
    if pill then
      K.set_text(r.pillText, pill)
      K.set_brush(r.pill, sel and "white" or "accent", 1)
      K.set_color(r.pillText, sel and "accent" or "white")
    end
    local text = (s ~= "add") and words or ""
    K.show(r.keyText, text ~= "")
    K.set_text(r.keyText, text)
    K.set_color(r.keyText, sel and "white" or (s == "refused" and "red" or "cream"))
  elseif k == "button" then
    K.set_text(r.olText, self:_display(row))
    K.set_brush(r.olEdge, sel and "white" or "olEdge", 1)
    K.set_color(r.olText, off and "faint" or (sel and "accent" or "cream"))
  elseif k == "hotkey" then
    local waiting = self.capturing == row.id
    K.set_text(r.capText, self:_display(row))
    if waiting then
      K.set_brush(r.capEdge, sel and "white" or "accentText", 1)
      K.set_brush(r.capInner, sel and "white" or "accentDark", 1)
      K.set_color(r.capText, "accentText")
    else
      K.set_brush(r.capEdge, sel and "white" or "capEdge", 1)
      K.set_brush(r.capInner, sel and "accent" or "capBg", 1)
      K.set_color(r.capText, sel and "white" or "cream")
    end
  elseif k == "link" then
    local c = TONE[row.statusTone] or "grey"
    K.set_text(r.val, self:_display(row))
    K.set_color(r.val, sel and "white" or "muted")
    K.show(r.dotSize, row.statusTone ~= nil)
    K.set_brush(r.dot, c, 1)
    K.set_color(r.gt, sel and "white" or "accentText")
  end
  self:_refresh_line(i)
end

function Menu:_line_text(i)
  local row = self:_rows()[i]
  if not row or not row.id then return nil end
  local st = self.host:row_status(self:_rec(), row.id)
  if type(st) ~= "table" or st.text == nil then return nil end
  local text = self:_tr(st.text)
  if text == "" then return nil end
  return text, TONE[st.tone] or "cream"
end

function Menu:_refresh_line(i)
  local r = self.parts and self.parts.rows[i]
  if not (r and r.line) then return end
  local K = self.parts.K
  local text, c = self:_line_text(i)
  K.set_text(r.line.text, text or "")
  K.set_color(r.line.text, c or "cream")
  K.set_brush(r.line.dot, c or "cream", 1)
end

-- The scroll window: as many items as fit LIST_BUDGET from winTop, the selected row always inside. A header right
-- above the first row shown comes with it.
function Menu:_item_px(item)
  if item.kind == "header" then return Menu.ITEM_PX.header end
  if item.kind == "line" then return self:_line_text(item.i) and Menu.ITEM_PX.line or 0 end
  return item.px or Menu.ITEM_PX.row
end

-- The scroll bar's numbers for a window (shown: item index -> true): the design px of the rows and headers (never the result
-- lines, they come and go with the selection) above the window, in it and below it, and what the thumb is. nil when the
-- window holds the whole page. The thumb takes visible / total of the rail (at least BAR.minThumb), and its place goes with
-- how far the window has moved of all it can move.
function Menu:scroll_state(shown)
  local p = self.parts
  if not (p and p.items) then return nil end
  shown = shown or self.shown or {}
  local above, inside, below, started = 0, 0, 0, false
  for n, item in ipairs(p.items) do
    if item.kind ~= "line" then
      local px = self:_item_px(item)
      if shown[n] then inside, started = inside + px, true
      elseif started then below = below + px
      else above = above + px end
    end
  end
  local total = above + inside + below
  if total <= 0 or (above <= 0 and below <= 0) then return nil end
  local thumb = math.max(Menu.BAR.minThumb, math.min(1, inside / total))
  local pos = above / (above + below)
  return { total = total, visible = inside, above = above, below = below, thumb = thumb, pos = pos }
end

-- Draws the scroll bar for the window just worked out (only when it changed: a layout pass follows every change).
function Menu:_refresh_bar()
  local p = self.parts
  if not (p and p.bar) then return end
  local st = self:scroll_state()
  self.scroll = st
  local W = Menu.BAR.weight
  local key = "off"
  local a, s, b
  if st then
    s = math.floor(st.thumb * W + 0.5)
    a = math.floor((W - s) * st.pos + 0.5)
    b = W - s - a
    key = a .. "/" .. s .. "/" .. b
  end
  if key == p.barKey then return end
  p.barKey = key
  p.K.set_scrollbar(p.bar, st and a or false, s, b)
end

function Menu:_budget()
  local st = self.host:page_status(self:_rec())
  local H = Menu.HELP
  local extra = math.max(0, (self.helpLines or 0) - H.freeLines)
  local take = extra > 0 and (extra * H.linePx + H.margin) or 0
  return math.max(H.minBudget, Menu.LIST_BUDGET + ((st and st.text) and 0 or 40) - take - (self.fitTrim or 0))
end

-- The card as the layout mirror lays it out (ui\layout.lua: Slate's own size of every text, the paddings we set) must fit
-- the window. A taller card gives the difference to the list for as long as this view is shown (Menu:show starts again
-- at 0) and the window is worked out again, keeping its first row. Room is only ever taken, never given back while the
-- view is shown, so the list cannot swing between two windows. A text's new size comes a frame after it changed, so a
-- card can be too tall for one tick at most. Live round 25: a full list with a two line help, and a Local AI status of
-- three lines, put the card's top bar above a 720 px window.
Menu.FIT_SLACK = 0.5   -- design px a card may be over (a rounding)
Menu.FIT_ROUNDS = 6
function Menu:_keep_inside()
  local p = self.parts
  if self.page ~= "list" or not (p and p.list and p.items and #p.items > 0) then return end
  local vw, vh = Layout.viewport()
  if not vw then return end
  local k = (p.K and p.K.k) or 1
  -- The mirror lays the card out again at once after the window changed (hidden rows count nothing), so a few rounds
  -- here settle it in this tick even when the rows are drawn taller than their design numbers.
  for _ = 1, Menu.FIT_ROUNDS do
    local root = Layout.layout(Layout.get(p.list), vw, vh)
    if not (root and root.rect) then return end
    local excess = (root.rect.h - vh) / k
    if excess <= Menu.FIT_SLACK then return end
    local before = self:_budget()
    self.fitTrim = (self.fitTrim or 0) + math.ceil(excess)
    if self:_budget() >= before then return end   -- at the smallest list already
    log(self, "INFO", string.format("the card is %.1f px taller than the window: the list takes %d px less on this view", excess, self.fitTrim))
    self:_window(true)
  end
end

function Menu:_fit(top)
  local p = self.parts
  local used, shown, last, budget = 0, {}, 0, self:_budget()
  for n = top, #p.items do
    local item = p.items[n]
    local px = self:_item_px(item)
    if px > 0 then
      if used + px > budget and n > top then break end
      -- A header comes only with the row under it (never alone at the bottom of the window, live check L2).
      if item.kind == "header" and n > top then
        local nextItem = p.items[n + 1]
        if nextItem and nextItem.kind ~= "header" and used + px + self:_item_px(nextItem) > budget then break end
      end
      used = used + px
      shown[n] = true
      if item.kind ~= "line" then last = item.i end
    end
  end
  return shown, last
end

-- The item index of row i.
function Menu:_item_of(i)
  for n, item in ipairs(self.parts.items) do if item.kind ~= "line" and item.i == i then return n end end
  return 1
end

-- keepTop: the help's line count changed while the selection stayed (a "Saved." flash, its end, a value help). The window
-- then keeps its first row and only moves when the selected row would fall out: sliding back up there made the whole
-- list jump by a row under the player's eyes (live round 24, a one line flash after a three line help).
function Menu:_window(keepTop)
  local p = self.parts
  if not (p and p.items) or #p.items == 0 then return end
  local selItem = self:_item_of(self.sel)
  local top = math.max(1, math.min(self.winTop or 1, #p.items))
  if selItem < top then
    top = selItem
    if top > 1 and p.items[top - 1].kind == "header" then top = top - 1 end
  end
  local shown, last = self:_fit(top)
  while self.sel > last and top < selItem do
    top = top + 1
    shown, last = self:_fit(top)
  end
  -- Room left at the end: the window slides back up while everything still fits.
  while top > 1 and not keepTop do
    local s2, l2 = self:_fit(top - 1)
    if l2 < last or l2 < self.sel then break end
    top, shown = top - 1, s2
  end
  self.winTop = top
  self.shown = shown
  local K = p.K
  for n, item in ipairs(p.items) do
    local on = shown[n] == true
    if item.kind == "line" then on = on and self:_line_text(item.i) ~= nil end
    K.show(item.w, on, item.kind == "row" and selectable(self:_rows()[item.i]))
  end
  self:_refresh_bar()
end

function Menu:_refresh_head()
  local p = self.parts
  if not p then return end
  local K = p.K
  local view = self.view or {}
  local rec = view.rec
  local entry = self.page == "entry"
  local crumb = entry and (self.entryCrumb or "") or (view.crumb or "")
  K.set_text(p.crumb, crumb)
  K.show(p.crumb, crumb ~= "")
  K.set_text(p.title, entry and (self.entryTitle or "") or (view.title or ""))
  K.set_text(p.version, (rec and rec.spec and rec.spec.version and rec.spec.version ~= "") and ("v" .. rec.spec.version) or "")
  local back = self.page == "entry" or view.back ~= nil
  K.set_text(p.closeWord, t(self, back and "btn.back" or "btn.close"))
  local st = self.host:page_status(rec)
  local has = st ~= nil and (st.text ~= nil or st.tag ~= nil) and self.page == "list"
  K.show(p.statusRow, has)
  if has then
    local c = TONE[st.tone] or "grey"
    K.set_brush(p.tagEdge, c, 0.45)
    K.set_brush(p.tagDot, c, 1)
    local tag = st.tag and self:_tr(st.tag) or ""
    K.show(p.tagText, tag ~= "")
    K.set_text(p.tagText, tag)
    K.set_color(p.tagText, c)
    K.set_text(p.statusLine, st.text and self:_tr(st.text) or "")
  end
end

function Menu:_refresh_page()
  local p = self.parts
  if not p then return end
  local K = p.K
  local entry = self.page == "entry"
  local home = self.view and self.view.kind == "home"
  K.show(p.list, not entry, true)
  K.show(p.entry, entry, true)
  K.show(p.hintsMain, not entry and not home and not self.capturing)
  K.show(p.hintsHome, not entry and home)
  local removable = entry and self.entryRow and self.entryRow.type == "secret" and self.entryRow.remove == true
    and (self.host:secret_state(self:_rec(), self.entryRow.id) or {}).saved == true
  K.show(p.hintsEntry, entry and not removable)
  K.show(p.hintsEntryRemove, removable)
  K.show(p.hintsCapture, not entry and self.capturing ~= nil)
  K.show(p.removeBtn.button, removable, true)
  local armed = removable and self:_armed(self.entryRow.id)
  K.set_text(p.removeBtn.text, t(self, armed and "btn.removeConfirm" or "btn.remove"))
  K.style_card_button(p.removeBtn, armed)
  local help = self:_help()
  -- A longer help takes room from the list: the window is worked out again when the lines changed (a flash too).
  local lines = entry and self.helpLines or Menu.help_lines(help)
  -- A flash shorter than the help under it ("Saved." after a pick) keeps the footer as tall as that help, with empty
  -- lines, so the card, the list and the selected row stay exactly where they are (live round 24: the list jumped).
  if not entry and self:_flashing() then
    local under = Menu.help_lines(self:_row_help())
    if under > lines then
      help = help .. string.rep("\n", under - lines)
      lines = under
    end
  end
  K.set_text(p.help, help)
  self:_refresh_head()
  if lines ~= self.helpLines then
    self.helpLines = lines
    if p.items then self:_window(true) end
  end
end

-- keepTop: the same card refreshed in place (new values from the mod): the list keeps its first row (see _window).
function Menu:_refresh_all(keepTop)
  if not self.parts then return end
  for i = 1, #self:_rows() do self:_refresh_row(i) end
  self:_refresh_page()
  self:_window(keepTop)
end

------------------------------------------------------------------------------------------------------------------------
-- Views: open, switch, rebuild, close
------------------------------------------------------------------------------------------------------------------------
-- The row index to select: the given row id, else the first selectable row.
function Menu:_first(rowId)
  local rows = self:_rows()
  if rowId then for i, r in ipairs(rows) do if r.id == rowId and selectable(r) then return i end end end
  for i, r in ipairs(rows) do if selectable(r) then return i end end
  return 1
end

-- Shows a view (home, a page, the menu's own page). view: {kind, rec, title, crumb, back}. Builds the card again.
function Menu:show(view, rowId)
  local old = self.view
  self:_flush_sliders()   -- a slider moved less than SLIDER_REST ago still goes to its page's mod
  self.flashText, self.flashUntil = nil, nil   -- a footer line belongs to the view it was shown on (live round 19)
  if old and self.isOpenFlag and old.rec ~= view.rec then pcall(self.host.leave_view, self.host, old, "switch") end
  self.view = view
  self.page, self.capturing, self.entryRow = "list", nil, nil
  self.rebuildDue = nil
  self.pending = {}
  self.removeArm = nil
  self.rows = self.host:view_rows(view)
  self.sel = self:_first(rowId)
  self.winTop = 1
  self.fitTrim = 0   -- the room taken for this view's card (Menu:_keep_inside)
  if self.isOpenFlag then self:_rebuild() end
  if self.isOpenFlag and (not old or old.rec ~= view.rec) then pcall(self.host.enter_view, self.host, view) end
  return true
end

function Menu:open(view, rowId)
  if self.isOpenFlag then return self:show(view, rowId) end
  return self:_guard("open", function()
    local ctx, o = self.ctx, self.opts
    if ctx.closeOthers then ctx.closeOthers(self) end
    self.view = nil
    self:show(view, rowId)
    local okP, parts = pcall(self._build, self)
    if not okP then
      log(self, "ERROR", "build failed: " .. tostring(parts))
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
      self.parts = nil
      return false, "input hold failed"
    end
    self.hold = hold
    self.isOpenFlag = true
    self.mouse = nil
    self:_refresh_all()
    if ctx.notice and ctx.notice.handOver then pcall(ctx.notice.handOver, ctx.notice) end
    pcall(self.host.enter_view, self.host, self.view)
    log(self, "INFO", "opened")
    return true
  end)
end

-- The card again in place (new rows, a new view). The input hold stays, focus moves to the new card.
function Menu:_rebuild()
  self.rebuildDue = nil   -- built now from the current rows (and the entry closing below must not build again)
  if self.field:isOpen() then pcall(self.field._force_close, self.field, "rebuild") end
  local old = self.parts
  local parts = self:_build()
  self.parts = parts
  if old then pcall(U.remove, old.widget) end
  local pc, wbl = U.player_controller(), U.wbl()
  if pc and wbl then U.call(wbl, "SetInputMode_UIOnlyEx", pc, parts.widget, 0, false) end
  self:_refresh_all()
end

-- The host's data for the open view changed (a new spec, values, statuses). Rows that keep their ids and types are
-- refreshed in place, other changes build the card again.
function Menu:refresh(rec)
  if not self.isOpenFlag or not self.view then return end
  if rec and self.view.rec ~= rec and self.view.kind ~= "home" then return end
  return self:_guard("refresh", function()
    local rows = self.host:view_rows(self.view)
    local same = #rows == #self:_rows()
    if same then
      for i, r in ipairs(rows) do
        local o = self:_rows()[i]
        if r.id ~= o.id or r.type ~= o.type or (r.type == "info") ~= (o.type == "info") then same = false break end
      end
    end
    local selId = self:_rows()[self.sel] and self:_rows()[self.sel].id
    self.view.title = self.host:view_title(self.view)
    if not same and (self.page ~= "list" or self.capturing) then
      -- The entry page is open or a hotkey waits for its key: the card keeps the rows it was built for (its row
      -- widgets match them) and is built again once that ends (Menu:_settle).
      self.rebuildDue = true
      self:_refresh_all()
      return
    end
    self.rows = rows
    if not same then
      self.sel = self:_first(selId)
      self:_rebuild()
    else
      if self.sel > #rows then self.sel = self:_first() end
      self:_refresh_all(true)
    end
  end)
end

-- After the entry page closed or a hotkey stopped waiting: the rows that changed meanwhile, built now.
function Menu:_settle()
  if self.rebuildDue and self.isOpenFlag and self.page == "list" and not self.capturing then
    self.rebuildDue = nil
    return self:refresh()
  end
end

function Menu:_force_close(reason)
  self.closing = true
  if self.field:isOpen() then pcall(self.field._force_close, self.field, "menu " .. tostring(reason)) end
  self.closing = false
  local parts, hold, view = self.parts, self.hold, self.view
  local was = self.isOpenFlag
  self.isOpenFlag = false
  self.parts, self.hold = nil, nil
  self:_flush_sliders()
  self.page, self.capturing, self.entryRow = "list", nil, nil
  self.flashText, self.flashUntil = nil, nil
  self.removeArm = nil
  if parts then pcall(U.remove, parts.widget) end
  if hold then
    local ok, err = pcall(hold.release, hold)
    if not ok then log(self, "ERROR", "release raised: " .. tostring(err)) pcall(Hold.release_all) end
  end
  if was and view then pcall(self.host.leave_view, self.host, view, reason) end
  if was then log(self, "INFO", "closed (" .. tostring(reason) .. ")") end
  return true
end

function Menu:close(reason)
  if not self.isOpenFlag then return true end
  return self:_force_close(reason or "close")
end

-- A footer line for a few seconds while the card is open (notices go here while it is open, live round 9).
function Menu:flash(text, seconds)
  if not self.isOpenFlag then return false end
  self.flashText = tostring(text or "")
  self.flashUntil = self.ctx.now + (tonumber(seconds) or 6)
  if self.parts then pcall(self._refresh_page, self) end
  return true
end

------------------------------------------------------------------------------------------------------------------------
-- Input
------------------------------------------------------------------------------------------------------------------------
function Menu:_select(i)
  if i == self.sel or not self:_rows()[i] then return end
  local old = self.sel
  self.sel = i
  self:_refresh_row(old)
  self:_refresh_row(i)
  self:_refresh_page()
  self:_window()
end

function Menu:_move(d)
  if not self.isOpenFlag or self.page ~= "list" or self.capturing then return false end
  return self:_guard("move", function()
    local rows = self:_rows()
    local n = #rows
    if n == 0 then return false end
    local i = self.sel
    for _ = 1, n do
      i = ((i - 1 + d) % n) + 1
      if selectable(rows[i]) then break end
    end
    if selectable(rows[i]) then self:_select(i) end
    return true
  end)
end
function Menu:up() return self:_move(-1) end
function Menu:down() return self:_move(1) end

-- One change, handed to the host (it checks, saves and tells the mod). A refused value flashes why.
function Menu:_apply(row, v)
  local ok, why, vars = self.host:change(self:_rec(), row, v)
  if not ok then
    self:flash(t(self, why or "value.refused", vars), 4)
    return false
  end
  return true
end

function Menu:_flush_sliders()
  for id, p in pairs(self.pending) do
    if p.slider then
      self.pending[id] = nil
      if self.view then pcall(self.host.change, self.host, self.view.rec, p.row, p.value) end
    end
  end
end

-- Left and Right: a switch is drawn "On | Off", so Left moves to On and Right to Off (live round 14). A choice steps, a
-- slider steps by its step (sent once the keys rest, SLIDER_REST).
function Menu:_change(d)
  if not self.isOpenFlag or self.page ~= "list" or self.capturing then return false end
  return self:_guard("change", function()
    local row = self:_rows()[self.sel]
    if not row or row.disabled or row.problem then return false end
    if row.type == "switch" then
      local v = self:_value(row) == true
      local nv = d == -1
      if nv == v then return true end
      self:_apply(row, nv)
    elseif row.type == "choice" then
      local cs = R.choices(row)
      if #cs == 0 then return false end
      local v, at = self:_value(row), nil
      for k, c in ipairs(cs) do if c.value == v then at = k end end
      if not at then at = d > 0 and 0 or 1 end
      self:_apply(row, cs[((at - 1 + d) % #cs) + 1].value)
    elseif row.type == "slider" then
      local min, max, step = R.range(row)
      local v = tonumber(self:_value(row)) or min
      local nv = R.snap(math.max(min, math.min(max, v + d * step)), min, max, step)
      if nv == v then return true end
      self.pending[row.id] = { slider = true, row = row, value = nv, at = self.ctx.now }
    else
      return false
    end
    self:_refresh_row(self.sel)
    self:_refresh_page()
    return true
  end)
end
function Menu:left() return self:_change(-1) end
function Menu:right() return self:_change(1) end

-- The entry page for a secret or text row.
function Menu:_open_entry(row)
  local p = self.parts
  if not p then return false end
  if not p.field then
    pcall(function() self.ctx.notice:showId("field.cannotHide") end)
    return false
  end
  local secret = row.type == "secret"
  local K = p.K
  local label = self:_tr(row.label)
  self.entryCrumb = caps(self.view and self.view.title or "") .. "  >  " .. caps(label)
  K.set_text(p.crumb, self.entryCrumb)
  local title = row.entryTitle and self:_tr(row.entryTitle) or (secret and t(self, "secret.title", { label = label }) or label)
  for n = 1, 3 do
    local s = type(row.steps) == "table" and row.steps[n] or nil
    K.show(p.steps[n].row, s ~= nil)
    K.set_text(p.steps[n].text, s and self:_tr(s) or "")
  end
  local note = row.note and self:_tr(row.note) or (secret and t(self, "secret.lock") or "")
  K.set_text(p.note, note)
  K.show(p.note, note ~= "")
  local hint = row.placeholder and self:_tr(row.placeholder) or t(self, secret and "secret.hint" or "text.hint")
  self.page = "entry"
  self.entryRow = row
  self.entryTitle = title
  self.removeArm = nil
  self:_refresh_all()
  local buttons = { { btn = p.saveBtn.button, action = "save" }, { btn = p.backBtn2.button, action = "back" },
    { btn = p.closeBtn.button, action = "back" } }
  if secret and row.remove == true then buttons[#buttons + 1] = { btn = p.removeBtn.button, action = "remove" } end
  local current = (not secret) and self:_value(row) or nil
  local ok, why = self.field:open({
    id = row.id, box = p.field, masked = secret, text = current, hint = hint, focusBack = p.widget, buttons = buttons,
    maxChars = secret and 4096 or math.floor(R.num(row.max, R.LIMITS.text)),
    allowEmpty = not secret,   -- a text row can be emptied again (its default is empty text)
    onSubmit = function(id, text) return self:_submit(row, text) end,
    onRemove = function() return self:_remove_press(row) end,
    onClose = function() self:_show_list() end,
  })
  if not ok then
    log(self, "WARN", "entry not opened: " .. tostring(why))
    self.page, self.entryRow = "list", nil
    self:_refresh_all()
    pcall(function() self.ctx.notice:showId(why == "cannot mask" and "field.cannotHide" or "ui.error") end)
  end
  return ok
end

function Menu:_submit(row, text)
  if row.type == "secret" then
    self.pending[row.id] = { untilAt = self.ctx.now + Menu.WAIT_SECONDS }
    local ok = self.host:secret(self:_rec(), row, text)
    text = nil
    if not ok then self.pending[row.id] = nil end
    return ok
  end
  local okC, clean = R.check(row, text)
  text = nil
  if not okC then
    self:flash(t(self, "value.refused"), 4)
    return false
  end
  if clean == "" and (self:_value(row) or "") == "" then return true end   -- empty and still empty: nothing to send
  return self:_apply(row, clean)
end

-- The entry page closed (saved, Esc, Back, idle): the rows again, on the entry's row.
function Menu:_show_list()
  if self.closing or not self.isOpenFlag then return end
  if self.removeArm then self.flashText, self.flashUntil = nil, nil end
  self.removeArm = nil
  local row = self.entryRow
  self.page, self.entryRow = "list", nil
  if row then
    for i, r in ipairs(self:_rows()) do if r.id == row.id then self.sel = i end end
  end
  self:_refresh_all()
  self:_settle()
end

function Menu:_armed(id)
  local a = self.removeArm
  return a ~= nil and a.id == id and self.ctx.now < a["until"]
end

-- Remove on the entry page (the field is never read). The first press asks for a second one within
-- REMOVE_CONFIRM_SECONDS, the second tells the mod (onRemove) and closes the page.
function Menu:_remove_press(row)
  local st = self.host:secret_state(self:_rec(), row.id) or {}
  if not st.saved then return false end
  if not self:_armed(row.id) then
    self.removeArm = { id = row.id, ["until"] = self.ctx.now + Menu.REMOVE_CONFIRM_SECONDS }
    self:flash(t(self, "secret.removeAsk", { label = self:_tr(row.label) }), Menu.REMOVE_CONFIRM_SECONDS)
    self:_refresh_page()
    return false
  end
  self.removeArm = nil
  self.removing[row.id] = self.ctx.now + Menu.WAIT_SECONDS
  self.host:remove(self:_rec(), row)
  return true
end

-- The mod answered a removal.
function Menu:secretRemoved(rec, id)
  self.removing[id] = nil
  if self.isOpenFlag and self.view and self.view.rec == rec then pcall(self._refresh_all, self) end
end

-- The mod answered a secret (its onSecret said ok or not): the row stops waiting.
function Menu:secretAnswered(rec, id)
  self.pending[id] = nil
  if self.isOpenFlag and self.view and self.view.rec == rec then pcall(self._refresh_all, self) end
end

-- Opens the entry page of a secret row (page:openSecret).
function Menu:openEntry(rowId)
  if not self.isOpenFlag then return false end
  for i, r in ipairs(self:_rows()) do
    if r.id == rowId and (r.type == "secret" or r.type == "text") then
      self:_select(i)
      return self:_guard("entry", function() return self:_open_entry(r) end)
    end
  end
  return false
end

-- Starts waiting for a new hotkey.
function Menu:_capture(row)
  self.capturing = row.id
  if self.ctx.startCapture then pcall(self.ctx.startCapture) end
  self:_refresh_row(self.sel)
  self:_refresh_page()
  return true
end

function Menu:cancelCapture()
  if not self.capturing then return false end
  self.capturing = nil
  self:_refresh_all()
  self:_settle()
  return true
end

-- A key pressed while a hotkey waits (the UE4SS key name). A key another row or the menu uses is refused.
function Menu:captureKey(name)
  if not (self.isOpenFlag and self.capturing) then return false end
  return self:_guard("hotkey", function()
    local row
    for _, r in ipairs(self:_rows()) do if r.id == self.capturing then row = r end end
    if not row then self.capturing = nil return false end
    if self:_value(row) == name then
      self.capturing = nil
      self:_refresh_all()
      self:_settle()
      return true
    end
    local why, vars = self.host:conflict(self:_rec(), row, name)
    if why then
      self:flash(t(self, why, vars), 5)
      return false
    end
    self.capturing = nil
    self:_apply(row, name)
    self:_refresh_all()
    self:_settle()
    return true
  end)
end

-- Enter or a click on a row.
function Menu:_activate(i)
  local row = self:_rows()[i]
  if not row or not selectable(row) then return false end
  if row.problem then self:flash(row.problem, 5) return true end
  if row.disabled then self:flash(row.help and self:_tr(row.help) or t(self, "row.disabled"), 4) return true end
  local k = row.type
  if k == "link" then return self.host:follow(self.view, row) end
  if k == "secret" or k == "text" then return self:_open_entry(row) end
  if k == "hotkey" then return self:_capture(row) end
  if k == "button" then self.host:button(self:_rec(), row) return true end
  if k == "switch" then self:_apply(row, not (self:_value(row) == true)) return true end
  if k == "choice" then
    if row.enter == "button" then self.host:button(self:_rec(), row) return true end
    return self:_change(1)
  end
  if k == "slider" then return self:_change(1) end
  return false
end

function Menu:enter()
  if not self.isOpenFlag or self.page ~= "list" or self.capturing then return false end
  return self:_guard("activate", function() return self:_activate(self.sel) end)
end

-- Esc: stops waiting for a hotkey, goes back one view, else closes.
function Menu:escape()
  if self.capturing then return self:cancelCapture() end
  if self.view and self.view.back then return self.host:go_back(self.view) end
  return self:close("escape")
end

-- The header button (Close or Back).
function Menu:_head_button()
  if self.view and self.view.back then return self.host:go_back(self.view) end
  return self:close("button")
end

-- Which button the mouse is on: 0 for Close, i for row i, nil for none (Slate's hover, else our own layout).
function Menu:_mouse_on()
  local p = self.parts
  if not p then return nil end
  local list, map = { p.closeBtn.button }, { 0 }
  for i, r in pairs(p.rows) do
    if r.button then list[#list + 1] = r.button map[#map + 1] = i end
  end
  local n, how = Layout.pick(list)
  if not n then return nil end
  if how == "layout" and not self.layoutLogged then
    self.layoutLogged = true
    log(self, "INFO", "the mouse is over a button Slate does not see as hovered, our own layout is used")
  end
  return map[n]
end

function Menu:click()
  if not self.isOpenFlag then return false end
  return self:_guard("click", function()
    if self.field:isOpen() then return self.field:click() end
    local p = self.parts
    if not p or self.capturing then return false end
    local on = self:_mouse_on()
    if on == 0 then
      p.closeBtn.was = true
      if self.ctx.claim and not self.ctx.claim() then return true end
      return self:_head_button()
    end
    local r = on and p.rows[on]
    if r then
      r.was = true
      if self.ctx.claim and not self.ctx.claim() then return true end
      self:_select(on)
      return self:_activate(on)
    end
    return false
  end)
end

function Menu:tick(now)
  if self.field:isOpen() then pcall(self.field.tick, self.field, now) end
  if not self.isOpenFlag then return end
  return self:_guard("tick", function()
    local p = self.parts
    if not p or p.worldAddr ~= U.world_addr() then return self:close("map change") end
    if not U.valid(p.widget) then return self:close("widget lost") end
    if self.hold then self.hold:refresh(now) end
    if p.cursor then p.cursor:update(self.hold ~= nil and self.hold:game_hides_cursor(now)) end
    -- A slider's change goes out once the keys rested.
    for id, pend in pairs(self.pending) do
      if pend.slider and now - pend.at >= Menu.SLIDER_REST then
        self.pending[id] = nil
        self.host:change(self:_rec(), pend.row, pend.value)
      elseif pend.untilAt and now >= pend.untilAt then
        self.pending[id] = nil
        self:_refresh_all()
      end
    end
    for id, untilAt in pairs(self.removing) do
      if now >= untilAt then self.removing[id] = nil self:_refresh_all() end
    end
    if self.flashUntil and now >= self.flashUntil then
      self.flashText, self.flashUntil = nil, nil
      self:_refresh_page()
    end
    if self.removeArm and now >= self.removeArm["until"] then
      self.removeArm = nil
      self:_refresh_page()
    end
    self:_keep_inside()                       -- the whole card inside the window (live round 25)
    if self.field:isOpen() then return end   -- the entry page polls its own buttons
    if self.capturing then return end         -- waiting for a key: the mouse does nothing
    local okC, pc = U.call(p.closeBtn.button, "IsPressed")
    if okC then
      if pc == true and not p.closeBtn.was then
        p.closeBtn.was = true
        if not self.ctx.claim or self.ctx.claim() then return self:_head_button() end
      elseif pc ~= true then p.closeBtn.was = false end
    end
    local moved = U.mouse_moved(self)
    local on = self:_mouse_on()
    for i, r in pairs(p.rows) do
      if r.button then
        local hovered = on == i
        -- The mouse moves the selection when it comes onto a row (a still mouse leaves the arrows alone).
        if hovered and not r.hovered and i ~= self.sel and moved ~= false then self:_select(i) end
        r.hovered = hovered
        local ok, pressed = U.call(r.button, "IsPressed")
        if ok then
          if pressed == true and not r.was then
            r.was = true
            if not self.ctx.claim or self.ctx.claim() then
              self:_select(i)
              return self:_activate(i)
            end
          elseif pressed ~= true then
            r.was = false
          end
        end
      end
    end
  end)
end

return Menu
