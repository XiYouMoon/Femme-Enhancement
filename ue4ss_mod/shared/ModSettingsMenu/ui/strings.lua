-- ModSettingsMenu.ui.strings: the menu's own words in 18 locales, and the lookup of a page's own words.
--
-- Locales: en ar cs de es fr hu it ja ko pl pt-br ru th tr uk zh-cn zh-tw. The game's culture names (ja, zh-Hans,
-- zh-Hant, pt-BR, es-419) map onto them with S.locale_of.
-- Human-facing text rule: no em or en dashes, no double hyphens and no semicolons as punctuation.
--
-- The words themselves live in strings_text.lua ({id = {locale = text}}).
-- Page words: a label is a string or {id = "x", vars = {...}}. It is looked up in the page's own table for the locale,
-- then its English, then shown as plain text (S.page_t).
local S = {}

S.LOCALES = { "en", "ar", "cs", "de", "es", "fr", "hu", "it", "ja", "ko", "pl", "pt-br", "ru", "th", "tr", "uk", "zh-cn", "zh-tw" }
local AVAILABLE = {}
for _, l in ipairs(S.LOCALES) do AVAILABLE[l] = true end

S.text = require("ModSettingsMenu.ui.strings_text")

-- The UI locale of any code the game or the player gives ("ja", "zh-Hans", "pt-BR", "es-419", "de_AT"). "en" when unknown.
function S.locale_of(code)
  local v = tostring(code or ""):lower():gsub("_", "-"):gsub("^%s+", ""):gsub("%s+$", "")
  if v == "" then return "en" end
  if AVAILABLE[v] then return v end
  if v == "pt" or v:sub(1, 3) == "pt-" then return "pt-br" end
  if v == "zh-hant" or v:sub(1, 8) == "zh-hant-" or v == "zh-tw" or v == "zh-hk" or v == "zh-mo" then return "zh-tw" end
  if v == "zh" or v:sub(1, 3) == "zh-" then return "zh-cn" end
  local base = v:match("^([a-z]+)")
  if base and AVAILABLE[base] then return base end
  return "en"
end

local current = "en"
function S.set_locale(code) current = S.locale_of(code) return current end
function S.locale() return current end

local function fill(text, vars)
  if type(vars) ~= "table" then return text end
  return (text:gsub("{([%w_]+)}", function(name)
    local v = vars[name]
    if v == nil then return "{" .. name .. "}" end
    return tostring(v)
  end))
end
S.fill = fill

-- The menu's own text of `id` in `locale` (default: the current one). An unknown id returns the id itself.
function S.t(id, vars, locale)
  local code = locale and S.locale_of(locale) or current
  local ours = S.text[id]
  local text = (ours and (ours[code] or ours.en)) or tostring(id)
  return fill(text, vars)
end

-- A page's label: label is a string or {id = "x", vars = {...}} (also {t = "x"}). strings is the page's own table
-- {locale = {id = text}}. Vars that are labels themselves ({id = ...}) are looked up too, one level deep.
function S.page_t(label, strings, locale)
  local code = locale and S.locale_of(locale) or current
  local id, vars = label, nil
  if type(label) == "table" then id, vars = label.id or label.t, label.vars end
  if id == nil then return "" end
  id = tostring(id)
  local text = id
  if type(strings) == "table" then
    local own = type(strings[code]) == "table" and strings[code][id]
    local en = type(strings.en) == "table" and strings.en[id]
    if type(own) == "string" then text = own elseif type(en) == "string" then text = en end
  end
  if type(vars) == "table" then
    local filled = {}
    for k, v in pairs(vars) do
      if type(v) == "table" then filled[k] = S.page_t(v, strings, code) else filled[k] = v end
    end
    text = fill(text, filled)
  end
  return text
end

-- [{id, locale}] of texts that would fall back to English (a test refuses any).
function S.missing()
  local gaps = {}
  for id, byLocale in pairs(S.text) do
    for _, l in ipairs(S.LOCALES) do
      if type(byLocale[l]) ~= "string" or byLocale[l] == "" then gaps[#gaps + 1] = { id = id, locale = l } end
    end
  end
  return gaps
end

return S
