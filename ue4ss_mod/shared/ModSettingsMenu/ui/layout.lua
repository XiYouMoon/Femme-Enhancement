-- ModSettingsMenu.ui.layout: our own hit test for the cards the menu builds (the menu, its entry page, cards).
--
-- Why (live round 15): in the bar the game's C++ puts the viewport's mouse capture back every
-- frame, so Slate sends the mouse to the game viewport and never says our buttons are hovered. GetCachedGeometry comes
-- back through UE4SS as an empty struct (FGeometry has no reflected fields), so a widget's own rectangle cannot be read.
--
-- So we keep a mirror of every card we build: the look's parts record each Border, SizeBox, box, button and text with
-- the paddings, alignments and fixed sizes it sets, and each K.show and K.set_text. From that mirror this file works out
-- every rectangle the way Slate lays it out (desired sizes up, then arranged down), in the viewport's Slate units. The
-- one thing it cannot know is how wide and tall a text is drawn: it asks the text widget (GetDesiredSize, a plain
-- FVector2D), and when that does not answer it estimates from the font size. The cursor comes from
-- WidgetLayoutLibrary GetMousePositionOnViewport, in the same units (proven in the bar in round 15).
--
-- Rules: every UE call through U.call (pcall), no UE object is scanned, a layout pass only after a change or every half
-- second, never more than one per tick.
local U = require("ModSettingsMenu.ui.ue")

local L = {}

L.FILL, L.START, L.CENTER, L.END = 0, 1, 2, 3

-- Text size estimate when GetDesiredSize does not answer, in em (the font's design size in Slate units). Measured on the
-- round 15 frames: a line is about 1.45 em tall, a Latin letter of the game font about 0.42 em wide.
L.LINE_EM = 1.45
L.CHAR_EM = 0.45
L.WIDE_EM = 1.0
L.SPACE_EM = 0.25

local nodes = setmetatable({}, { __mode = "k" })   -- widget -> node
L.version = 0       -- bumped on every change to a recorded card
L.frame = 0         -- bumped once per UI tick (L.tick)
L.measured = 0      -- texts measured by GetDesiredSize in the last pass, for the log
L.estimated = 0     -- texts estimated in the last pass

local function changed() L.version = L.version + 1 end

-- A widget we built. kind: "border", "size", "vbox", "hbox", "button", "text", "canvas" or "leaf".
function L.node(w, kind, o)
  if w == nil then return nil end
  local n = nodes[w]
  if not n then
    n = { w = w, kind = kind, slots = {}, pad = { 0, 0, 0, 0 } }
    nodes[w] = n
  else
    n.kind = kind or n.kind
  end
  for k, v in pairs(o or {}) do n[k] = v end
  changed()
  return n
end

function L.get(w) return w ~= nil and nodes[w] or nil end

local function ensure(w) return nodes[w] or L.node(w, "leaf") end

-- A child added to a parent. slot: {pad = {l, t, r, b} (Slate units), h, v (alignment), fill (weight, hbox and vbox)}.
-- A Border, SizeBox or Button has one child: a new one replaces the old.
function L.add(parent, child, slot)
  if parent == nil or child == nil then return end
  local p, c = ensure(parent), ensure(child)
  slot = slot or {}
  local s = { node = c, pad = slot.pad or { 0, 0, 0, 0 }, h = slot.h or L.FILL, v = slot.v or L.FILL, fill = slot.fill }
  if p.kind == "vbox" or p.kind == "hbox" then
    p.slots[#p.slots + 1] = s
  else
    p.slots = { s }
  end
  c.parent = p
  changed()
  return s
end

-- A fill slot's weight changed (the scroll bar's thumb): the slot of this child in this box.
function L.set_fill(parent, child, weight)
  local p = nodes[parent]
  if not p then return end
  for _, s in ipairs(p.slots) do
    if s.node.w == child and s.fill ~= weight then s.fill = weight changed() end
  end
end

function L.pad(w, l, t, r, b)
  local n = ensure(w)
  n.pad = { l or 0, t or 0, r or 0, b or 0 }
  changed()
end

function L.show(w, on)
  local n = nodes[w]
  if not n then return end
  local collapsed = not on
  if n.collapsed ~= collapsed then n.collapsed = collapsed changed() end
end

function L.set_text(w, str)
  local n = nodes[w]
  if not n then return end
  str = tostring(str or "")
  if n.str ~= str then n.str = str changed() end
end

-- The card's place on its canvas (CanvasPanelSlot anchors and alignment, auto size).
function L.root(w, ax, ay, alignX, alignY)
  local n = ensure(w)
  n.anchor = { ax or 0.5, ay or 0.5, alignX or 0.5, alignY or 0.5 }
  changed()
  return n
end

function L.tick() L.frame = L.frame + 1 end

------------------------------------------------------------------------------------------------------------------------
-- Text size
------------------------------------------------------------------------------------------------------------------------
-- Width of a string in em: wide characters (Japanese, Chinese, Korean) one em, spaces a quarter, the rest CHAR_EM.
function L.text_em(str, spacing)
  local w, count = 0, 0
  local ok = pcall(function()
    for _, c in utf8.codes(str or "") do
      count = count + 1
      if c == 32 then w = w + L.SPACE_EM
      elseif c >= 0x2E80 then w = w + L.WIDE_EM
      else w = w + L.CHAR_EM end
    end
  end)
  if not ok then w, count = #(str or "") * L.CHAR_EM, #(str or "") end
  return w + count * (spacing or 0) / 1000
end

-- Whether a desired size answer is usable: a real number pair, a height above zero.
local function size_of(v)
  if v == nil then return nil end
  local okX, x = pcall(function() return tonumber(v.X) end)
  local okY, y = pcall(function() return tonumber(v.Y) end)
  if not (okX and okY and x and y) or x ~= x or y ~= y or y <= 0 or x < 0 then return nil end
  return x, y
end

local function desired(w)
  local ok, v = U.call(w, "GetDesiredSize")
  if not ok then return nil end
  return size_of(v)
end

local function text_size(n, availW)
  local x, y = desired(n.w)
  if x then L.measured = L.measured + 1 return x, y end
  L.estimated = L.estimated + 1
  local em = n.em or 0
  local tw = L.text_em(n.str, n.spacing) * em
  local lines = 1
  if n.wrap and availW and availW > 0 and tw > availW then
    lines = math.ceil(tw / availW)
    tw = availW
  end
  return tw, lines * L.LINE_EM * em
end

------------------------------------------------------------------------------------------------------------------------
-- Desired sizes (bottom up), as Slate's prepass. availW: the width the parent can give (for wrapped text).
------------------------------------------------------------------------------------------------------------------------
local HUGE = 1e9

local function visible_slots(n)
  local out = {}
  for _, s in ipairs(n.slots) do if not s.node.collapsed then out[#out + 1] = s end end
  return out
end

local measure

local function measure_hbox(n, availW)
  local slots = visible_slots(n)
  local w, h, fixed, weights = 0, 0, 0, 0
  for _, s in ipairs(slots) do
    local pl, pr = s.pad[1], s.pad[3]
    if s.fill then
      weights = weights + s.fill
      fixed = fixed + pl + pr
    else
      local cw = measure(s.node, HUGE)
      fixed = fixed + cw + pl + pr
    end
  end
  local left = math.max(0, (availW or HUGE) - fixed)
  for _, s in ipairs(slots) do
    if s.fill then
      local share = weights > 0 and left * s.fill / weights or 0
      measure(s.node, (availW and availW < HUGE) and share or HUGE)
    end
    w = w + s.node.dw + s.pad[1] + s.pad[3]
    h = math.max(h, s.node.dh + s.pad[2] + s.pad[4])
  end
  return w, h
end

measure = function(n, availW)
  if n.collapsed then n.dw, n.dh = 0, 0 return 0, 0 end
  local k, w, h = n.kind, 0, 0
  if k == "text" then
    w, h = text_size(n, availW)
  elseif k == "border" or k == "button" then
    local p = n.pad
    local s = n.slots[1]
    local cw, ch = 0, 0
    if s and not s.node.collapsed then cw, ch = measure(s.node, (availW or HUGE) - p[1] - p[3]) end
    w, h = cw + p[1] + p[3], ch + p[2] + p[4]
  elseif k == "size" then
    local s = n.slots[1]
    local cw, ch = 0, 0
    if s and not s.node.collapsed then cw, ch = measure(s.node, n.wo or availW) end
    w = n.wo or math.max(cw, n.minW or 0)
    h = n.ho or ch
  elseif k == "vbox" then
    for _, s in ipairs(visible_slots(n)) do
      local cw, ch = measure(s.node, (availW or HUGE) - s.pad[1] - s.pad[3])
      w = math.max(w, cw + s.pad[1] + s.pad[3])
      h = h + ch + s.pad[2] + s.pad[4]
    end
  elseif k == "hbox" then
    w, h = measure_hbox(n, availW)
  else
    local x, y = desired(n.w)   -- a widget we do not mirror (the key field): its own answer, else nothing
    w, h = x or 0, y or 0
  end
  n.dw, n.dh = w, h
  return w, h
end

------------------------------------------------------------------------------------------------------------------------
-- Arranging (top down), as Slate's arrange pass. Every node gets rect = {x, y, w, h}.
------------------------------------------------------------------------------------------------------------------------
local arrange

local function align(s, x, y, w, h)
  local c = s.node
  local cw = (s.h == L.FILL) and w or math.min(c.dw, w)
  local ch = (s.v == L.FILL) and h or math.min(c.dh, h)
  local cx = x
  if s.h == L.CENTER then cx = x + (w - cw) / 2 elseif s.h == L.END then cx = x + w - cw end
  local cy = y
  if s.v == L.CENTER then cy = y + (h - ch) / 2 elseif s.v == L.END then cy = y + h - ch end
  arrange(c, cx, cy, cw, ch)
end

arrange = function(n, x, y, w, h)
  n.rect = { x = x, y = y, w = w, h = h }
  if n.collapsed then return end
  local k = n.kind
  if k == "border" or k == "button" or k == "size" then
    local s = n.slots[1]
    if not s or s.node.collapsed then return end
    local p = (k == "size") and { 0, 0, 0, 0 } or n.pad
    align(s, x + p[1], y + p[2], math.max(0, w - p[1] - p[3]), math.max(0, h - p[2] - p[4]))
  elseif k == "vbox" then
    -- Fill slots (weights) share the height the others leave, as Slate does. A box without any lays out as before.
    local slots = visible_slots(n)
    local fixed, weights = 0, 0
    for _, s in ipairs(slots) do
      fixed = fixed + s.pad[2] + s.pad[4]
      if s.fill then weights = weights + s.fill else fixed = fixed + s.node.dh end
    end
    local left = math.max(0, h - fixed)
    local cy = y
    for _, s in ipairs(slots) do
      local pl, pt, pr, pb = s.pad[1], s.pad[2], s.pad[3], s.pad[4]
      local sh = s.fill and (weights > 0 and left * s.fill / weights or 0) or s.node.dh
      align({ node = s.node, h = s.h, v = L.FILL }, x + pl, cy + pt, math.max(0, w - pl - pr), sh)
      cy = cy + pt + sh + pb
    end
  elseif k == "hbox" then
    local slots = visible_slots(n)
    local fixed, weights = 0, 0
    for _, s in ipairs(slots) do
      fixed = fixed + s.pad[1] + s.pad[3]
      if s.fill then weights = weights + s.fill else fixed = fixed + s.node.dw end
    end
    local left = math.max(0, w - fixed)
    local cx = x
    for _, s in ipairs(slots) do
      local pl, pt, pr, pb = s.pad[1], s.pad[2], s.pad[3], s.pad[4]
      local sw = s.fill and (weights > 0 and left * s.fill / weights or 0) or s.node.dw
      align({ node = s.node, h = L.FILL, v = s.v }, cx + pl, y + pt, sw, math.max(0, h - pt - pb))
      cx = cx + pl + sw + pr
    end
  end
end

------------------------------------------------------------------------------------------------------------------------
-- Viewport, cursor, the pass per card
------------------------------------------------------------------------------------------------------------------------
-- The viewport in Slate units (its pixels over its DPI scale), or nil.
function L.viewport()
  local wll = U.static("/Script/UMG.Default__WidgetLayoutLibrary")
  local pc = U.player_controller()
  if not (wll and pc) then return nil end
  local okS, size = U.call(wll, "GetViewportSize", pc)
  local okD, dpi = U.call(wll, "GetViewportScale", pc)
  if not (okS and size ~= nil and okD) then return nil end
  local okX, vw = pcall(function() return tonumber(size.X) end)
  local okY, vh = pcall(function() return tonumber(size.Y) end)
  dpi = tonumber(dpi)
  if not (okX and okY and vw and vh and vw > 0 and vh > 0 and dpi and dpi > 0) then return nil end
  return vw / dpi, vh / dpi
end

-- The cursor in the viewport's Slate units (the canvas our cards sit on), or nil.
function L.mouse()
  local wll = U.static("/Script/UMG.Default__WidgetLayoutLibrary")
  if not wll then return nil end
  local ctxObj = U.player_controller() or U.world()
  if not ctxObj then return nil end
  local ok, v = U.call(wll, "GetMousePositionOnViewport", ctxObj)
  if not ok or v == nil then return nil end
  local okX, x = pcall(function() return tonumber(v.X) end)
  local okY, y = pcall(function() return tonumber(v.Y) end)
  if okX and okY and x and y and x == x and y == y then return x, y end
  return nil
end

local function root_of(n)
  while n and n.parent do n = n.parent end
  return n
end

-- Lays out the card that holds n: again after any change to the card, else at most every REUSE_TICKS ticks (a text's
-- measure can settle a frame after it changed). Returns the root, or nil when it has no place yet.
L.REUSE_TICKS = 5
function L.layout(n, vw, vh)
  local r = root_of(n)
  if not (r and r.anchor) then return nil end
  if not vw then vw, vh = L.viewport() end
  if not vw then return nil end
  if r.laidFrame and L.frame - r.laidFrame < L.REUSE_TICKS and r.laidVersion == L.version and r.laidW == vw and r.laidH == vh then return r end
  L.measured, L.estimated = 0, 0
  local dw, dh = measure(r, vw)
  local a = r.anchor
  arrange(r, a[1] * vw - a[3] * dw, a[2] * vh - a[4] * dh, dw, dh)
  r.laidFrame, r.laidVersion, r.laidW, r.laidH = L.frame, L.version, vw, vh
  return r
end

-- Whether every node from n up to its card is shown.
local function shown(n)
  while n do
    if n.collapsed then return false end
    n = n.parent
  end
  return true
end

-- A widget's rectangle in viewport Slate units {x, y, w, h}, or nil (not mirrored, hidden, no viewport). vw, vh: the
-- viewport when the caller has it already (else it is read here).
function L.rect(w, vw, vh)
  local n = nodes[w]
  if not n or not shown(n) then return nil end
  if not L.layout(n, vw, vh) then return nil end
  return n.rect
end

-- Whether the point (viewport Slate units) is on the widget.
function L.under(w, x, y, vw, vh)
  local r = L.rect(w, vw, vh)
  if not (r and x and y) then return false end
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

-- Which of these buttons the mouse is on: Slate's own hover first (it works at the title and in a duel), else our
-- layout against the cursor. Returns the index and how ("slate" or "layout"), or nil. The viewport is read once for
-- all the buttons (a card has up to a hundred rows, and this runs every tick while it is open).
function L.pick(buttons)
  for i, b in ipairs(buttons) do
    local ok, h = U.call(b, "IsHovered")
    if ok and h == true then return i, "slate" end
  end
  local x, y = L.mouse()
  if not x then return nil end
  local vw, vh = L.viewport()
  if not vw then return nil end
  for i, b in ipairs(buttons) do
    if L.under(b, x, y, vw, vh) then return i, "layout" end
  end
  return nil
end

return L
