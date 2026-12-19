-- Persistent first-use marker for the 3rdeye introduction.
--
-- The marker is a sidecar file next to the game's story save. It survives
-- game restarts with the same save and is cleared when the game starts a new
-- game. The save itself is never modified.

local M = {}

local MARKER_NAME = "GameData.sav.femmeenhancement_3rd_eye_intro_seen"
local LEGACY_MARKER_NAMES = {
    "GameData.sav.femme_enhancement_3rd_eye_intro_seen",
}
local OVERRIDE_ENV = "FEMMEENHANCEMENT_INTRO_SEEN_FILE"
local LEGACY_OVERRIDE_ENVS = {
    "FEMME_ENHANCEMENT_INTRO_SEEN_FILE",
}

local function normalize_path(path)
    return tostring(path):gsub("\\", "/")
end

local function env_override()
    local env_names = { OVERRIDE_ENV }
    for _, env_name in ipairs(LEGACY_OVERRIDE_ENVS) do
        env_names[#env_names + 1] = env_name
    end
    for _, env_name in ipairs(env_names) do
        local override = os.getenv(env_name)
        if override ~= nil and override ~= "" then
            return override
        end
    end
    return nil
end

local function default_marker_path(marker_name)
    local profile = os.getenv("USERPROFILE")
    if profile ~= nil and profile ~= "" then
        return profile:gsub("\\", "/"):gsub("/+$", "")
            .. "/AppData/LocalLow/AllianceArts/PUKEY_GODDESS_SHOT_TRICK/"
            .. marker_name
    end

    local local_app_data = os.getenv("LOCALAPPDATA")
    if local_app_data ~= nil and local_app_data ~= "" then
        return local_app_data:gsub("\\", "/"):gsub("/+$", "")
            .. "/../LocalLow/AllianceArts/PUKEY_GODDESS_SHOT_TRICK/"
            .. marker_name
    end
    return nil
end

local function marker_path(override_path)
    if override_path ~= nil and override_path ~= "" then
        return normalize_path(override_path)
    end
    local override = env_override()
    if override ~= nil then
        return normalize_path(override)
    end
    return default_marker_path(MARKER_NAME)
end

local function legacy_marker_paths(override_path)
    -- Explicit paths (used by tests and manual tooling) are treated as a
    -- single marker path; the legacy lookup applies only to the default save
    -- profile.
    if override_path ~= nil and override_path ~= "" then
        return {}
    end
    if env_override() ~= nil then
        return {}
    end
    local paths = {}
    for _, marker_name in ipairs(LEGACY_MARKER_NAMES) do
        paths[#paths + 1] = default_marker_path(marker_name)
    end
    return paths
end

local function file_exists(path)
    if path == nil then
        return false
    end
    local file = io.open(path, "rb")
    if file == nil then
        return false
    end
    file:close()
    return true
end

function M.path(override_path)
    return marker_path(override_path)
end

function M.legacy_path(override_path)
    return legacy_marker_paths(override_path)[1]
end

function M.legacy_paths(override_path)
    return legacy_marker_paths(override_path)
end

function M.has_seen(override_path)
    if file_exists(M.path(override_path)) then
        return true
    end
    for _, path in ipairs(M.legacy_paths(override_path)) do
        if file_exists(path) then
            return true
        end
    end
    return false
end

function M.mark_seen(override_path)
    local path = M.path(override_path)
    if path == nil then
        return false
    end
    local file = io.open(path, "wb")
    if file == nil then
        return false
    end
    file:write("seen\n")
    file:close()
    return true
end

function M.clear(override_path)
    local path = M.path(override_path)
    if path ~= nil then
        os.remove(path)
    end
    for _, legacy_path in ipairs(M.legacy_paths(override_path)) do
        if legacy_path ~= path then
            os.remove(legacy_path)
        end
    end
end

return M
