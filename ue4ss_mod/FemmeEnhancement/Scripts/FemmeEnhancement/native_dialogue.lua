-- Temporarily display text through the game's own dialogue subsystem/widget.
-- This is the same live-verified injection path used by the reference MCP mod:
-- SetDialogueVisible(true, fade) followed by ChangeCurrentDialogueText(FText).

local U = require("FemmeEnhancement.ue_util")

local M = {}

local SUBSYSTEM_CLASSES = {
    "BCS_DialogueSubsystem",
    "BCS_MainGameSubsystem",
}

local active_subsystem = nil

local function has_dialogue_methods(subsystem)
    if not U.is_valid(subsystem) then
        return false
    end
    local ok, result = pcall(function()
        return subsystem.ChangeCurrentDialogueText ~= nil and subsystem.SetDialogueVisible ~= nil
    end)
    return ok and result == true
end

local function show_on(subsystem, text, fade_seconds)
    if not has_dialogue_methods(subsystem) then
        return false
    end
    U.call(subsystem, "SetDialogueVisible", true, fade_seconds)
    local ok_text = U.call(subsystem, "ChangeCurrentDialogueText", U.make_ftext(text))
    if not ok_text then
        return false
    end
    active_subsystem = subsystem
    return true
end

local function current_subsystem()
    if U.is_valid(active_subsystem) then
        return active_subsystem
    end
    for _, class_name in ipairs(SUBSYSTEM_CLASSES) do
        local subsystem = U.find_first(class_name)
        if U.is_valid(subsystem) then
            return subsystem
        end
    end
    return nil
end

function M.available()
    for _, class_name in ipairs(SUBSYSTEM_CLASSES) do
        if has_dialogue_methods(U.find_first(class_name)) then
            return true
        end
    end
    return false
end

-- The table-talk voice is owned by the dialogue subsystem. Return whether the
-- currently referenced voice is still playing, together with its component.
-- Callers must watch a true -> false transition of one captured component and
-- keep a timeout: the subsystem can retain a stale pointer after text fades.
function M.voice_playing()
    local subsystem = U.find_first("BCS_DialogueSubsystem")
    if not U.is_valid(subsystem) then
        subsystem = current_subsystem()
    end
    if not U.is_valid(subsystem) then
        return false, nil
    end
    local voice = U.get(subsystem, "CurrentDialogueVoice", nil)
    if not U.is_valid(voice) then
        return false, nil
    end
    local ok, playing = U.call(voice, "IsPlaying")
    if ok and playing == true then
        return true, voice
    end
    return false, voice
end

function M.show(text, fade_seconds)
    if type(text) ~= "string" or text == "" then
        return false
    end
    local fade = tonumber(fade_seconds) or 0.2
    for _, class_name in ipairs(SUBSYSTEM_CLASSES) do
        local subsystem = U.find_first(class_name)
        if show_on(subsystem, text, fade) then
            return true
        end
    end
    return false
end

-- The game may re-show CurrentDialogueText once after a presented line.
-- Replace the finished first-use line's text without touching visibility, so
-- that replay is harmless. Leaving the widget hidden would prevent later
-- native dialogues from appearing.
function M.clear_text()
    local subsystem = current_subsystem()
    if not U.is_valid(subsystem) then
        return false
    end
    local ok = U.call(subsystem, "ChangeCurrentDialogueText", U.make_ftext(" "))
    return ok == true
end

return M
