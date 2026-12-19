# Mod Settings Menu

One settings menu for every UE4SS mod of PUKEY GODDESS SHOT TRICK (Drunken Goddess Reflux).

Press **Ctrl+F10** in the game. A card opens over the game with a page for each mod you have that supports it: switches, choices, sliders, text, hidden keys and hotkeys, with the keyboard and the mouse, in 18 languages. Changes apply at once and are kept for the next start. The game does not pause, and your keyboard and mouse always come back when the menu closes.

On its own the menu shows only its own settings. Install it when a mod lists it as a requirement.

## Install

There are two downloads. Take one.

- **Mod Settings Menu with UE4SS** (for most players): unzip it into the game folder, the one that holds `PUKEY_GODDESS_SHOT_TRICK.exe`. It brings UE4SS 4.0.0 with clean settings (no console windows).
- **Mod Settings Menu only**: for players who already have UE4SS 4.0.0 or newer. Unzip it into the same game folder.

Both put their files under `PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss\Mods\`:

- `ModSettingsMenu\` (the menu, with its `enabled.txt`, so it is on without editing `mods.txt`)
- `shared\ModSettingsMenu\` (the part other mods use)

A mod that comes with Mod Settings Menu inside its own download carries the very same files. Installing both, in any order, is fine: the files are equal.

## Use

- **Ctrl+F10** opens and closes the menu.
- With one mod, its page opens at once. With several, a list of mods comes first.
- **Up** and **Down** move, **Left** and **Right** change a value, **Enter** selects, **Esc** goes back or closes. The mouse works too: point and click.
- On a text or key page, **Ctrl+V** pastes. A hidden key shows as dots and is never shown again: the row says only "Saved (ends in 9f2c)".
- A hotkey row: press Enter, then the new key. Keys another mod uses are refused, so two mods never share a key. If two mods ship the same default key, the one that loaded first keeps it, the other mod's row starts with no key and the menu says so once. A key you picked and saved always wins over a default.

## Settings of the menu itself

At the end of the list (or at the end of a mod's page when it is the only one) is **Menu settings**:

- **Open this menu**: Ctrl, Shift or Alt with F1 to F12. It works at once.
- **Page colours**: each mod's page in its own colour, or every page in the menu's colour.

## Where settings are saved

`%LOCALAPPDATA%\ModSettingsMenu-settings.json`, one small file for all mods. A mod manager's virtual folder or a reinstall never touches it. To reset everything, delete that file while the game is closed. Hidden keys are never written there: each mod keeps its own.

## Languages

The menu follows the game's language: English, Arabic, Czech, German, Spanish, French, Hungarian, Italian, Japanese, Korean, Polish, Portuguese (Brazil), Russian, Thai, Turkish, Ukrainian, Chinese (Simplified) and Chinese (Traditional). A mod's own page shows the languages that mod gives.

## Known clashes

- The FOV mod uses **F10** on its own. Ctrl+F10 may toggle it too. Pick another menu key in Menu settings if that bothers you.
- Mods that bind **Enter**, **Esc** or the **arrow keys** for themselves may also react while the menu is open.

## Uninstall

Delete `ue4ss\Mods\ModSettingsMenu` and `ue4ss\Mods\shared\ModSettingsMenu`. A mod that requires the menu then keeps its defaults and has no settings page.

## For modders

See `MODDERS.md` beside this file, and the example mod in `examples\HappyHour`. MIT licence, see `LICENSE.txt`.
