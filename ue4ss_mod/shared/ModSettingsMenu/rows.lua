-- ModSettingsMenu.rows: what a row is and which values it takes. Shared by the host (checks every spec and value) and
-- the client library (page:get gives a value only when it fits its row).
--
-- Row types: header, switch, choice, slider, text, secret, button, info, hotkey. A type the host does not know is drawn
-- as an info row saying it needs a newer menu (new row types do not raise the protocol version).
local Hotkeys = require("ModSettingsMenu.ui.hotkeys")

local R = {}

R.TYPES = { header = true, switch = true, choice = true, slider = true, text = true, secret = true, button = true,
  info = true, hotkey = true }
R.VALUED = { switch = true, choice = true, slider = true, text = true, hotkey = true }
R.SELECTABLE = { switch = true, choice = true, slider = true, text = true, secret = true, button = true, hotkey = true,
  info = false, header = false }

R.LIMITS = { mods = 40, rows = 100, label = 200, info = 4000, text = 200, choices = 200, steps = 3 }

-- The choices of a choice row as {value, label, help} tables. Plain values are their own labels.
function R.choices(row)
  local out = {}
  for _, c in ipairs(type(row) == "table" and type(row.choices) == "table" and row.choices or {}) do
    if type(c) == "table" then
      if c.value ~= nil then out[#out + 1] = { value = c.value, label = c.label ~= nil and c.label or tostring(c.value), help = c.help } end
    elseif type(c) == "string" or type(c) == "number" or type(c) == "boolean" then
      out[#out + 1] = { value = c, label = tostring(c) }
    end
  end
  return out
end

function R.num(v, fallback)
  v = tonumber(v)
  if v == nil or v ~= v or v == math.huge or v == -math.huge then return fallback end
  return v
end

-- A slider's range: min, max, step (step > 0, max > min).
function R.range(row)
  local min, max = R.num(row.min, 0), R.num(row.max, 100)
  if max <= min then max = min + 1 end
  local step = R.num(row.step, 1)
  if step <= 0 then step = 1 end
  return min, max, step
end

-- The row's own default value.
function R.default(row)
  local t = row.type
  if t == "switch" then return row.default == true end
  if t == "choice" then
    local cs = R.choices(row)
    for _, c in ipairs(cs) do if c.value == row.default then return row.default end end
    return cs[1] and cs[1].value or nil
  end
  if t == "slider" then
    local min, max = R.range(row)
    local d = R.num(row.default, min)
    if d < min then d = min elseif d > max then d = max end
    return d
  end
  if t == "text" then return type(row.default) == "string" and row.default or "" end
  if t == "hotkey" then return Hotkeys.allowed(row.default) and row.default or nil end
  return nil
end

local function snap(v, min, max, step)
  local n = math.floor((v - min) / step + 0.5)
  local out = min + n * step
  if out > max then out = max end
  if out < min then out = min end
  -- whole numbers stay whole (no 120.00000001)
  if math.abs(out - math.floor(out + 0.5)) < 1e-9 then out = math.floor(out + 0.5) end
  return out
end
R.snap = snap

-- Whether v fits the row. Returns true and the value to keep (a slider value snapped onto its step), or false and a
-- reason.
function R.check(row, v)
  local t = row.type
  if t == "switch" then
    if type(v) ~= "boolean" then return false, "not on or off" end
    return true, v
  end
  if t == "choice" then
    for _, c in ipairs(R.choices(row)) do if c.value == v then return true, v end end
    return false, "not one of the choices"
  end
  if t == "slider" then
    local n = R.num(v, nil)
    if n == nil then return false, "not a number" end
    local min, max, step = R.range(row)
    if n < min or n > max then return false, "out of range" end
    return true, snap(n, min, max, step)
  end
  if t == "text" then
    if type(v) ~= "string" then return false, "not text" end
    local max = math.floor(R.num(row.max, R.LIMITS.text))
    if #v > max then return false, "too long" end
    if v:find("[%c]") then return false, "control characters" end
    if type(row.pattern) == "string" and v ~= "" then
      local okP, hit = pcall(string.find, v, row.pattern)
      if okP and not hit then return false, "does not match the pattern" end
    end
    return true, v
  end
  if t == "hotkey" then
    if not Hotkeys.allowed(v) then return false, "not a key the menu offers" end
    return true, v
  end
  return false, "this row has no value"
end

-- Whether the host keeps this row's value (store = false: the mod owns it and sends it with page:set).
function R.stored(row)
  return R.VALUED[row.type] == true and row.store ~= false
end

return R
