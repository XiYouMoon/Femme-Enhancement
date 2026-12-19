-- Happy Hour: a small example mod for Mod Settings Menu. It shows every row type and does no game work of its own.
-- Copy the HappyHour folder into ue4ss\Mods, add an empty enabled.txt beside Scripts, start the game, press Ctrl+F10.
local ok, MSM = pcall(require, "ModSettingsMenu")
if not ok then
  print("[HappyHour] Mod Settings Menu is not installed: defaults only\n")
  MSM = nil
end

local defaults = { enabled = true, speed = 100, mood = "calm", name = "", toggleKey = "F9" }

local STRINGS = {
  en = {
    title = "Happy Hour", general = "General", enabled = "Happy Hour on", speed = "Drink speed",
    mood = "Mood", calm = "Calm", wild = "Wild", name = "Bar name", toggleKey = "Turn on or off",
    reset = "Reset to defaults", ["reset.button"] = "Reset", status = "Status", about = "About",
    ["help.speed"] = "How fast the glasses go down. 100 is the game's own speed.",
    ["help.mood"] = "Calm keeps the bar quiet. Wild turns the music up.",
    ["help.toggleKey"] = "Press Enter, then the key that turns Happy Hour on or off.",
    ["help.reset"] = "Puts every value on this page back to its default.",
    ["notice.on"] = "Happy Hour is on.", ["notice.off"] = "Happy Hour is off.",
    ["status.on"] = "On", ["status.off"] = "Off", ["status.ready"] = "Speed {speed}, mood {mood}.",
    ["status.text"] = "An example page. It changes nothing in the game.",
  },
  ja = { title = "ハッピーアワー", enabled = "ハッピーアワー オン", speed = "飲む速さ", mood = "ムード", calm = "おだやか", wild = "ワイルド" },
}

local page
local function value(id)
  if page then return page:get(id) end
  return defaults[id]
end

-- The mod's own game work goes here, for example a hook that reads value("speed").
local function apply()
  if not page then return end
  page:setPageStatus(value("enabled") and "ok" or "warn", { id = "status.ready", vars = { speed = value("speed"), mood = { id = value("mood") } } },
    value("enabled") and "status.on" or "status.off")
end

if MSM then
  page = MSM.register{
    mod = "happy-hour", title = "title", version = "1.0.0", api = 1, strings = STRINGS, accent = "#e2b24c",
    rows = {
      { type = "header", label = "general" },
      { id = "enabled", type = "switch", label = "enabled", default = defaults.enabled },
      { id = "speed", type = "slider", label = "speed", help = "help.speed", parent = "enabled",
        min = 50, max = 200, step = 10, unit = "%", default = defaults.speed },
      { id = "mood", type = "choice", label = "mood", default = defaults.mood, parent = "enabled",
        choices = { { value = "calm", label = "calm", help = "help.mood" }, { value = "wild", label = "wild", help = "help.mood" } } },
      { id = "name", type = "text", label = "name", default = defaults.name, max = 24 },
      { id = "toggleKey", type = "hotkey", label = "toggleKey", help = "help.toggleKey", default = defaults.toggleKey },
      { id = "reset", type = "button", label = "reset", button = "reset.button", help = "help.reset" },
      { type = "header", label = "about" },
      { id = "status", type = "info", label = "status", text = "status.text" },
    },
  }
  -- register gives nil and a reason for a bad id or a second copy of this mod: this copy then runs on its defaults.
end

if page then
  page:onChange(function(id, v)
    if id == "enabled" then page:notice(v and "notice.on" or "notice.off") end
    apply()
  end)

  page:onButton(function(id)
    if id ~= "reset" then return end
    for k, v in pairs(defaults) do page:set(k, v) end
    apply()
  end)

  page:hotkey("toggleKey", function()
    page:set("enabled", not value("enabled"))
    page:notice(value("enabled") and "notice.on" or "notice.off")
    apply()
  end)
end

apply()
