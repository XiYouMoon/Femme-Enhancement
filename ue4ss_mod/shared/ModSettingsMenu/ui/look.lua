-- ModSettingsMenu.ui.look: the parts of the menu's card ("Bar menu" design) built from plain UMG widgets: Border,
-- SizeBox, VerticalBox, HorizontalBox, TextBlock, Button. No textures, no glyphs the game font may lack (the selection
-- marker and the status dot are small Borders).
--
-- Sizes are design pixels of a 1280 x 720 screen. Parts made with look.kit(builder, k, font, palette) turn them into
-- Slate units with k = U.ui_scale() (lengths times k, font points times k times 0.75 because Slate draws a point at 96 DPI).
--
-- Colours: a neutral dark card, and one accent colour per page (the selected row, the title, the pills). look.palette
-- derives the accent's lighter and darker tones from one hex colour. The menu's own default accent is a calm blue.
local U = require("ModSettingsMenu.ui.ue")
local Layout = require("ModSettingsMenu.ui.layout")   -- every part built here is mirrored for our own hit test (layout.lua)

local L = {}

L.DEFAULT_ACCENT = "#4a86d8"

-- The neutral palette (sRGB hex). accent, accentText, accentSoft and accentDark come from L.palette.
L.C = {
  accent = "#4a86d8", accentText = "#7fb0f0", accentSoft = "#9fb2c8", accentDark = "#142236",
  cream = "#eef0f2", muted = "#9aa0a8", faint = "#646a72",
  card = "#08090b", line = "#262a30", cardEdge = "#353a42", foot = "#0f1114",
  green = "#1fd39c", amber = "#f3b33d", red = "#ff4f5e", grey = "#b4b9c0", tagBg = "#16191d",
  capEdge = "#878d96", capBg = "#15181b", swEdge = "#434951", swOff = "#555b63", olEdge = "#646a73",
  white = "#ffffff", black = "#000000", fieldBg = "#040506", btnEdge = "#262a30",
  stepBg = "#111316", pip = "#363b42",
}

local function rgb(hex)
  local h = tostring(hex or ""):gsub("^#", "")
  if not h:match("^%x%x%x%x%x%x") then return nil end
  return tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16)
end
local function hex(r, g, b)
  local c = function(v) return math.max(0, math.min(255, math.floor(v + 0.5))) end
  return string.format("#%02x%02x%02x", c(r), c(g), c(b))
end
local function mix(a, b, t)
  local r1, g1, b1 = rgb(a)
  local r2, g2, b2 = rgb(b)
  return hex(r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t)
end

-- Whether a string is a "#rrggbb" colour.
function L.is_color(v) return type(v) == "string" and v:match("^#%x%x%x%x%x%x$") ~= nil end

-- A palette for one accent colour: the neutral colours plus the four accent tones.
function L.palette(accent)
  if not L.is_color(accent) then accent = L.DEFAULT_ACCENT end
  local p = {}
  for k, v in pairs(L.C) do p[k] = v end
  p.accent = accent
  p.accentText = mix(accent, "#ffffff", 0.25)
  p.accentSoft = mix(accent, "#b0b0b0", 0.55)
  p.accentDark = mix(accent, "#000000", 0.78)
  return p
end

-- Visibility values (ESlateVisibility).
L.VISIBLE, L.COLLAPSED, L.HIT_TEST_INVISIBLE = 0, 1, 3
-- Alignment values (EHorizontalAlignment, EVerticalAlignment): 0 fill, 1 left or top, 2 centre, 3 right or bottom.
L.FILL, L.START, L.CENTER, L.END = 0, 1, 2, 3

function L.kit(b, k, font, palette)
  local K = { b = b, k = k or 1.5, font = font, C = palette or L.palette() }

  function K.px(n) return (n or 0) * K.k end
  function K.pt(n) return math.floor((n or 0) * K.k * 0.75 * 10 + 0.5) / 10 end

  function K.color(name, alpha) return U.color(K.C[name] or L.C[name] or name, alpha) end

  function K.text(str, sizePx, colorHex, opts)
    opts = opts or {}
    local tb = b.new("TextBlock", opts.name or "Text")
    U.style_text(tb, str or "", K.pt(sizePx), K.color(colorHex or "cream"), font)
    if opts.spacing then U.set_path(tb, { "Font", "LetterSpacing" }, opts.spacing) end
    if opts.wrap then U.call(tb, "SetAutoWrapText", true) end
    U.call(tb, "SetVisibility", L.HIT_TEST_INVISIBLE)   -- text never takes the mouse from the row or button under it
    Layout.node(tb, "text", { str = tostring(str or ""), em = K.px(sizePx), wrap = opts.wrap == true, spacing = opts.spacing })
    return tb
  end

  function K.set_text(tb, str)
    U.call(tb, "SetText", U.text(str or ""))
    Layout.set_text(tb, str)
  end
  function K.set_color(tb, colorHex, alpha) U.call(tb, "SetColorAndOpacity", U.slate_color(K.color(colorHex, alpha))) end
  function K.set_brush(border, colorHex, alpha) U.call(border, "SetBrushColor", K.color(colorHex, alpha)) end
  function K.show(w, on, hitTest)
    U.call(w, "SetVisibility", on and (hitTest and L.VISIBLE or L.HIT_TEST_INVISIBLE) or L.COLLAPSED)
    Layout.show(w, on)
  end

  -- A Border with a colour and padding (design px: left, top, right, bottom), corners rounded when the build allows it.
  function K.border(colorHex, alpha, l, t, r, bt, radius, name)
    local br = b.new("Border", name or "Border")
    U.call(br, "SetBrushColor", K.color(colorHex, alpha))
    U.call(br, "SetPadding", { Left = K.px(l), Top = K.px(t or l), Right = K.px(r or l), Bottom = K.px(bt or t or l) })
    if radius then U.round(br, K.px(radius)) end
    Layout.node(br, "border", { pad = { K.px(l), K.px(t or l), K.px(r or l), K.px(bt or t or l) } })
    return br
  end

  -- An outline: an outer Border in the edge colour, its padding the edge width, an inner Border inside.
  -- Returns outer, inner. pad = the inner padding {l, t, r, b}.
  function K.outline(edgeHex, edgeAlpha, edgePx, innerHex, innerAlpha, pad, radius, bottomEdge)
    local outer = K.border(edgeHex, edgeAlpha, edgePx, edgePx, edgePx, bottomEdge or edgePx, radius, "Edge")
    pad = pad or { 0, 0, 0, 0 }
    local inner = K.border(innerHex, innerAlpha, pad[1], pad[2], pad[3], pad[4], radius and math.max(0, radius - edgePx), "Inner")
    U.call(outer, "AddChild", inner)
    Layout.add(outer, inner)   -- a Border slot fills both ways by default
    return outer, inner
  end

  -- A SizeBox with a fixed width and or height (design px), nil leaves that side free. The child fills it (an empty
  -- Border, a dot or the row's pink bar, has no size of its own).
  function K.size(w, h, child)
    local sb = b.new("SizeBox", "Size")
    if w then U.call(sb, "SetWidthOverride", K.px(w)) end
    if h then U.call(sb, "SetHeightOverride", K.px(h)) end
    Layout.node(sb, "size", { wo = w and K.px(w) or nil, ho = h and K.px(h) or nil })
    if child then
      local ok, slot = U.call(sb, "AddChild", child)
      if ok then
        U.call(slot, "SetVerticalAlignment", L.FILL)
        U.call(slot, "SetHorizontalAlignment", L.FILL)
      end
      Layout.add(sb, child)
    end
    return sb
  end

  -- A SizeBox's smallest width (design px).
  function K.min_width(sb, px)
    U.call(sb, "SetMinDesiredWidth", K.px(px))
    local n = Layout.get(sb)
    if n then n.minW = K.px(px) end
  end

  -- A dot (the status tag, the result line): a small square Border, round when the build takes the rounded brush.
  function K.dot(colorHex, sizePx)
    local d = K.border(colorHex, 1, 0, 0, 0, 0, (sizePx or 11) / 2, "Dot")
    return K.size(sizePx or 11, sizePx or 11, d), d
  end

  function K.vbox(name)
    local v = b.new("VerticalBox", name or "VBox")
    Layout.node(v, "vbox")
    return v
  end
  function K.hbox(name)
    local h = b.new("HorizontalBox", name or "HBox")
    Layout.node(h, "hbox")
    return h
  end

  -- Adds to a VerticalBox: pad {l, t, r, b} in design px, hAlign (default fill), fill (a weight: the slot takes that share
  -- of the height the other slots leave).
  function K.add_v(box, child, pad, hAlign, fill)
    local ok, slot = U.call(box, "AddChildToVerticalBox", child)
    pad = pad or { 0, 0, 0, 0 }
    if ok then
      U.pad(slot, K.px(pad[1]), K.px(pad[2]), K.px(pad[3]), K.px(pad[4]))
      U.call(slot, "SetHorizontalAlignment", hAlign or L.FILL)
      if fill then U.call(slot, "SetSize", { Value = fill, SizeRule = 1 }) end
      Layout.add(box, child, { pad = { K.px(pad[1]), K.px(pad[2]), K.px(pad[3]), K.px(pad[4]) }, h = hAlign or L.FILL, v = L.FILL, fill = fill })
    end
    return slot
  end

  -- Adds to a HorizontalBox: pad {l, t, r, b} in design px, fill (takes the free width), vAlign (default centre).
  function K.add_h(box, child, pad, fill, vAlign)
    local ok, slot = U.call(box, "AddChildToHorizontalBox", child)
    pad = pad or { 0, 0, 0, 0 }
    if ok then
      U.pad(slot, K.px(pad[1]), K.px(pad[2]), K.px(pad[3]), K.px(pad[4]))
      if fill then U.call(slot, "SetSize", { Value = 1.0, SizeRule = 1 }) end
      U.call(slot, "SetVerticalAlignment", vAlign or L.CENTER)
      Layout.add(box, child, { pad = { K.px(pad[1]), K.px(pad[2]), K.px(pad[3]), K.px(pad[4]) }, h = L.FILL, v = vAlign or L.CENTER, fill = fill and 1 or nil })
    end
    return slot
  end

  -- Sets the content of a Border (or SizeBox) and fills it.
  function K.set_child(parent, child, hAlign, vAlign)
    local ok, slot = U.call(parent, "AddChild", child)
    if ok then
      U.call(slot, "SetHorizontalAlignment", hAlign or L.FILL)
      U.call(slot, "SetVerticalAlignment", vAlign or L.CENTER)
      Layout.add(parent, child, { h = hAlign or L.FILL, v = vAlign or L.CENTER })
    end
    return slot
  end

  -- A Button that draws nothing itself (its look is the Border inside), never takes keyboard focus, polled for hover
  -- and press. Returns the button.
  function K.button(child)
    local btn = b.new("Button", "Btn")
    U.set(btn, "IsFocusable", false)
    U.call(btn, "SetBackgroundColor", U.color("#000000", 0.0))
    for _, side in ipairs({ "NormalPadding", "PressedPadding" }) do
      U.set_path(btn, { "WidgetStyle", side }, { Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end
    Layout.node(btn, "button")
    local ok, slot = U.call(btn, "AddChild", child)
    if ok then
      U.call(slot, "SetPadding", { Left = 0, Top = 0, Right = 0, Bottom = 0 })
      U.call(slot, "SetHorizontalAlignment", L.FILL)
      U.call(slot, "SetVerticalAlignment", L.FILL)
      Layout.add(btn, child)
    end
    return btn
  end

  -- A key cap (a keyboard key drawn as a small outlined box, thicker at the bottom). Returns outer, inner, text.
  function K.cap(label, sizePx)
    local outer, inner = K.outline("capEdge", 1, 1.5, "capBg", 1, { 6, 0, 6, 1 }, 4, 3)
    local tb = K.text(label, sizePx or 14, "cream", { name = "Cap" })
    K.set_child(inner, tb, L.CENTER, L.CENTER)
    return outer, inner, tb
  end

  -- The footer hint line: {{caps = {"Enter"}, word = "Select"}, ...}. Returns the HorizontalBox.
  function K.hints(list)
    local row = K.hbox("Hints")
    for i, h in ipairs(list) do
      for j, c in ipairs(h.caps or {}) do K.add_h(row, (K.cap(c)), { (i > 1 and j == 1) and 18 or 0, 0, 3, 0 }) end
      K.add_h(row, K.text(h.word or "", 15, "muted", { name = "HintWord" }), { 4, 0, 0, 0 })
    end
    return row
  end

  -- A card button (Save, Back, I copied my key, Later): {button, edge, inner, text}. Restyled by L.style_card_button.
  function K.card_button(label)
    local outer, inner = K.outline("btnEdge", 1, 1.5, "black", 1, { 22, 0, 22, 0 }, 5)
    local tb = K.text(label, 19, "accentText", { name = "BtnText" })
    K.set_child(inner, tb, L.CENTER, L.CENTER)
    local sized = K.size(nil, 42, outer)
    K.min_width(sized, 150)
    return { button = K.button(sized), edge = outer, inner = inner, text = tb, was = false }
  end

  function K.style_card_button(cb, selected)
    if selected then
      K.set_brush(cb.edge, "white", 0.85)
      K.set_brush(cb.inner, "accent", 1)
      K.set_color(cb.text, "white")
    else
      K.set_brush(cb.edge, "btnEdge", 1)
      K.set_brush(cb.inner, "black", 1)
      K.set_color(cb.text, "accentText")
    end
  end

  -- The card frame: a fixed width SizeBox, an edge, the pink top strip, the dark card. Returns sizeBox, body (a VerticalBox).
  function K.card(widthPx)
    local outer, inner = K.outline("cardEdge", 1, 1.5, "card", 0.97, { 0, 0, 0, 0 }, 6)
    local col = K.vbox("Card")
    K.set_child(inner, col, L.FILL, L.FILL)
    local strip = K.border("accent", 1, 0, 2, 0, 2, nil, "Strip")
    K.add_v(col, strip)
    return K.size(widthPx, nil, outer), col
  end

  -- A slim vertical scroll bar: a rail (a SizeBox of widthPx, the height of the box it sits in) holding a thumb between
  -- two empty spacers, the three sharing the rail's height by weight (1000 in all). Nothing but Borders: the rail in the
  -- card's line colour, the thumb in the page's soft accent. Returns {box, rail, thumb, top, bottom, topSlot, bottomSlot,
  -- thumbSlot}. K.set_scrollbar moves the thumb. It starts hidden: the box keeps its width so the rows never change width.
  function K.scrollbar(widthPx)
    local rail = K.border("line", 0, 0, 0, 0, 0, widthPx / 2, "Rail")
    local col = K.vbox("Thumb")
    K.set_child(rail, col, L.FILL, L.FILL)
    local top = K.border("black", 0, 0, 0, 0, 0, nil, "ThumbTop")
    local thumb = K.border("accentSoft", 1, 0, 0, 0, 0, widthPx / 2, "ThumbBar")
    local bottom = K.border("black", 0, 0, 0, 0, 0, nil, "ThumbBottom")
    local bar = { rail = rail, top = top, thumb = thumb, bottom = bottom, col = col }
    bar.topSlot = K.add_v(col, top, nil, L.FILL, 0)
    bar.thumbSlot = K.add_v(col, thumb, nil, L.FILL, 1000)
    bar.bottomSlot = K.add_v(col, bottom, nil, L.FILL, 0)
    bar.box = K.size(widthPx, nil, rail)
    K.show(bar.box, true)
    K.show(thumb, false)
    return bar
  end

  -- Moves the thumb: weights of the space above it, the thumb and the space below (any scale, each 0 or more), or false
  -- to hide the bar (the rows all fit). The bar keeps its place either way.
  function K.set_scrollbar(bar, above, size, below)
    if not bar then return end
    local on = above ~= false and size ~= nil
    K.set_brush(bar.rail, "line", on and 1 or 0)
    K.show(bar.thumb, on)
    if not on then return end
    local ws = { above, size, below }
    for i, slot in ipairs({ bar.topSlot, bar.thumbSlot, bar.bottomSlot }) do
      U.call(slot, "SetSize", { Value = ws[i], SizeRule = 1 })
    end
    Layout.set_fill(bar.col, bar.top, above)
    Layout.set_fill(bar.col, bar.thumb, size)
    Layout.set_fill(bar.col, bar.bottom, below)
  end

  -- A one pixel line across the card.
  function K.rule(colorHex)
    return K.border(colorHex or "line", 1, 0, 0.5, 0, 0.5, nil, "Rule")
  end

  -- The numbered step: a pink round number and a line of text.
  function K.step(n, text)
    local row = K.hbox("Step")
    local num = K.border("accent", 1, 0, 0, 0, 0, 13, "StepNum")
    K.set_child(num, K.text(tostring(n), 15, "white"), L.CENTER, L.CENTER)
    K.add_h(row, K.size(26, 26, num), { 0, 1, 12, 0 }, false, L.START)
    local tb = K.text(text, 18, "cream", { wrap = true })
    K.add_h(row, tb, nil, true, L.START)
    return row, tb
  end

  -- The card in the middle of the canvas (anchors and alignment 0.5, auto size): the root of our own layout.
  function K.place_center(canvas, card)
    local ok, slot = U.call(canvas, "AddChildToCanvas", card)
    if ok then U.place(slot, 0.5, 0.5, 0.5, 0.5, nil, nil, true) end
    Layout.root(card, 0.5, 0.5, 0.5, 0.5)
    return ok, slot
  end

  return K
end

-- The full screen dim behind a card (a Border on a canvas slot that fills the viewport).
function L.dim(K, canvas, alpha)
  local d = K.border("black", alpha or 0.55, 0, 0, 0, 0, nil, "Dim")
  local ok, slot = U.call(canvas, "AddChildToCanvas", d)
  if ok then U.fill(slot) end
  return d
end

return L
