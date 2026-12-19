# Changelog

## 1.0.3 (December 2026)

A small addition. Mods need no change.

- A page longer than the card now shows a slim scroll bar at the card's right edge. Its thumb is the share of the page the window shows, and it moves as you go up and down the rows, so you can see how long the page is and where you are. When every row fits there is no bar. Every mod's page gets it.

## 1.0.2 (December 2026)

A fix from a live test. Mods need no change.

- A long help line in the footer no longer pushes the card out of a small window. At 1280 x 720 a help of three lines (a long text in Japanese, for one) cut the card's top edge off the screen. The help is counted by how many lines it will take, and every line past the first takes its room from the list of rows, so the card always fits the window.
- The count of help lines now wraps word by word with the widths of the real letters, so a German help of three lines is no longer taken for two (its card's top edge was cut too).
- The menu now also measures its whole card the way the game draws it. A card still taller than the window (a status sentence of three lines, a font drawn taller than usual) shows one row fewer until you leave that page, so its top and bottom edges always stay on the screen.
- A short footer line such as "Saved." no longer makes the list jump. The footer keeps the height of the help under it while the line shows, and a value that comes back from the mod keeps the list where it was.

## 1.0.1 (December 2026)

Fixes from a full review of the menu and from live tests. Mods need no change.

- A newer copy of the menu now takes over from an older one. Before, every copy read the version of the shared files, so an old renamed copy could stay in charge.
- Two mods whose hotkeys start on the same key: the mod that registers later has no key on that row until you pick one, and the menu says so once, naming both mods. A key you saved always stays yours.
- Two copies of one mod in different folders: the second copy is refused and its page says "Two copies of this mod are installed".
- With a menu key moved to Ctrl plus a mod's hotkey (Ctrl+F9 and F9), opening the menu no longer also runs the mod's hotkey.
- A switch pressed twice quickly on a row the mod keeps itself now flips back correctly.
- A slider change made just before going back to the mod list is no longer lost.
- A text row can be emptied again.
- Rows that changed while you typed in an entry page or waited for a hotkey are drawn right when you come back.
- A mod hears when its card is replaced by another card or could not be shown.
- A Reset that sets more than 50 rows at once keeps every value.
- Rows built with `cond and {...}` no longer stop a mod from loading or empty its page.
- A page whose update broke a rule opens on the mod list with its problem, never on its old rows.
- The menu key can no longer be put on a key that another tool reads directly (a push to talk key).
- A typed key is never handed to a mod that stopped answering.
- A footer message no longer stays on the next page.
- A very long info row is cut to fit, with "..." at the end, instead of not showing at all. Long texts are cut on a whole character.
- Less work per frame: one card refresh per mod per tick, one screen size read per mouse check.
- MODDERS.md: `register` can return nil (a second copy of a mod), and acquiring the input needs a registered page and the tick.
- The Happy Hour example checks for that nil: a second copy runs on its defaults instead of stopping with a script error.

## 1.0.0 (December 2026)

First release.

- One settings menu for every UE4SS mod of PUKEY GODDESS SHOT TRICK, Ctrl+F10 by default (Ctrl, Shift or Alt with F1 to F12 in Menu settings).
- A list of mods when several have a page, a mod's page at once when it is the only one.
- Row types: header, switch, choice, slider, text, secret (masked entry, Ctrl+V, Remove with a confirm press), button, info, hotkey (refuses a key another mod holds).
- Cards over the game for first start messages and questions, with an optional text or masked field.
- Keyboard and mouse, our own cursor where the game hides the system one, long pages scroll.
- 18 languages, following the game's language.
- Values saved in `%LOCALAPPDATA%\ModSettingsMenu-settings.json`.
- Safety: a broken page is listed with its reason, a silent mod shows "not answering", every error closes the menu and gives the game its input back.
- The download with UE4SS brings UE4SS 4.0.0 with clean settings (no console windows).
- MIT licence, a guide for modders (MODDERS.md) and an example mod (examples\HappyHour).
