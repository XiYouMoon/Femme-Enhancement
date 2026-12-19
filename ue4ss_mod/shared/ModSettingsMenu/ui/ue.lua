-- ModSettingsMenu.ui.ue: small defensive helpers over the UE4SS v4 Lua API for the menu widgets.
-- Every UE call runs under pcall, every object is IsValid checked, globals are looked up at call time (so the
-- offline stubs work), no TMap is iterated, nothing is scanned per tick. Code written for this mod after reading
-- PukeyModKit's ui.lua (no licence, so nothing is copied).
local U = {}

local function g(name) return rawget(_G, name) end
U.g = g

-- UE4SS objects are userdata. The offline stubs use tables whose metatable has __pdev_ue = true.
local function is_ue(v)
  if type(v) == "userdata" then return true end
  if type(v) == "table" then
    local mt = getmetatable(v)
    return type(mt) == "table" and rawget(mt, "__pdev_ue") == true
  end
  return false
end
U.is_ue = is_ue

function U.valid(obj)
  if not is_ue(obj) then return false end
  local ok, v = pcall(function() return obj:IsValid() end)
  return ok and v == true
end

function U.full_name(obj)
  if not U.valid(obj) then return nil end
  local ok, n = pcall(function() return obj:GetFullName() end)
  if ok and type(n) == "string" then return n end
  return nil
end

local function is_default(obj)
  local n = U.full_name(obj)
  return n ~= nil and n:find("Default__", 1, true) ~= nil
end

-- Calls obj:method(...) under pcall. Returns ok, result1, result2.
function U.call(obj, method, ...)
  if not U.valid(obj) then return false, "invalid object for " .. tostring(method) end
  local args = table.pack(...)
  return pcall(function() return obj[method](obj, table.unpack(args, 1, args.n)) end)
end

function U.set(obj, prop, value)
  if not U.valid(obj) then return false end
  return (pcall(function() obj[prop] = value end))
end

function U.get(obj, prop)
  if not U.valid(obj) then return nil end
  local ok, v = pcall(function() return obj[prop] end)
  if ok then return v end
  return nil
end

function U.static(path)
  local f = g("StaticFindObject")
  if not f then return nil end
  local ok, o = pcall(f, path)
  if ok and U.valid(o) then return o end
  return nil
end

-- FindFirstOf, skipping class default objects.
function U.first_of(class)
  local f = g("FindFirstOf")
  if not f then return nil end
  local ok, o = pcall(f, class)
  if ok and U.valid(o) and not is_default(o) then return o end
  local fa = g("FindAllOf")
  if not fa then return nil end
  local okA, list = pcall(fa, class)
  if okA and type(list) == "table" then
    for _, x in ipairs(list) do
      if U.valid(x) and not is_default(x) then return x end
    end
  end
  return nil
end

local function helpers()
  local ok, h = pcall(require, "UEHelpers")
  if ok and type(h) == "table" then return h end
  return nil
end

function U.player_controller()
  local h = helpers()
  if h and h.GetPlayerController then
    local ok, pc = pcall(h.GetPlayerController)
    if ok and U.valid(pc) then return pc end
  end
  return U.first_of("PlayerController")
end

function U.world()
  local h = helpers()
  if h and h.GetWorld then
    local ok, w = pcall(h.GetWorld)
    if ok and U.valid(w) then return w end
  end
  return U.first_of("World")
end

-- The address of the current world: changes on every map load, 0 when there is none.
function U.world_addr()
  local w = U.world()
  if not w then return 0 end
  local ok, a = pcall(function() return w:GetAddress() end)
  if ok and type(a) == "number" then return a end
  return 0
end

function U.text(s)
  local FText = g("FText")
  if not FText then return s end
  local ok, t = pcall(FText, tostring(s or ""))
  if ok then return t end
  return s
end

function U.name(s)
  local FName = g("FName")
  if not FName then return s end
  local ok, n = pcall(FName, tostring(s))
  if ok then return n end
  return s
end

-- An FText or FString to a Lua string.
function U.to_string(v)
  if type(v) == "string" then return v end
  if v == nil then return nil end
  local ok, s = pcall(function() return v:ToString() end)
  if ok and type(s) == "string" then return s end
  return nil
end

function U.wbl() return U.static("/Script/UMG.Default__WidgetBlueprintLibrary") end

-- The clipboard's text, read through the Low Entry Extended Standard Library the game ships (its ClipboardGet).
-- Live round 8: Slate's own Ctrl+V never reaches a field we build in this game, typed letters do. Returns the
-- text, or nil and why. The caller owns the text: never log it.
U.CLIPBOARD_LIB = "/Script/LowEntryExtendedStandardLibrary.Default__LowEntryExtendedStandardLibrary"
function U.clipboard()
  local lib = U.static(U.CLIPBOARD_LIB)
  if not lib then return nil, "no clipboard reader" end
  local ok, v = pcall(function() return lib:ClipboardGet() end)
  if not ok then return nil, "clipboard read failed" end
  local s = U.to_string(v)
  if s == nil then return nil, "clipboard read gave no text" end
  return s
end

-- A game instance subsystem by class name (BCS_InputLockSubsystem). SubsystemBlueprintLibrary first (never a stale
-- object), FindFirstOf as the fallback.
function U.game_instance_subsystem(className, pc)
  local sbl = U.static("/Script/Engine.Default__SubsystemBlueprintLibrary")
  local cls = U.static("/Script/Bacchus." .. className)
  pc = pc or U.player_controller()
  if sbl and cls and pc then
    local ok, s = pcall(function() return sbl:GetGameInstanceSubsystem(pc, cls) end)
    if ok and U.valid(s) then return s end
  end
  return U.first_of(className)
end

-- The game's culture code ("ja", "zh-Hans", "pt-BR"), or nil.
function U.game_culture()
  local lib = U.static("/Script/Engine.Default__KismetInternationalizationLibrary")
  if not lib then return nil end
  for _, fn in ipairs({ "GetCurrentLanguage", "GetCurrentCulture" }) do
    local ok, v = pcall(function() return lib[fn](lib) end)
    local s = ok and U.to_string(v) or nil
    if s and s ~= "" then return s end
  end
  return nil
end

-- Colours. "#rrggbb" or "#rrggbbaa" (sRGB) to an FLinearColor table.
local function lin(c)
  c = c / 255
  if c <= 0.04045 then return c / 12.92 end
  return ((c + 0.055) / 1.055) ^ 2.4
end
function U.color(hex, alpha)
  if type(hex) == "table" then return hex end
  local s = tostring(hex or ""):gsub("^#", "")
  local r, gg, b = tonumber(s:sub(1, 2), 16), tonumber(s:sub(3, 4), 16), tonumber(s:sub(5, 6), 16)
  if not (r and gg and b) then return { R = 1, G = 1, B = 1, A = alpha or 1 } end
  local a = tonumber(s:sub(7, 8), 16)
  return { R = lin(r), G = lin(gg), B = lin(b), A = alpha or (a and a / 255) or 1 }
end
function U.slate_color(c) return { SpecifiedColor = c, ColorUseRule = 0 } end

-- The game's own font (it carries the glyphs of the game's 15 languages, the engine font has no CJK).
-- One FindAllOf when a widget is built, never per tick. A fixed path can be given (opts.fontPath).
local fontCache = { addr = -1, font = nil }
function U.game_font(path)
  if path then
    local f = U.static(path)
    if f then return f end
  end
  local addr = U.world_addr()
  if fontCache.addr == addr and U.valid(fontCache.font) then return fontCache.font end
  fontCache.addr, fontCache.font = addr, nil
  local fa = g("FindAllOf")
  if not fa then return nil end
  local ok, list = pcall(fa, "Font")
  if not ok or type(list) ~= "table" then return nil end
  local fallback
  for _, f in ipairs(list) do
    local n = U.full_name(f)
    if n and not n:find("Default__", 1, true) then
      if n:find("/Game/", 1, true) then fontCache.font = f return f end
      fallback = fallback or f
    end
  end
  fontCache.font = fallback
  return fallback
end

-- Writes one nested field, obj.A.B.C = value, under pcall (struct wrappers may have no IsValid of their own).
function U.set_path(obj, path, value)
  if not U.valid(obj) then return false end
  return (pcall(function()
    local o = obj
    for i = 1, #path - 1 do o = o[path[i]] end
    o[path[#path]] = value
  end))
end

-- Text block styling. Single field writes only (rule: never copy a struct from one object to another).
function U.style_text(tb, text, size, color, font)
  if font then U.set_path(tb, { "Font", "FontObject" }, font) end
  if size then U.set_path(tb, { "Font", "Size" }, size) end
  if color then U.call(tb, "SetColorAndOpacity", U.slate_color(color)) end
  if text ~= nil then U.call(tb, "SetText", U.text(text)) end
end

------------------------------------------------------------------------------------------------------------------------
-- Widget building. One UserWidget per window, a WidgetTree, children constructed with the tree as outer.
-- Children stay referenced by the tree (slots are UPROPERTYs) and the UserWidget by the viewport, so nothing is held
-- by Lua alone. No runtime textures at all (the 60 s texture collection crash cannot happen).
------------------------------------------------------------------------------------------------------------------------
local serial = 0
local function unique(base)
  serial = serial + 1
  return string.format("%s_%d", base, serial)
end
U.unique = unique

-- Returns a builder {widget, tree, new(classShort, base)} or nil, err.
function U.new_user_widget(base)
  local wbl, pc, world = U.wbl(), U.player_controller(), U.world()
  local uw = U.static("/Script/UMG.UserWidget")
  local construct = g("StaticConstructObject")
  if not (wbl and pc and world and uw and construct) then return nil, "UMG, world or player controller not ready" end
  local ok, w = pcall(function() return wbl:Create(world, uw, pc) end)
  if not ok or not U.valid(w) then return nil, "WidgetBlueprintLibrary:Create failed: " .. tostring(w) end
  if not U.valid(U.get(w, "WidgetTree")) then
    local treeCls = U.static("/Script/UMG.WidgetTree")
    if not treeCls then return nil, "no WidgetTree class" end
    local okT, tree = pcall(construct, treeCls, w, U.name(unique(base .. "_Tree")))
    if not okT or not U.valid(tree) then return nil, "WidgetTree construct failed" end
    U.set(w, "WidgetTree", tree)
  end
  local tree = U.get(w, "WidgetTree")
  if not U.valid(tree) then return nil, "WidgetTree missing" end
  local b = { widget = w, tree = tree, base = base }
  function b.new(classShort, part)
    local cls = U.static("/Script/UMG." .. classShort)
    if not cls then error("no UMG class " .. classShort) end
    local okC, o = pcall(construct, cls, tree, U.name(unique(base .. "_" .. (part or classShort))))
    if not okC or not U.valid(o) then error("construct " .. classShort .. " failed: " .. tostring(o)) end
    return o
  end
  return b
end

-- Removes a UserWidget from the viewport. Never throws.
function U.remove(w)
  if U.valid(w) then
    U.call(w, "SetVisibility", 1)   -- Collapsed
    U.call(w, "RemoveFromParent")
  end
end

-- Canvas slot placement: anchors and alignment as fractions of the viewport, size in Slate units.
function U.place(slot, ax, ay, alignX, alignY, w, h, autoSize)
  if not U.valid(slot) then return end
  U.call(slot, "SetAnchors", { Minimum = { X = ax, Y = ay }, Maximum = { X = ax, Y = ay } })
  U.call(slot, "SetAlignment", { X = alignX, Y = alignY })
  U.call(slot, "SetPosition", { X = 0, Y = 0 })
  if w and h then U.call(slot, "SetSize", { X = w, Y = h }) end
  if autoSize then U.call(slot, "SetAutoSize", true) end
end

function U.pad(slot, l, t, r, b)
  if U.valid(slot) then U.call(slot, "SetPadding", { Left = l, Top = t, Right = r, Bottom = b }) end
end

-- Canvas slot that covers the whole viewport (a dim layer behind a card).
function U.fill(slot)
  if not U.valid(slot) then return end
  U.call(slot, "SetAnchors", { Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
  U.call(slot, "SetOffsets", { Left = 0, Top = 0, Right = 0, Bottom = 0 })
end

-- Rounded corners on a Border's brush: FSlateBrush DrawAs RoundedBox (ESlateBrushDrawType 4 in UE5) and the outline
-- settings' corner radii, single field writes before the widget is shown. If the build does not take the writes from
-- Lua the brush stays a plain box (square corners), which is the design's own fallback.
U.ROUNDED = true
function U.round(border, radius)
  if not U.ROUNDED or not radius or radius <= 0 then return false end
  if not U.set_path(border, { "Background", "DrawAs" }, 4) then return false end
  U.set_path(border, { "Background", "OutlineSettings", "RoundingType" }, 0)   -- FixedRadius
  U.set_path(border, { "Background", "OutlineSettings", "Width" }, 0)
  return U.set_path(border, { "Background", "OutlineSettings", "CornerRadii" }, { X = radius, Y = radius, Z = radius, W = radius })
end

-- How many Slate units one design pixel of the 1280 x 720 mock-up is on this screen: the viewport height in pixels over
-- 720, divided by the DPI scale Slate applies to viewport widgets (Clear Head reads the same two values). So the card
-- keeps its share of the screen at any resolution and 20 px text at 720p stays 20 px. 1.5 (the engine's default DPI
-- curve) when the viewport cannot be read.
function U.ui_scale(pc)
  local wll = U.static("/Script/UMG.Default__WidgetLayoutLibrary")
  pc = pc or U.player_controller()
  if not (wll and pc) then return 1.5 end
  local okS, size = U.call(wll, "GetViewportSize", pc)
  local okD, dpi = U.call(wll, "GetViewportScale", pc)
  local h = nil
  if okS and size ~= nil then
    local okY, y = pcall(function() return size.Y end)
    h = okY and tonumber(y) or nil
  end
  dpi = okD and tonumber(dpi) or nil
  if not (h and h > 0 and h == h and dpi and dpi > 0 and dpi == dpi) then return 1.5 end
  local k = (h / 720) / dpi
  if k < 0.5 then k = 0.5 elseif k > 4 then k = 4 end
  return k
end

-- Whether the mouse moved since the last call for this state table (live round 9: a mouse resting over the card took the
-- selection when the card opened or its rows shifted). The first call after state.mouse = nil only records the position
-- and says false. nil when the position cannot be read (the caller then keeps its old behaviour).
function U.mouse_moved(state)
  local wll = U.static("/Script/UMG.Default__WidgetLayoutLibrary")
  if not wll then return nil end
  local ok, v = U.call(wll, "GetMousePositionOnPlatform")
  if not ok or v == nil then return nil end
  local okX, x = pcall(function() return tonumber(v.X) end)
  local okY, y = pcall(function() return tonumber(v.Y) end)
  if not (okX and okY and x and y) then return nil end
  local last = state.mouse
  state.mouse = { x = x, y = y }
  if last == nil then return false end
  return math.abs(x - last.x) > 0.5 or math.abs(y - last.y) > 0.5
end

-- The game viewport's mouse capture mode (UGameplayStatics Get/SetViewportMouseCaptureMode, UE 5 UFunctions).
-- EMouseCaptureMode: 0 NoCapture, 1 CapturePermanently, 2 CapturePermanently_IncludingInitialMouseDown,
-- 3 CaptureDuringMouseDown, 4 CaptureDuringRightMouseDown. The game's DefaultInput.ini sets 2, so while it plays the
-- viewport owns the mouse (live round 14: hover never showed on our panel and every click went to the game).
U.NO_CAPTURE = 0
function U.capture_mode()
  local gs = U.static("/Script/Engine.Default__GameplayStatics")
  local world = U.world()
  if not (gs and world) then return nil end
  local ok, m = U.call(gs, "GetViewportMouseCaptureMode", world)
  if ok and type(m) == "number" then return m end
  return nil
end
function U.set_capture_mode(mode)
  local gs = U.static("/Script/Engine.Default__GameplayStatics")
  local world = U.world()
  if not (gs and world and type(mode) == "number") then return false end
  return (U.call(gs, "SetViewportMouseCaptureMode", world, mode))
end

-- The mouse position (Slate absolute, desktop pixels) or nil.
function U.mouse_pos()
  local wll = U.static("/Script/UMG.Default__WidgetLayoutLibrary")
  if not wll then return nil end
  local ok, v = U.call(wll, "GetMousePositionOnPlatform")
  if not ok or v == nil then return nil end
  local okX, x = pcall(function() return tonumber(v.X) end)
  local okY, y = pcall(function() return tonumber(v.Y) end)
  if okX and okY and x and y then return x, y end
  return nil
end

-- Which button the mouse is on: ModSettingsMenu.ui.layout pick (Slate's hover, else our own layout against the cursor). The round
-- 14 route through GetCachedGeometry is gone: through UE4SS it is an empty struct (live round 15).

-- Whether a text field holds the keyboard focus: the field itself or its inner Slate text (an EditableTextBox hands the
-- focus to its inner field). nil when neither call answers.
function U.field_focused(field)
  local okF, f = U.call(field, "HasKeyboardFocus")
  local okD, d = U.call(field, "HasFocusedDescendants")
  if (okF and f == true) or (okD and d == true) then return true end
  if (okF and f == false) or (okD and d == false) then return false end
  return nil
end

-- Keyboard focus into a text field, in two steps (live round 10). The game's menus are
-- UINavigation 3.15 widgets: while one of them is on the focus path, every focus change reaches its
-- UUINavWidget::HandleOnFocusChanging, and a new focus whose last Slate widget type is not in UINavSettings
-- AllowedWidgetTypesToFocus (SObjectWidget, SButton, SUINavButton, SSpinBox, SEditableText, SMultilineEditableText) is
-- sent straight back to the menu (Widget->SetFocus). A UMG EditableTextBox is an SEditableTextBox, not in that list, so
-- at the title our field lost the focus every time it got it. Our card's root is a focusable UserWidget (SObjectWidget,
-- allowed): the focus goes there first, which takes the menu off the focus path, then into the field, which the menu
-- no longer sees.
--
-- The root must really be focusable: UUserWidget SetIsFocusable is not a UFunction in this build (live round 10, the
-- call failed and bIsFocusable read false), so U.focusable writes the bIsFocusable property as well.
--
-- Also proven in round 10: the input mode's widget to focus (SetInputMode_UIOnlyEx) must be the FIELD, not the root.
-- Slate keeps handing the focus back to that widget (the viewport's widget to focus on activate) every frame at the
-- boot, movie and title screens, so with the root there our field lost the focus to the root within one tick.
function U.focusable(widget)
  U.call(widget, "SetIsFocusable", true)
  U.set(widget, "bIsFocusable", true)
  return U.get(widget, "bIsFocusable") == true
end

function U.focus_field(root, field)
  if root then U.call(root, "SetKeyboardFocus") end
  if field then return (U.call(field, "SetKeyboardFocus")) end
  return false
end

-- Who has the keyboard focus when our field lost it, for the log: "game menu" (the UINavigation menu or a part of it),
-- "our card" (the root has it), or "elsewhere".
function U.focus_owner(root)
  local comp = U.first_of("UINavPCComponent")
  local menu = comp and U.get(comp, "ActiveWidget")
  if U.valid(menu) then
    local _, a = U.call(menu, "HasAnyUserFocus")
    local _, d = U.call(menu, "HasFocusedDescendants")
    if a == true or d == true then return "game menu" end
  end
  if root then
    local _, r = U.call(root, "HasKeyboardFocus")
    if r == true then return "our card" end
  end
  return "elsewhere"
end

-- Runs fn on the game thread when UE4SS offers it (key bind callbacks may arrive on another thread).
function U.on_game_thread(fn)
  local ex = g("ExecuteInGameThread")
  if ex then
    local ok = pcall(ex, fn)
    if ok then return end
  end
  pcall(fn)
end

return U
