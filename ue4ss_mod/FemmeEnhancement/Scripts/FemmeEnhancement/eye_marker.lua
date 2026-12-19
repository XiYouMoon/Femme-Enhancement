-- Small passive UMG overlay: one eye image at the top-left of the viewport.
-- The host widget is HitTestInvisible so it never steals mouse/keyboard input
-- from the native game. The image is imported from a PNG file at runtime.

local U = require("FemmeEnhancement.ue_util")
local timers = require("FemmeEnhancement.timers")

local Marker = {}
Marker.__index = Marker

local function construct_umg_object(class_path, outer)
    local class = U.static_find(class_path)
    if not U.is_valid(class) then
        return nil
    end
    if type(StaticConstructObject) == "function" then
        local ok, obj = pcall(StaticConstructObject, class, outer)
        if ok and U.is_valid(obj) then
            return obj
        end
    end
    return nil
end

local function apply_layout(canvas, widget, layout)
    local ok_slot, slot = U.call(canvas, "AddChildToCanvas", widget)
    if not (ok_slot and U.is_valid(slot)) then
        return false
    end
    pcall(function()
        slot:SetAnchors({ Minimum = layout.anchor, Maximum = layout.anchor })
        slot:SetAlignment(layout.align)
        slot:SetPosition(layout.pos)
        if layout.size ~= nil then
            slot:SetAutoSize(false)
            slot:SetSize(layout.size)
        else
            slot:SetAutoSize(true)
        end
    end)
    return true
end

function Marker.new(opts)
    opts = opts or {}
    return setmetatable({
        enabled = opts.enabled ~= false,
        asset_path = tostring(opts.asset_path or ""),
        z_order = tonumber(opts.z_order) or 995,
        anchor = opts.anchor or { X = 0.0, Y = 0.0 },
        align = opts.align or { X = 0.0, Y = 0.0 },
        pos = opts.pos or { X = 181.0, Y = 32.0 },
        size = opts.size or { X = 96.0, Y = 96.0 },
        log = opts.log,
        host = nil,
        canvas = nil,
        image = nil,
        texture = nil,
        visible = false,
        _occluded = false,
        _fade_generation = 0,
        _last_fail_log = nil,
    }, Marker)
end

function Marker:is_mounted()
    return U.is_valid(self.host) and U.is_valid(self.canvas) and U.is_valid(self.image)
end

function Marker:mount()
    if not self.enabled then
        return false
    end
    if self:is_mounted() then
        return true
    end

    self.host = nil
    self.canvas = nil
    self.image = nil
    self.texture = nil
    self.visible = false
    self._fade_generation = self._fade_generation + 1

    local pc = U.get_player_controller()
    if not U.is_valid(pc) then
        return false
    end

    local wbl = U.static_find("/Script/UMG.Default__WidgetBlueprintLibrary")
    local user_widget_class = U.static_find("/Script/UMG.UserWidget")
    if not U.is_valid(user_widget_class) then
        return false
    end

    local host = nil
    if U.is_valid(wbl) then
        local ok_create, created = U.call(wbl, "Create", pc, user_widget_class, pc)
        if ok_create and U.is_valid(created) then
            host = created
        end
    end
    if not U.is_valid(host) then
        host = construct_umg_object("/Script/UMG.UserWidget", pc)
    end
    if not U.is_valid(host) then
        return false
    end

    local widget_tree = U.get(host, "WidgetTree", nil)
    local outer = U.is_valid(widget_tree) and widget_tree or host
    local canvas = construct_umg_object("/Script/UMG.CanvasPanel", outer)
    if not U.is_valid(canvas) then
        U.call(host, "RemoveFromParent")
        return false
    end
    if U.is_valid(widget_tree) then
        pcall(function() widget_tree.RootWidget = canvas end)
    end
    U.call(canvas, "SetVisibility", 4) -- SelfHitTestInvisible

    local krl = U.static_find("/Script/Engine.Default__KismetRenderingLibrary")
    if not U.is_valid(krl) then
        U.call(host, "RemoveFromParent")
        return false
    end
    local ok_tex, texture = U.call(krl, "ImportFileAsTexture2D", pc, self.asset_path)
    if not (ok_tex and U.is_valid(texture)) then
        local now = os.clock()
        if self.log and (self._last_fail_log == nil or (now - self._last_fail_log) >= 30.0) then
            self._last_fail_log = now
            self.log("3rdeye marker texture unavailable: " .. tostring(self.asset_path))
        end
        U.call(host, "RemoveFromParent")
        return false
    end

    local image = construct_umg_object("/Script/UMG.Image", outer)
    if not U.is_valid(image) then
        U.call(host, "RemoveFromParent")
        return false
    end
    local ok_brush = U.call(image, "SetBrushFromTexture", texture, false)
    if not ok_brush then
        U.call(host, "RemoveFromParent")
        return false
    end

    local ok_slot = apply_layout(canvas, image, {
        anchor = self.anchor,
        align = self.align,
        pos = self.pos,
        size = self.size,
    })
    if not ok_slot then
        U.call(host, "RemoveFromParent")
        return false
    end
    U.call(image, "SetVisibility", 1) -- Collapsed until 3rdeye is enabled

    -- Keep the host passive. The eye image is also HitTestInvisible when shown.
    U.call(host, "SetVisibility", 3)
    local ok_add = U.call(host, "AddToViewport", self.z_order)
    if not ok_add then
        U.call(host, "RemoveFromParent")
        return false
    end

    -- Strong references keep the host, imported texture and image alive.
    self.host = host
    self.canvas = canvas
    self.image = image
    self.texture = texture
    return true
end

function Marker:show()
    if not self:mount() then
        return false
    end
    U.call(self.image, "SetVisibility", self._occluded and 1 or 3) -- 1 Collapsed, 3 HitTestInvisible
    if self._occluded then
        self.visible = true
        self._fade_generation = self._fade_generation + 1
        U.call(self.image, "SetRenderOpacity", 1.0)
        return true
    end
    if self.visible then
        self._fade_generation = self._fade_generation + 1
        U.call(self.image, "SetRenderOpacity", 1.0)
        return true
    end

    self.visible = true
    U.call(self.image, "SetRenderOpacity", 0.0)
    local generation = self._fade_generation
    local image = self.image
    if not timers.available() then
        U.call(image, "SetRenderOpacity", 1.0)
        return true
    end

    local started = os.clock()
    local fade_seconds = 0.28
    local function fade_tick()
        if not self.visible or self._fade_generation ~= generation or not U.is_valid(image) then
            return
        end
        local progress = (os.clock() - started) / fade_seconds
        if progress >= 1.0 then
            U.call(image, "SetRenderOpacity", 1.0)
            return
        end
        local eased = progress * progress * (3.0 - 2.0 * progress)
        U.call(image, "SetRenderOpacity", eased)
        timers.after(25, fade_tick)
    end
    timers.after(25, fade_tick)
    return true
end

function Marker:set_occluded(hidden)
    hidden = hidden == true
    if self._occluded == hidden then
        return
    end
    self._occluded = hidden
    if not U.is_valid(self.image) then
        return
    end
    if hidden then
        -- Cancel any in-progress fade, but keep self.visible so the icon can
        -- reappear when the menu closes.
        self._fade_generation = self._fade_generation + 1
        U.call(self.image, "SetVisibility", 1) -- Collapsed
        U.call(self.image, "SetRenderOpacity", 1.0)
    elseif self.visible then
        U.call(self.image, "SetVisibility", 3) -- HitTestInvisible
        U.call(self.image, "SetRenderOpacity", 1.0)
    else
        U.call(self.image, "SetVisibility", 1) -- Collapsed
        U.call(self.image, "SetRenderOpacity", 1.0)
    end
end

function Marker:hide()
    self.visible = false
    self._fade_generation = self._fade_generation + 1
    if U.is_valid(self.image) then
        U.call(self.image, "SetVisibility", 1) -- Collapsed
        U.call(self.image, "SetRenderOpacity", 1.0)
    end
end

return Marker
