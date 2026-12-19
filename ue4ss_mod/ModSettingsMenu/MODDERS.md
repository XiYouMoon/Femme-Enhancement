# Mod Settings Menu: guide for modders

Mod Settings Menu gives your UE4SS Lua mod a settings page in one shared menu (Ctrl+F10 by default). You write a list of rows, the menu draws them, takes the input, saves the values and calls you back. No widget code, no key binds for the menu, no file code. MIT licence.

Requires UE4SS v4 (Lua 5.4). Written and tested for PUKEY GODDESS SHOT TRICK on UE4SS 4.0.0.

## 1. How it works (one paragraph)

UE4SS gives every Lua mod its own Lua state, so one mod cannot call a function of another. The menu is therefore two parts: the **host** (`Mods\ModSettingsMenu`), the only mod that draws, and the **client library** (`Mods\shared\ModSettingsMenu\ModSettingsMenu.lua`) that your mod `require`s. The library runs in your state and talks to the host through UE4SS shared variables (`ModRef:SetSharedVariable`), which carry only strings and numbers. You never see that: you get plain Lua calls and callbacks. Changes reach your mod about one tick (100 ms) later.

## 2. Find the menu

```lua
local ok, MSM = pcall(require, "ModSettingsMenu")
if not ok then MSM = nil end   -- not installed: keep your defaults and run anyway
```

UE4SS puts `Mods\shared\?.lua` and `Mods\shared\?\?.lua` on every mod's `package.path`, so this works from any mod. A missing menu is never an error: your mod should still run on its defaults.

```lua
MSM.API            -- 1, the protocol this library speaks
MSM.VERSION        -- "1.0.3"
MSM.hostReady()    -- true once the host runs (its heartbeat is fresh)
MSM.hostInfo()     -- {api, version, locale, menuKey} or nil
MSM.require("1.0") -- true, false and a reason when the running host is older, nil while no host answers
MSM.locale()       -- the menu's language now ("ja"), "en" until the host answers
MSM.onLocale(function(code) end)
MSM.menuOpen()     -- true while the menu or one of its cards is open
MSM.menuKeyLabel() -- "Ctrl+F10", or what the player picked
```

## 3. Register a page

```lua
local page = MSM.register{
  mod = "happy-hour",       -- your id: lower case letters, numbers, - and _, up to 40 characters, unique
  title = "title",          -- a string id of your strings, or plain text
  version = "1.0.0",        -- shown beside the title
  api = 1,                  -- the protocol you wrote for (the host refuses a higher one)
  accent = "#e2b24c",       -- optional, your page's colour (the player may turn page colours off)
  strings = STRINGS,        -- optional, section 7
  rows = { ... },           -- section 4
  autoTick = true,          -- default: the library runs its own 100 ms game thread loop.
                            -- false: call MSM.tick() from your own loop instead
}
```

`register` returns at once, before the host has seen the page. It reads the saved values itself, so `page:get(id)` gives the player's value from the first line on. Every call is safe before the host runs: it is kept and sent when the host comes.

`register` can return `nil` and a reason, so check the result before you use it (`if not page then return end`, or run on defaults). It does so for a bad mod id, and when a **second copy** of your mod registers an id that another copy (another folder, a packaging mistake) holds already: both copies would write one page and one mailbox, so calls would repeat or get lost. The first copy to register keeps working unchanged, the second gets `nil, "two copies of this mod are installed"` and an error line in the log, and the menu shows "Two copies of this mod are installed." in the mod's list entry and at the top of its page. A reload of the same mod (UE4SS restarts its Lua state) is not a second copy: the copy is told apart by the script that calls `register`. A copy whose first one has not been heard for 5 seconds takes the id over.

## 4. Rows

Every row has `type` and `label` (a string id or plain text). All but `header` and `info` need an `id` (letters, numbers, `_ . -`, up to 64 characters, unique in your page). Optional on every row:

| Field | Meaning |
|---|---|
| `help` | one or two sentences in the footer while the row is selected |
| `parent`, `parent_value`, `parent_not` | show the row only while the row `parent` holds `parent_value` (or not `parent_not`). A switch parent: shown while it is on. A hidden row keeps its value |
| `hidden` | true hides the row |
| `disabled` | true greys the row, Enter shows its help instead |
| `store` | default true: the menu saves the value. false: your mod owns the value and sets it with `page:set` or `page:setValues` |

| Type | Fields | Shown as | Keys and mouse | You hear |
|---|---|---|---|---|
| `header` | `label` | small caps and a line | not selectable | nothing |
| `switch` | `default` (true or false) | On and Off | Left On, Right Off, Enter flips, click flips | `onChange(id, value, old)` |
| `choice` | `choices` (`{value, label, help}` or plain values), `default`, `display` (your words while no choice matches), `enter = "button"` (Enter sends `onButton` instead of stepping) | `< value >` | Left and Right step, Enter steps | `onChange` |
| `slider` | `min`, `max`, `step` (1), `unit`, `default` | the number and a bar | Left and Right step, sent once the keys rest 0.4 s | `onChange` |
| `text` | `default` (""), `max` (200), `pattern` (a Lua pattern), `placeholder`, `emptyLabel`, `entryTitle`, `steps` | the value, cut to fit | Enter opens a field page, Ctrl+V pastes, Enter saves, Esc goes back | `onChange` |
| `secret` | `steps` (up to 3), `entryTitle`, `placeholder`, `note`, `entryHelp`, `remove` (true: a Remove button with a confirm press), `addLabel`, `newLabel` | "Add", "Saved (ends in 9f2c)" or "Not accepted" | Enter opens a masked field page, Ctrl+V pastes, Enter saves, Delete or Remove twice removes | `onSecret(id, text)` once, `onRemove(id)` |
| `button` | `button` (the pill's words, default "Go") | an outlined pill | Enter or click | `onButton(id)` |
| `info` | `text` (the card draws up to 1200 bytes, about 1200 English letters or 400 Japanese characters, a longer text is cut with "..." and logged once) | label and a wrapped line | not selectable | nothing |
| `hotkey` | `default` (a key name), `bind` (default true: the library binds it in your mod), `menuBase` (false: refuse the plain key of the menu chord) | a key cap, "Press a key" while waiting | Enter waits for a key, Esc cancels | `onChange(id, keyName)`, and `page:hotkey` runs on each press |

Hotkey keys are UE4SS key names: `F1` to `F12`, `INS`, `DEL`, `HOME`, `END`, `PAGE_UP`, `PAGE_DOWN`, `PAUSE` (keys that type no text). The menu refuses a key another mod's hotkey row holds, with that mod's name in the message, so two mods never share a key. This holds for default keys too: when two mods ship the same `default`, the mod that registered first keeps it, and the later mod's row has no key (`page:get(id)` gives `nil` and `page:hotkey` does not run) until the player picks one. The menu shows one line naming both mods, once per session. A key the player saved wins over any default, and a row you own (`store = false`) is never unbound. So pick a default that few mods use, and treat a `nil` from `page:get` of a hotkey row as "no key". Use `menuBase = false` when something outside UE4SS reads your key (GetAsyncKeyState): the menu chord would press it too.

A row type the running menu does not know is drawn as an info row "Needs a newer Mod Settings Menu". New row types never raise `api`.

Limits: 40 mods, 100 rows a page, 200 bytes a label, 4000 bytes an info text (1200 are drawn, see the row table), 200 choices. A value that does not fit its row is refused with a footer line and never sent to you. A row that breaks a rule is left out (and logged), the rest of the page still shows. A page that breaks a rule (two rows with one id, no rows table) is listed as "This page has a problem" with the reason, and the other pages still work.

## 5. Callbacks and calls

```lua
page:onChange(function(id, value, old) end)       -- switch, choice, slider, text, hotkey
page:onButton(function(id) end)
page:onSecret(function(id, text) return true end) -- the text once. Return false, "a label" to refuse with words
page:onRemove(function(id) end)                   -- after the player's second press of Remove
page:onCard(function(cardId, buttonId, text, reason) end)   -- section 8
page:onOpen(function() end)   page:onClose(function(reason) end)
page:onLocale(function(code) end)

page:get(id)                       -- the value now: saved, or set by you, or the row default
page:set(id, value)                -- change a value (shown at once if open). A stored row is saved
page:setValues({id = value})       -- every value you own (store = false rows) at once
page:setStatus(id, text, tone)     -- a line under a row. tone: nil, "busy", "ok", "warn", "bad"
page:setStatuses({id = {text, tone}})
page:setPageStatus(tone, text, tag)    -- the tag and sentence under your title, and your line in the mod list
page:setSecretState(id, {saved = true, last4 = "9f2c", refused = false, busy = false, busyText = nil})
page:secretRemoved(id, ok)         -- your answer to onRemove
page:updateRow(id, {label = ..., choices = ..., help = ..., hidden = ..., disabled = ...})
page:setRows(rows)                 -- the whole row list again. An open page is rebuilt in place
page:setTitle(label)   page:setAccent("#rrggbb")   page:setStrings(STRINGS)
page:setOpenRow(id)                -- the row selected when the menu opens your page
page:flash(text, seconds)          -- a footer line while your page is open
page:notice(text, seconds)         -- a line at the top of the screen, menu open or not (one a second)
page:open(rowId)   page:openSecret(id)   page:close()   page:isOpen()
page:card{...}     page:closeCard(id)    page:cardOpen()
page:hotkey(id, function() end)    -- runs on each press of the key the row holds now (not while the menu is open)
page:t(id, vars)                   -- your string in the menu's language, {name} filled from vars
MSM.tick()                         -- only with autoTick = false
```

Every callback runs inside your state under `pcall`. An error is logged as `[ModSettingsMenu] happy-hour onChange: ...` and never reaches the menu or the game.

## 6. Where values live

`%LOCALAPPDATA%\ModSettingsMenu-settings.json`: `{"version": 1, "menu": {...}, "mods": {"happy-hour": {"speed": 120}}}`. Only values the player changed are in it. Keys the menu does not know are kept. The host is the only writer (a temporary file and a rename). Your mod reads it once when it registers. Rows with `store = false` are never written: you keep them where you like.

Secrets are never saved by the menu. `onSecret` hands you the text once: store it yourself if you need it, never log it. The menu shows only what `setSecretState` tells it.

## 7. Strings and languages

```lua
local STRINGS = {
  en = { title = "Happy Hour", enabled = "Happy Hour on", ["help.speed"] = "How fast the glasses go down." },
  ja = { title = "ハッピーアワー", enabled = "ハッピーアワー オン" },
}
```

A label is looked up in your table for the menu's language, then in `en`, then shown as plain text. A label can carry values: `{id = "status.ready", vars = {speed = 120, mood = {id = "calm"}}}` fills `{speed}` and looks `{mood}` up too. The menu follows the game's language in 18 locales (en ar cs de es fr hu it ja ko pl pt-br ru th tr uk zh-cn zh-tw). Its own words (Close, Back, On, Off, Press a key, the key hints) come in all of them. A mod that gives only English still works.

You may also send already translated plain text (handy when your words live elsewhere). Then resend them in `onLocale`.

## 8. Cards

A card is a small window over the game in the menu's look, for a first start message or a question.

```lua
page:card{
  id = "welcome", kicker = "First start", title = "welcome.title", body = "welcome.body",
  steps = { "welcome.step1", "welcome.step2" },        -- optional, numbered
  pips = { at = 1, of = 2 },                           -- optional progress dots
  field = nil,                                         -- or {masked = true, hint = "...", note = "..."}
  buttons = { { id = "ok", label = "welcome.ok", primary = true }, { id = "later", label = "welcome.later" } },
  escape = "later",                                    -- what Esc presses
  footer = "welcome.footer",
}
page:onCard(function(cardId, buttonId, text, reason) end)
```

The card closes on any button and you hear which one (with the field's text, once, for the primary button). Show the next step with another `page:card`. A card acts only on a press made after it showed and at least 0.35 s later, so a key meant for the game behind never presses it. A card that goes for another reason (a map change, the menu key) calls you with `buttonId = nil` and a `reason`.

## 9. Your own windows: the input owner

If your mod opens its own window that takes the game's input (a typing box), ask the menu first, so the two never hold the input together:

```lua
if not MSM.input.acquire("box") then return end      -- false while the menu is open or another mod's window is
-- ... open your window ...
MSM.input.release()                                  -- when it closes
MSM.input.onYield(function() closeMyWindow() end)    -- the player pressed the menu key: close, the menu opens
```

The input owner needs a registered page and the library's tick (`autoTick`, or your own `MSM.tick()`): the owner is named after your page's mod id, the tick keeps it fresh, and the yield reaches you through your page. Without a page the menu cannot ask your window to close, and without the tick it sees no owner after 2 s: either way it opens over your window.

The shared `ModSettingsMenu.ui.*` modules (ue, hold, look, layout, cursor, field, notice, hotkeys, strings) are the menu's own building blocks. They are public for windows like that, but their API is "advanced": it may change in a minor release.

## 10. A complete example

`examples\HappyHour\Scripts\main.lua` (in this download) is a small mod with every row type, its own F9 hotkey, a Reset button, a page status and Japanese words. Copy the `HappyHour` folder into `ue4ss\Mods`, add an empty `enabled.txt` beside `Scripts`, start the game and press Ctrl+F10.

## 11. Versions

- `api` is the protocol: 1. It goes up only when a message changes meaning. New optional fields and row types do not raise it.
- The release version follows semver for this guide's Lua API: a minor version adds calls, a major one may remove them. Check with `MSM.require("1.1")` when you need a newer call.
- Two copies of the menu (a mod that ships it inside its own download, and this download) carry the same files at the same paths. If two hosts ever run (a renamed folder), the newer one draws and the other stands by.

## 12. Appendix: the shared variables (for a client written another way)

All names start with `MSM.`. Values are strings (JSON) or numbers.

| Variable | Writer | Holds |
|---|---|---|
| `MSM.host.api`, `.version`, `.id` | host | protocol, release, a per load id |
| `MSM.host.beat` | host | its clock each tick (fresh: under 2 s old) |
| `MSM.host.locale`, `.menuKey`, `.open`, `.page`, `.card` | host | the language, the menu chord, 1 while open, the page and the card's mod shown |
| `MSM.mods` | each client | comma list of mod ids |
| `MSM.page.<mod>`, `.rev` | client | the page as JSON, a number bumped on each change |
| `MSM.toHost.<mod>`, `.ack` | client, host | `{"s": session, "items": [{"n": 1, "op": ...}]}` and the host's `session:n` |
| `MSM.toMod.<mod>`, `.ack` | host, client | the same the other way: change, button, secret, remove, card, open, close, values, yield |
| `MSM.mod.<mod>.beat` | client | its clock each tick ("This mod is not answering" after 5 s) |
| `MSM.input.owner`, `.beat` | a client | `<mod>:<reason>` while a mod's own window holds the input |

A writer keeps its items until the reader's ack names them. A secret therefore leaves the shared variable at the host's next write after your mod read it.
