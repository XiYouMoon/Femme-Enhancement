-- Optional Femme rule extensions.
--
-- This file is loaded after the rule modules and the public
-- `_G.Femme_EnhancementRules` adapter surface are available. It intentionally
-- registers one sample rule below. Delete the sample registrations when they
-- are no longer needed; additional rules and effects can be added here via
-- register_rule, register_field_override, register_effect, or the effect
-- plugin environment's register_hook helper.

local Rules = rawget(_G, "Femme_EnhancementRules")
if type(Rules) ~= "table" then
    return {}
end

local U = require("FemmeEnhancement.ue_util")
local config = require("FemmeEnhancement.config.settings")
local weight = require("FemmeEnhancement.config.weight")

local BACKTRACK_ID = "DA_FamSkillItem_9001"
local BACKTRACK_WEIGHT = weight.weights[BACKTRACK_ID]
local BACKTRACK_TEMPLATE_ID = 5
local BACKTRACK_NAME = "回溯"
local BACKTRACK_DESCRIPTION = "将梵和玩家的醉酒度均减半。"
local backtrack_asset = nil

local function template_path()
    local pattern = config.assets and config.assets.fam_rule_path_template
    if type(pattern) ~= "string" or pattern == "" then
        pattern = "/Game/Bacchus/Gameplay/MainGame/SkillItem/FamSkill/DA_FamSkillItem_%04d.DA_FamSkillItem_%04d"
    end
    return string.format(pattern, BACKTRACK_TEMPLATE_ID, BACKTRACK_TEMPLATE_ID)
end

local function asset_class(template)
    local ok, class = pcall(function()
        return template:GetClass()
    end)
    if ok and U.is_valid(class) then
        return class
    end
    return U.static_find("/Script/Bacchus.BCS_FamSkillItemDataAsset")
end

local function unwrap_element(value)
    if value ~= nil and type(value.get) == "function" then
        local ok, inner = pcall(function()
            return value:get()
        end)
        if ok then
            return inner
        end
    end
    return value
end

local function find_map_entry(map, key)
    if map == nil or type(map.Find) ~= "function" then
        return nil
    end
    local ok, value = pcall(function()
        return map:Find(key)
    end)
    if ok then
        return value
    end
    return nil
end

local function has_skill_data_entry(map)
    for skill_type = 0, 2 do
        if find_map_entry(map, skill_type) ~= nil then
            return true
        end
    end
    return false
end

local function copy_skill_data_map(asset, source_map, target_map, env)
    local assigned = pcall(function()
        asset.SkillDataMap = source_map
    end)
    if assigned and (not has_skill_data_entry(source_map) or has_skill_data_entry(target_map)) then
        return true
    end

    -- Avoid reading the whole TMap through Lua. The SkillDataMap key domain is
    -- EBCS_SkillType (0..2), so copy the known entries individually.
    pcall(function()
        target_map:Empty()
    end)
    for skill_type = 0, 2 do
        local value = find_map_entry(source_map, skill_type)
        if value ~= nil then
            pcall(function()
                target_map:Add(skill_type, unwrap_element(value))
            end)
        end
    end
    if not has_skill_data_entry(target_map) then
        env.log("Backtrack sample rule: could not copy SkillDataMap entries.")
        return false
    end
    return true
end

local function configure_skill_data_text(asset, template, env)
    local source_map = U.get(template, "SkillDataMap", nil)
    if source_map == nil then
        env.log("Backtrack sample rule: template has no SkillDataMap.")
        return false
    end

    -- Copy the native SkillDataMap so the UI can resolve SkillName and
    -- SkillDescriptionMain, then clear all native effects and scripts. The
    -- actual Backtrack effect is implemented by the extension callback below.
    local target_map = U.get(asset, "SkillDataMap", nil)
    if target_map == nil or type(target_map.Find) ~= "function"
        or type(source_map.Find) ~= "function" then
        env.log("Backtrack sample rule: SkillDataMap cannot be copied.")
        return false
    end
    if not copy_skill_data_map(asset, source_map, target_map, env) then
        env.log("Backtrack sample rule: failed to copy SkillDataMap.")
        return false
    end

    local map = U.get(asset, "SkillDataMap", nil)
    if map == nil or type(map.Find) ~= "function" then
        env.log("Backtrack sample rule: copied SkillDataMap is unavailable.")
        return false
    end

    local ok, err = pcall(function()
        for skill_type = 0, 2 do
            local value_param = find_map_entry(map, skill_type)
            local data = unwrap_element(value_param)
            if data ~= nil then
                pcall(function() data.SkillName = U.make_ftext(BACKTRACK_NAME) end)
                pcall(function() data.SkillVideo = nil end)
                pcall(function() data.SkillScript = nil end)
                pcall(function() data.ReactionScript = nil end)
                pcall(function() data.AfterCheerScript = nil end)

                local rank_map = nil
                pcall(function() rank_map = data.RankDataMap end)
                for rank = 0, 5 do
                    local rank_value_param = find_map_entry(rank_map, rank)
                    local rank_data = unwrap_element(rank_value_param)
                    if rank_data ~= nil then
                        pcall(function()
                            rank_data.SkillDescriptionMain = U.make_ftext(BACKTRACK_DESCRIPTION)
                        end)
                        local effects = nil
                        pcall(function() effects = rank_data.SkillEffects end)
                        if effects ~= nil then
                            pcall(function() effects:Empty() end)
                        end
                        pcall(function()
                            if rank_value_param ~= nil
                                and type(rank_value_param.set) == "function" then
                                rank_value_param:set(rank_data)
                            end
                        end)
                    end
                end

                pcall(function()
                    if value_param ~= nil and type(value_param.set) == "function" then
                        value_param:set(data)
                    end
                end)
            end
        end
    end)
    if not ok then
        env.log("Backtrack sample rule: failed to rewrite SkillDataMap: " .. tostring(err))
        return false
    end
    return true
end

local function create_backtrack_asset(env)
    if U.is_valid(backtrack_asset) then
        return backtrack_asset
    end
    if type(StaticConstructObject) ~= "function" then
        return nil
    end

    local template = U.load_class(template_path())
    if not U.is_valid(template) then
        env.log("Backtrack sample rule: native template asset is unavailable.")
        return nil
    end
    local class = asset_class(template)
    if not U.is_valid(class) then
        env.log("Backtrack sample rule: FamSkillItemDataAsset class is unavailable.")
        return nil
    end

    local outer = U.get_player_controller()
    if not U.is_valid(outer) then
        outer = U.find_first("BCS_MainGameSubsystem")
    end
    if not U.is_valid(outer) then
        outer = U.find_first("BCS_MainGameDirector")
    end
    if not U.is_valid(outer) then
        return nil
    end

    local ok_new, asset = pcall(StaticConstructObject, class, outer)
    if not ok_new or not U.is_valid(asset) then
        env.log("Backtrack sample rule: could not construct the custom rule asset.")
        return nil
    end

    local function set_field(field, value)
        if value == nil then
            return false
        end
        local ok = pcall(function()
            asset[field] = value
        end)
        if not ok then
            env.log(string.format("Backtrack sample rule: failed to set %s.", tostring(field)))
        end
        return ok
    end

    set_field("SkillItemID", 9001)
    set_field("bIsEnabled", true)
    set_field("bIsSpecial", U.get(template, "bIsSpecial", false))
    set_field("bCanSelect", true)
    set_field("ItemName", U.make_ftext(BACKTRACK_NAME))
    set_field("RequiredFamAlcoholPercent", 0)
    set_field("RequiredUnlockedSpecialDrinkCount", 0)
    set_field("CutInCategory", U.get(template, "CutInCategory", nil))
    set_field("Icon", U.get(template, "Icon", nil))
    set_field("DescriptionImage", U.get(template, "DescriptionImage", nil))
    set_field("MovieBackFlipbook", U.get(template, "MovieBackFlipbook", nil))
    if configure_skill_data_text(asset, template, env) then
        env.log("Backtrack sample rule: SkillDataMap text configured.")
    end

    -- The asset is kept alive for the lifetime of the rule. AddToRoot is
    -- optional on UE4SS builds that expose it.
    pcall(function()
        asset:AddToRoot()
    end)

    backtrack_asset = asset
    return asset
end

local function halve_alcohol(status, env, label)
    if not env.U.is_valid(status) then
        return false
    end
    local current = tonumber(env.U.get(status, "AlcoholCurrent", 0)) or 0
    local new_value = math.floor(current * 0.5)
    local ok, err = env.U.call(status, "SetCurrentAlcohol", new_value, true)
    if not ok then
        env.log(string.format(
            "Backtrack sample rule: failed to set %s alcohol (%s -> %s): %s",
            label,
            tostring(current),
            tostring(new_value),
            tostring(err)
        ))
        return false
    end
    env.log(string.format(
        "Backtrack sample rule: %s alcohol %s -> %s.",
        label,
        tostring(current),
        tostring(new_value)
    ))
    return true
end

local function apply_backtrack(payload, env)
    local found = false
    for _, rule_id in ipairs(payload and payload.added or {}) do
        if rule_id == BACKTRACK_ID then
            found = true
            break
        end
    end
    if not found then
        return
    end

    local main_game = env.reader.find_main_game()
    if not env.U.is_valid(main_game) then
        return
    end
    local player = env.U.get(main_game, "Player", nil)
    local bartender = env.U.get(main_game, "Bartender", nil)
    halve_alcohol(env.U.get(player, "DrinkerStatus", nil), env, "player")
    halve_alcohol(env.U.get(bartender, "DrinkerStatus", nil), env, "goddess")
end

Rules.register_rule({
    id = BACKTRACK_ID,
    name = BACKTRACK_NAME,
    description = BACKTRACK_DESCRIPTION,
    enabled = true,
    weight = BACKTRACK_WEIGHT,
    required_fam_alcohol_percent = 0,
    asset_factory = function(spec, env)
        local asset = create_backtrack_asset(env)
        if U.is_valid(asset) then
            spec.asset = asset
        end
        return asset
    end,
})

Rules.register_effect({
    id = "FemmeEnhancement.Sample.Backtrack",
    on_rule_applied = apply_backtrack,
})

local ok_last_call, last_call = pcall(require, "FemmeEnhancement.rule_effects.last_call")
if not ok_last_call and config.debug and config.debug.log_decisions then
    print("Last Call load failed: " .. tostring(last_call))
end

return {}
