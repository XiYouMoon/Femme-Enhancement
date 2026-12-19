-- ModSettingsMenu.ui.cursor: our own mouse cursor, drawn on top of an open card while the game hides the system one.
--
-- Why (live round 16): in the bar (walk mode) the game's C++ puts its GameOnly input mode back
-- every frame, so the viewport takes the mouse capture again (mode 2) and Windows draws no cursor while our menu or
-- a card is open. Clicks still land right (ModSettingsMenu.ui.layout), but a player cannot see where the mouse is. In a duel and at
-- the title the game does not take the capture back for good and the system cursor shows.
--
-- When to draw (never two cursors): only while the window's input hold saw the game take a permanent capture back
-- (mode 1 or 2) within the last Hold.CURSOR_HIDDEN_SECONDS (ModSettingsMenu.ui.hold Hold:game_hides_cursor). Mode 3 and 4 only
-- capture while a button is down, so the system cursor stays (the title's key page saw mode 3 once).
--
-- What: a classic arrow built from plain Borders (no texture), one cell a design pixel, its tip at the mouse. It sits on
-- the card's own canvas above the card (canvas slot ZOrder), takes no mouse (HitTestInvisible) and is not part of our
-- layout mirror. The place is WidgetLayoutLibrary GetMousePositionOnViewport (ModSettingsMenu.ui.layout L.mouse), the same Slate
-- units as the canvas. Idea from the Clear Head mod, which draws a text cursor the same way (no code taken).
--
-- API: Cursor.build(b, canvas, k, log) -> cursor or nil      cursor:update(hidden)   (each UI tick: show or hide, place)
--      cursor:follow()   (the fast cursor timer: place only, while shown)      cursor.shown, cursor.x, cursor.y
local U = require("ModSettingsMenu.ui.ue")
local Layout = require("ModSettingsMenu.ui.layout")

local C = {}
C.__index = C

C.Z = 1000                 -- canvas slot ZOrder: above the dim and the card
C.CELL = 1.0               -- design pixels per cell (19 cells tall: the size of the Windows arrow at 720p)
C.MOVE_EPSILON = 0.25      -- Slate units: a smaller move does not place it again

-- The arrow, row by row: B the edge, W the fill, a dot clear. The tip (top left) is the hot spot.
C.SHAPE = {
  "B",
  "BB",
  "BWB",
  "BWWB",
  "BWWWB",
  "BWWWWB",
  "BWWWWWB",
  "BWWWWWWB",
  "BWWWWWWWB",
  "BWWWWWWWWB",
  "BWWWWWBBBBB",
  "BWWBWWB",
  "BWB.BWWB",
  "BB..BWWB",
  "B....BWWB",
  ".....BWWB",
  "......BWWB",
  "......BWWB",
  ".......BB",
}
local COLORS = { B = "#000000", W = "#ffffff" }

-- The runs of one row: {{from (0 based cell), length, char}, ...}, clear cells left out.
function C.runs(row)
  local out, i, n = {}, 1, #row
  while i <= n do
    local ch = row:sub(i, i)
    local j = i
    while j < n and row:sub(j + 1, j + 1) == ch do j = j + 1 end
    if ch ~= "." then out[#out + 1] = { i - 1, j - i + 1, ch } end
    i = j + 1
  end
  return out
end

-- Builds the arrow on the canvas, hidden. b: the card's widget builder (U.new_user_widget), k: Slate units per design
-- pixel (U.ui_scale). Returns the cursor, or nil when it could not be built (the card still works, only no arrow).
function C.build(b, canvas, k, log)
  log = log or function() end
  local ok, cur = pcall(function()
    local u = (k or 1.5) * C.CELL
    local col = b.new("VerticalBox", "Cursor")
    for _, row in ipairs(C.SHAPE) do
      local h = b.new("HorizontalBox", "CursorRow")
      local at = 0
      for _, r in ipairs(C.runs(row)) do
        -- A Border with no child is as big as its padding: one run of cells, in its colour.
        local cell = b.new("Border", "CursorCell")
        U.call(cell, "SetBrushColor", U.color(COLORS[r[3]], 1))
        U.call(cell, "SetPadding", { Left = r[2] * u, Top = u, Right = 0, Bottom = 0 })
        local okS, slot = U.call(h, "AddChildToHorizontalBox", cell)
        if okS then
          U.pad(slot, (r[1] - at) * u, 0, 0, 0)
          U.call(slot, "SetVerticalAlignment", 1)
        end
        at = r[1] + r[2]
      end
      if at == 0 then   -- a row with no cell still takes its height
        local gap = b.new("Border", "CursorGap")
        U.call(gap, "SetBrushColor", U.color("#000000", 0))
        U.call(gap, "SetPadding", { Left = 0, Top = u, Right = 0, Bottom = 0 })
        U.call(h, "AddChildToHorizontalBox", gap)
      end
      local okV, vslot = U.call(col, "AddChildToVerticalBox", h)
      if okV then U.call(vslot, "SetHorizontalAlignment", 1) end
    end
    U.call(col, "SetVisibility", 1)   -- Collapsed until the game hides the system cursor
    local okC, slot = U.call(canvas, "AddChildToCanvas", col)
    if not okC or not U.valid(slot) then error("AddChildToCanvas failed") end
    U.call(slot, "SetAnchors", { Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
    U.call(slot, "SetAlignment", { X = 0, Y = 0 })
    U.call(slot, "SetAutoSize", true)
    U.call(slot, "SetZOrder", C.Z)
    U.call(slot, "SetPosition", { X = 0, Y = 0 })
    return setmetatable({ widget = col, slot = slot, shown = false, x = nil, y = nil, log = log, logged = false }, C)
  end)
  if not ok then
    log("WARN", "our own cursor not built: " .. tostring(cur))
    return nil
  end
  return cur
end

-- Places the tip at the mouse. Returns false when the mouse cannot be read.
function C:_place()
  local x, y = Layout.mouse()
  if not x then return false end
  if self.x == nil or math.abs(x - self.x) > C.MOVE_EPSILON or math.abs(y - self.y) > C.MOVE_EPSILON then
    U.call(self.slot, "SetPosition", { X = x, Y = y })
    self.x, self.y = x, y
  end
  return true
end

function C:_set_shown(on)
  if self.shown == on then return end
  self.shown = on
  U.call(self.widget, "SetVisibility", on and 3 or 1)   -- HitTestInvisible (never takes the mouse) or Collapsed
end

-- Each UI tick. hidden: the game hides the system cursor now (Hold:game_hides_cursor). Shown and placed only then, and
-- only when the mouse can be read, else hidden.
function C:update(hidden)
  if hidden and self:_place() then
    if not self.logged then
      self.logged = true
      self.log("INFO", "the game hides the system cursor, our own cursor is drawn")
    end
    self:_set_shown(true)
  else
    self:_set_shown(false)
  end
end

-- The fast cursor timer (cursorTick): only follows the mouse while shown.
function C:follow()
  if self.shown then self:_place() end
end

return C
