-- ModSettingsMenu.ui.hotkeys: the keys a hotkey row may hold, their labels and Windows key codes.
--
-- Only keys that type no text and that the menu does not use itself can be picked: F1 to F12, Insert, Delete, Home,
-- End, Page Up, Page Down and Pause. Names are UE4SS Key names. VK holds the Windows virtual key codes, for a mod that
-- reads a key outside UE4SS (GetAsyncKeyState).
--
-- The menu key is a chord: a modifier plus one of the F keys (default Ctrl+F10). Other mods of this game use F6, F7,
-- F8 and F10 as plain keys (Last Call, Drunken Cheating, the FOV mod).
local H = {}

H.KEYS = { "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
  "INS", "DEL", "HOME", "END", "PAGE_UP", "PAGE_DOWN", "PAUSE" }

H.VK = { F1 = 0x70, F2 = 0x71, F3 = 0x72, F4 = 0x73, F5 = 0x74, F6 = 0x75, F7 = 0x76, F8 = 0x77, F9 = 0x78, F10 = 0x79,
  F11 = 0x7A, F12 = 0x7B, INS = 0x2D, DEL = 0x2E, HOME = 0x24, ["END"] = 0x23, PAGE_UP = 0x21, PAGE_DOWN = 0x22, PAUSE = 0x13 }

-- What a key cap shows (keyboard labels stay English in every language, as printed on the keys).
H.LABEL = { INS = "Insert", DEL = "Delete", HOME = "Home", ["END"] = "End", PAGE_UP = "Page Up", PAGE_DOWN = "Page Down", PAUSE = "Pause" }

-- The menu key: a modifier (UE4SS ModifierKey name) and an F key. "CONTROL+F10" is the default.
H.MENU_DEFAULT = "CONTROL+F10"
H.MENU_MODS = { "CONTROL", "SHIFT", "ALT" }
H.MOD_LABEL = { CONTROL = "Ctrl", SHIFT = "Shift", ALT = "Alt" }
H.MENU_KEYS = { "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12" }

local ALLOWED = {}
for _, k in ipairs(H.KEYS) do ALLOWED[k] = true end

function H.allowed(name) return type(name) == "string" and ALLOWED[name] == true end
function H.label(name) return H.LABEL[name] or tostring(name) end

-- "CONTROL+F10" -> "CONTROL", "F10", or nil when it is not a menu chord we offer. Alt+F4 is never offered.
function H.parse_chord(chord)
  if type(chord) ~= "string" then return nil end
  local mod, key = chord:match("^(%u+)%+(F%d+)$")
  if not (mod and key and H.MOD_LABEL[mod]) then return nil end
  local okKey = false
  for _, k in ipairs(H.MENU_KEYS) do if k == key then okKey = true end end
  if not okKey or (mod == "ALT" and key == "F4") then return nil end
  return mod, key
end

-- "CONTROL+F10" -> "Ctrl+F10"
function H.chord_label(chord)
  local mod, key = H.parse_chord(chord)
  if not mod then return tostring(chord) end
  return H.MOD_LABEL[mod] .. "+" .. key
end

-- Every menu chord a player can pick, in the order the menu's own page steps through them.
function H.menu_chords()
  local out = {}
  for _, mod in ipairs(H.MENU_MODS) do
    for _, key in ipairs(H.MENU_KEYS) do
      if not (mod == "ALT" and key == "F4") then out[#out + 1] = mod .. "+" .. key end
    end
  end
  return out
end

return H
