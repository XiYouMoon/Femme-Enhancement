-- ModSettingsMenu.ui.notice: one short line at the top of the screen ("Saved.", "Not right now."), gone after a few seconds.
-- It never takes input. Built on first use in each world, kept collapsed between notices, rebuilt after a map change.
--
-- API (all methods never throw, they return false and log on a problem):
--   notice:show(text, seconds)          plain text (already translated by the backend, for example)
--   notice:showId(id, vars, seconds)    a ModSettingsMenu.ui.strings id in the current locale
--   notice:hide()   notice:isShowing()   notice:setOptions{seconds, zOrder, anchorY}   notice:tick(now)
local U = require("ModSettingsMenu.ui.ue")

local Notice = {}
Notice.__index = Notice

function Notice.new(ctx)
  return setmetatable({ ctx = ctx, seconds = 6, zOrder = 9500, anchorY = 0.06, parts = nil, showing = false, untilAt = 0 }, Notice)
end

function Notice:setOptions(o)
  o = o or {}
  if type(o.seconds) == "number" and o.seconds > 0 then self.seconds = o.seconds end
  if type(o.zOrder) == "number" then self.zOrder = o.zOrder end
  if type(o.anchorY) == "number" then self.anchorY = o.anchorY end
  return true
end

function Notice:_alive()
  local p = self.parts
  return p ~= nil and p.worldAddr == U.world_addr() and U.valid(p.widget) and U.valid(p.text)
end

function Notice:_build()
  local ctx = self.ctx
  local b, err = U.new_user_widget("MSMNotice")
  if not b then error(err) end
  local canvas = b.new("CanvasPanel", "Canvas")
  U.set(b.tree, "RootWidget", canvas)
  local frame = b.new("Border", "Frame")
  U.call(frame, "SetBrushColor", U.color(ctx.colors.background, 0.88))
  U.call(frame, "SetPadding", { Left = 18, Top = 8, Right = 18, Bottom = 8 })
  local text = b.new("TextBlock", "Text")
  U.style_text(text, "", 16, U.color(ctx.colors.text), U.game_font(ctx.fontPath))
  U.call(frame, "AddChild", text)
  local ok, slot = U.call(canvas, "AddChildToCanvas", frame)
  if ok then U.place(slot, 0.5, self.anchorY, 0.5, 0, nil, nil, true) end
  U.call(frame, "SetVisibility", 3)          -- HitTestInvisible: a notice never catches the mouse
  local okV = U.call(b.widget, "AddToViewport", self.zOrder)
  if not okV then U.remove(b.widget) error("AddToViewport failed") end
  self.parts = { widget = b.widget, text = text, worldAddr = U.world_addr() }
end

function Notice:show(text, seconds)
  -- The menu card fills the screen height at 720p and the line sat on its title (live round 9): while a card is
  -- open (ctx.flashTarget) the line goes into its footer instead (its flash method).
  local panel = self.ctx.flashTarget
  if panel and panel.flash and panel:isOpen() then
    local okF, took = pcall(panel.flash, panel, text, seconds or self.seconds)
    if okF and took then
      self:hide()
      return true
    end
  end
  local ok, err = pcall(function()
    if not self:_alive() then
      self.parts = nil
      self:_build()
    end
    U.call(self.parts.text, "SetText", U.text(text))
    self.text = text
    U.call(self.parts.widget, "SetVisibility", 3)
    self.showing = true
    self.untilAt = self.ctx.now + (seconds or self.seconds)
  end)
  if not ok then
    self.ctx.log("WARN", "notice failed: " .. tostring(err))
    self:hide()
    return false
  end
  return true
end

function Notice:showId(id, vars, seconds)
  return self:show(self.ctx.strings.t(id, vars), seconds)
end

function Notice:hide()
  self.showing = false
  if self.parts and U.valid(self.parts.widget) then U.call(self.parts.widget, "SetVisibility", 1) end
  return true
end

function Notice:isShowing() return self.showing end

-- The menu opened while a line shows (live round 10: the no key notice stayed over the card): the line moves
-- into the card's footer for the rest of its time.
function Notice:handOver()
  if not self.showing or not self.text then return false end
  local left = self.untilAt - self.ctx.now
  if left <= 0 then return false end
  return self:show(self.text, left)
end

function Notice:tick(now)
  if self.parts and self.parts.worldAddr ~= U.world_addr() then
    -- Map changed: the old widget went with the old world. Drop the references, never touch them again.
    self.parts = nil
    self.showing = false
  end
  if self.showing and now >= self.untilAt then self:hide() end
end

function Notice:destroy()
  if self.parts then U.remove(self.parts.widget) end
  self.parts = nil
  self.showing = false
end

return Notice
