-- Last Call (DA_FamSkillItem_0014) replacement effect.
--
-- The native rule effect is replaced while this effect is installed:
--   * the OverkillOnlyFinish skill effect is removed from the rule asset;
--   * at the start of the acceptance turn, the trick cards in that hand
--     have their alcohol requirements permanently set to zero (for the rest
--     of this game process);
--   * those cards always use their highest unlocked rank;
--   * if the Goddess is below her alcohol maximum when that turn ends, her
--     alcohol becomes floor(current * 0.5).
--
-- Brain Fog's native TrickUseRestriction adds 20 to the effective
-- requirement, so the zeroed hand cards naturally require 20 while it is
-- active. Card requirement changes are intentionally not restored; the
-- rule asset effect and description are restored on uninstall, and a game
-- restart reloads the original assets.

local config = require("FemmeEnhancement.config.settings")
local U = require("FemmeEnhancement.ue_util")

local M = {}

local LAST_CALL_ID = "DA_FamSkillItem_0014"
local EFFECT_ID = "FemmeEnhancement.RuleEffect.LastCall"
local HALF_MULTIPLIER = 0.5
local LAST_CALL_DESCRIPTION =
    "手中所有酒诡不再需要醉酒度要求，并始终按已解锁的最高等级触发；"
    .. "与「脑雾」同时生效时，所需醉酒度为20。"
    .. "若本回合梵的醉酒度未达到上限，则将其减半。"

local state = {
    installed = false,
    enabled = false,
    hooks = {},
    classes = {},
    pending_last_call = false,
    active = false,
    turn_started = false,
    division_done = false,
    activation_round = nil,
    hand_zeroed = false,
    zeroed_cards = {},
    rule_asset = nil,
    rule_originals = nil,
    rule_patched = false,
    progress_subsystem = nil,
    rule_name_text = "",
    description_hook_logged = false,
    diag_logged = {},
}

local function asset_path(key, fallback)
    local value = config.assets and config.assets[key]
    if type(value) == "string" and value ~= "" then
        return value
    end
    return fallback
end

local function rule_path()
    local pattern = config.assets and config.assets.fam_rule_path_template
    if type(pattern) ~= "string" or pattern == "" then
        pattern = "/Game/Bacchus/Gameplay/MainGame/SkillItem/FamSkill/DA_FamSkillItem_%04d.DA_FamSkillItem_%04d"
    end
    return string.format(pattern, 14, 14)
end

local function log(env, message)
    if env ~= nil and type(env.log) == "function" then
        pcall(env.log, "Last Call: " .. tostring(message))
    end
end

local function debug_log(env, message)
    if config.debug and config.debug.log_decisions then
        log(env, message)
    end
end

local function debug_log_once(env, key, message)
    if state.diag_logged[key] then
        return
    end
    state.diag_logged[key] = true
    debug_log(env, message)
end

local function full_name(asset)
    if asset == nil then
        return ""
    end
    local ok, name = pcall(function()
        return asset:GetFullName()
    end)
    if ok and type(name) == "string" then
        return name
    end
    local ok2, name2 = pcall(function()
        return asset:GetName()
    end)
    if ok2 and type(name2) == "string" then
        return name2
    end
    return ""
end

local function is_rule_asset(asset)
    local name = full_name(asset)
    return name:find("FamSkillItem", 1, true) ~= nil
        or name:find("DA_FamSkillItem", 1, true) ~= nil
end

local function is_trick_card(asset)
    if not U.is_valid(asset) then
        return false
    end
    local name = full_name(asset)
    if name == "" then
        return false
    end
    local class_name = ""
    local ok_class, cls = pcall(function()
        return asset:GetClass():GetFName():ToString()
    end)
    if ok_class and type(cls) == "string" then
        class_name = cls
    end
    if is_rule_asset(asset) or name:find("FamSkill", 1, true) then
        return false
    end
    if class_name:find("FamSkill", 1, true) then
        return false
    end
    if name:find("Default__", 1, true)
        or class_name:find("Default__", 1, true) then
        return false
    end
    local looks_like_card = name:find("DA_SkillItemV2_", 1, true)
        or name:find("DA_SkillItem_", 1, true)
        or name:find("BCS_SkillItemDataAsset", 1, true)
        or class_name:find("SkillItemDataAsset", 1, true)
    if not looks_like_card then
        return false
    end
    -- Do not use bCanSelect here: it is a selection-state flag. A numeric
    -- SkillItemID distinguishes trick assets (including runtime instances)
    -- from rule assets.
    return U.get(asset, "SkillItemID", nil) ~= nil
end

local function rule_id_of(asset, env)
    if not U.is_valid(asset) then
        return nil
    end
    if env ~= nil and env.reader ~= nil and type(env.reader.rule_id) == "function" then
        local ok, id = pcall(env.reader.rule_id, asset)
        if ok and type(id) == "string" and id ~= "" then
            return id
        end
    end
    return U.asset_id(asset, "DA_FamSkillItem", U.get(asset, "SkillItemID", nil))
end

local function find_main_game(env)
    if env ~= nil and env.reader ~= nil and type(env.reader.find_main_game) == "function" then
        local ok, game = pcall(env.reader.find_main_game)
        if ok and U.is_valid(game) then
            return game
        end
    end
    return U.find_first("BCS_MainGameSubsystem")
end

local function read_round_number(main_game)
    if not U.is_valid(main_game) then
        return nil
    end
    local ok, value = U.call(main_game, "GetCurrentRoundNumber")
    if ok and type(value) == "number" then
        return math.floor(value)
    end
    local field = U.get(main_game, "CurrentRoundNumber", nil)
    if type(field) == "number" then
        return math.floor(field)
    end
    return nil
end

local function read_unlocked_rank(env, asset)
    if not is_trick_card(asset) then
        return nil
    end
    local progress = state.progress_subsystem
    if not U.is_valid(progress) then
        progress = U.find_first("BCS_PlayerProgressSubsystem")
        state.progress_subsystem = progress
    end
    if not U.is_valid(progress) then
        return nil
    end
    local ok, rank = U.call(progress, "GetSkillRankByAsset", asset)
    if not (ok and type(rank) == "number") then
        local item_id = tonumber(U.get(asset, "SkillItemID", nil))
        if item_id ~= nil then
            ok, rank = U.call(progress, "GetSkillRank", item_id)
        end
    end
    if ok and type(rank) == "number" then
        rank = math.floor(rank)
        if rank < 0 then
            rank = 0
        elseif rank > 3 then
            rank = 3
        end
        return rank
    end
    return nil
end

local unwrap_element
local to_number

local function get_field(obj, key, default)
    if obj == nil then
        return default
    end
    local ok, value = pcall(function()
        return obj[key]
    end)
    if ok and value ~= nil then
        return value
    end
    return default
end

local function find_map_entry(map, key)
    if map == nil then
        return nil
    end
    local ok, value = pcall(function()
        return map:Find(key)
    end)
    if ok and value ~= nil then
        local inner = unwrap_element(value)
        if inner ~= nil then
            return value
        end
    end
    return nil
end

unwrap_element = function(value)
    return U.unwrap_param(value)
end

local function array_empty(array)
    if array == nil then
        return false
    end
    local ok = pcall(function()
        array:Empty()
    end)
    if ok then
        return true
    end
    return pcall(function()
        local count = 0
        local ok_n, n = pcall(function()
            return array:GetArrayNum()
        end)
        if ok_n and type(n) == "number" then
            count = n
        else
            local ok_l, len = pcall(function()
                return #array
            end)
            if ok_l and type(len) == "number" then
                count = len
            end
        end
        for i = count, 1, -1 do
            array[i] = nil
        end
    end)
end

local function array_add(array, value)
    if array == nil then
        return false
    end
    local ok = pcall(function()
        array:Add(value)
    end)
    if ok then
        return true
    end
    local count = 0
    local ok_n, n = pcall(function()
        return array:GetArrayNum()
    end)
    if ok_n and type(n) == "number" then
        count = n
    else
        local ok_l, len = pcall(function()
            return #array
        end)
        if ok_l and type(len) == "number" then
            count = len
        end
    end
    return pcall(function()
        array[count + 1] = value
    end)
end

local function array_values(array)
    local values = {}
    if array == nil then
        return values
    end
    local count = 0
    local ok_n, n = pcall(function()
        return array:GetArrayNum()
    end)
    if ok_n and type(n) == "number" then
        count = n
    else
        local ok_l, len = pcall(function()
            return #array
        end)
        if ok_l and type(len) == "number" then
            count = len
        end
    end
    for i = 1, count do
        local ok_v, value = pcall(function()
            return array[i]
        end)
        if ok_v then
            values[#values + 1] = U.unwrap_param(value)
        end
    end
    return values
end

to_number = function(value)
    local inner = U.unwrap_param(value)
    if type(inner) == "number" then
        return inner
    end
    if inner ~= nil and (type(inner) == "table" or type(inner) == "userdata") then
        for _, key in ipairs({ "Value", "value", "EnumValue" }) do
            local ok, field = pcall(function()
                return inner[key]
            end)
            if ok and type(field) == "number" then
                return field
            end
        end
    end
    local ok, number = pcall(function()
        return tonumber(inner)
    end)
    if ok and type(number) == "number" then
        return number
    end
    return nil
end

local function for_each_map(map, callback)
    if map == nil or type(map.ForEach) ~= "function" then
        return false
    end
    local ok = pcall(function()
        map:ForEach(function(key, value)
            callback(key, value)
        end)
    end)
    return ok
end

local function call_entry_set(entry, value)
    if entry == nil then
        return false
    end
    local ok_set, setter = pcall(function()
        return entry.set
    end)
    if not (ok_set and type(setter) == "function") then
        return false
    end
    local ok, result = pcall(function()
        entry:set(value)
    end)
    return ok and result ~= false
end

local function iter_skill_rank_entries(skill_map, env, on_entry)
    if skill_map == nil then
        return 0
    end
    local processed = 0
    local seen_skill = {}

    local function handle_rank(skill_entry, skill_data, rank_entry, rank_key, skill_type)
        local rank = to_number(rank_key)
        if rank == nil then
            return
        end
        local rank_data = unwrap_element(rank_entry)
        if rank_data == nil then
            return
        end
        local ok, err = pcall(on_entry, skill_type, rank, rank_entry, rank_data, skill_data, skill_entry)
        if not ok then
            debug_log(env, "rank data callback failed: " .. tostring(err))
            return
        end
        processed = processed + 1
    end

    local function handle_skill(skill_entry, skill_key)
        local skill_data = unwrap_element(skill_entry)
        if skill_data == nil then
            debug_log(env, "SkillDataMap entry value could not be unwrapped.")
            return
        end
        local skill_type = to_number(get_field(skill_data, "SkillType", nil))
            or to_number(skill_key)
        if skill_type == nil then
            skill_type = 0
        end
        if seen_skill[skill_type] then
            return
        end
        seen_skill[skill_type] = true
        local rank_map = get_field(skill_data, "RankDataMap", nil)
        if rank_map == nil then
            debug_log(env, "SkillDataMap entry has no RankDataMap.")
            return
        end
        local rank_found = false
        local seen_rank = {}
        local function try_rank(rank_entry, rank_key)
            local rank = to_number(rank_key)
            if rank == nil or seen_rank[rank] then
                return
            end
            seen_rank[rank] = true
            handle_rank(skill_entry, skill_data, rank_entry, rank, skill_type)
        end
        for rank = 0, 5 do
            local entry = find_map_entry(rank_map, rank)
            if entry ~= nil and unwrap_element(entry) ~= nil then
                rank_found = true
                try_rank(entry, rank)
            end
        end
        if not rank_found then
            if not for_each_map(rank_map, function(rank_key, rank_value)
                try_rank(rank_value, rank_key)
            end) then
                debug_log(env, "RankDataMap lookup failed (Find and ForEach).")
            end
        end
        call_entry_set(skill_entry, skill_data)
    end

    local found = false
    for skill_type = 0, 2 do
        local entry = find_map_entry(skill_map, skill_type)
        if entry ~= nil and unwrap_element(entry) ~= nil then
            found = true
            handle_skill(entry, skill_type)
        end
    end
    if not found then
        if not for_each_map(skill_map, function(skill_key, skill_value)
            handle_skill(skill_value, skill_key)
        end) then
            debug_log(env, "SkillDataMap lookup failed (Find and ForEach).")
        end
    end
    if processed == 0 then
        debug_log(env, "SkillDataMap yielded no rank entries.")
    end
    return processed
end

local function zero_card_once(asset)
    if not is_trick_card(asset) then
        return false
    end
    local key = U.object_key(asset)
    if key == nil or state.zeroed_cards[key] then
        return false
    end
    local ok = true
    if not pcall(function() asset.RequiredAlcohol = 0 end) then
        ok = false
    end
    if not pcall(function() asset.bRequiredAlcoholIsPercentage = false end) then
        ok = false
    end
    if not pcall(function() asset.RankRequiredAlcoholMode = 0 end) then
        ok = false
    end
    local array = U.get(asset, "RankRequiredAlcohol", nil)
    if array ~= nil then
        local count = 0
        local ok_n, n = pcall(function() return array:GetArrayNum() end)
        if ok_n and type(n) == "number" then
            count = n
        else
            local ok_l, len = pcall(function() return #array end)
            if ok_l and type(len) == "number" then
                count = len
            end
        end
        for i = 1, count do
            if not pcall(function() array[i] = 0 end) then
                ok = false
            end
        end
    end
    if not ok then
        debug_log(state.env, "failed to zero requirements for " .. full_name(asset))
        return false
    end
    state.zeroed_cards[key] = asset
    debug_log(state.env, string.format("zeroed hand card %s.", full_name(asset)))
    return true
end

local function zero_current_hand()
    local count = 0
    local progress = state.progress_subsystem
    if not U.is_valid(progress) then
        progress = U.find_first("BCS_PlayerProgressSubsystem")
        state.progress_subsystem = progress
    end
    local items = {}
    if U.is_valid(progress) then
        local ok, hand = U.call(progress, "GetCurrentSkillItems")
        if not (ok and hand ~= nil) then
            hand = U.get(progress, "CurrentSkillItems", nil)
        end
        items = U.tarray(hand)
    end
    for _, item in ipairs(items) do
        local asset = U.unwrap_param(item)
        local data = get_field(asset, "SkillItemData", nil)
        if U.is_valid(data) then
            asset = data
        end
        if zero_card_once(asset) then
            count = count + 1
        end
    end
    local main_game = find_main_game(state.env)
    if U.is_valid(main_game) then
        local placement = U.get(main_game, "SkillItemPlacementHandler", nil)
        if U.is_valid(placement) then
            local ok_placed, placed = U.call(placement, "GetPlacementSkillItems")
            if ok_placed and placed ~= nil then
                for _, item in ipairs(U.tarray(placed)) do
                    local asset = U.unwrap_param(item)
                    local data = get_field(asset, "SkillItemData", nil)
                    if U.is_valid(data) then
                        asset = data
                    end
                    if zero_card_once(asset) then
                        count = count + 1
                    end
                end
            end
        end
    end
    debug_log(state.env, string.format("acceptance turn hand zeroed: %d card(s).", count))
    return count
end

local function zero_hand_for_turn()
    if state.hand_zeroed then
        return 0
    end
    state.hand_zeroed = true
    return zero_current_hand()
end


local function effect_class_name(effect)
    if not U.is_valid(effect) then
        return ""
    end
    local ok, name = pcall(function()
        return effect:GetClass():GetFName():ToString()
    end)
    if ok and type(name) == "string" then
        return name
    end
    return ""
end

local function is_overkill_effect(effect)
    if not U.is_valid(effect) then
        return false
    end
    local cls = effect_class_name(effect)
    if cls:find("Overkill", 1, true) then
        return true
    end
    local fam_class = get_field(effect, "FamAbilityClass", nil)
    if fam_class ~= nil then
        local inner = fam_class
        local has_get, fam_get = pcall(function()
            return fam_class.get
        end)
        if has_get and type(fam_get) == "function" then
            local ok_i, value = pcall(function()
                return fam_class:get()
            end)
            if ok_i and value ~= nil then
                inner = value
            end
        end
        if U.is_valid(inner) then
            local ok_n, name = pcall(function()
                return inner:GetFName():ToString()
            end)
            if ok_n and type(name) == "string"
                and name:find("OverkillOnlyFinish", 1, true) then
                return true
            end
            local ok_f, full = pcall(function()
                return inner:GetFullName()
            end)
            if ok_f and type(full) == "string"
                and full:find("OverkillOnlyFinish", 1, true) then
                return true
            end
        end
    end
    return false
end

local function root_effect(effect)
    if U.is_valid(effect) then
        pcall(function()
            effect:AddToRoot()
        end)
    end
end

local function unroot_effect(effect)
    if U.is_valid(effect) then
        pcall(function()
            effect:RemoveFromRoot()
        end)
    end
end

local function neutralize_running_original_effect(env)
    local abilities = U.find_all("BCS_FamSkillAbility_OverkillOnlyFinish")
    if #abilities > 0 then
        log(env, string.format(
            "found %d running OverkillOnlyFinish ability(ies); cancelling.",
            #abilities
        ))
        for _, ability in ipairs(abilities) do
            local effect = U.get(ability, "InstalledEffect", nil)
            if U.is_valid(effect) then
                local ok = U.call(effect, "OnEnd")
                if ok then
                    pcall(function()
                        effect.bIsActive = false
                    end)
                end
            end
            local ok = U.call(ability, "K2_CancelAbility")
            if not ok then
                U.call(ability, "CancelAbility")
            end
        end
    end
    local main_game = find_main_game(env)
    local player = U.get(main_game, "Player", nil)
    local player_status = U.get(player, "DrinkerStatus", nil)
    local bartender = U.get(main_game, "Bartender", nil)
    local bartender_status = U.get(bartender, "DrinkerStatus", nil)
    local status_list = { player_status, bartender_status }
    for _, status in ipairs(status_list) do
        if U.is_valid(status) then
            local effects = U.tarray(U.get(status, "DrinkResultEffects", nil))
            for _, effect in ipairs(effects) do
                local cls = effect_class_name(effect)
                if cls:find("OverkillOnly", 1, true) then
                    log(env, "removing lingering OverkillOnly DrinkResultEffect.")
                    local ok = U.call(effect, "OnEnd")
                    if ok then
                        pcall(function()
                            effect.bIsActive = false
                        end)
                    end
                end
            end
        end
    end
end

local function patch_rule_asset(asset, env)
    if not U.is_valid(asset) then
        return false
    end
    if rule_id_of(asset, env) ~= LAST_CALL_ID then
        return false
    end
    state.rule_name_text = U.to_text(U.get(asset, "ItemName", nil), "") or ""
    if state.rule_patched then
        if U.is_valid(state.rule_asset) and U.same_uobj(state.rule_asset, asset) then
            return true
        end
        state.rule_patched = false
        state.rule_asset = nil
        state.rule_originals = nil
    end
    local skill_map = U.get(asset, "SkillDataMap", nil)
    if skill_map == nil then
        debug_log(env, "rule asset has no SkillDataMap; native effect not patched.")
        return false
    end
    local originals = {}
    local removed_count = 0
    local removed_classes = {}
    local function on_rank(skill_type, rank, rank_entry, rank_data, skill_data)
        local effects = get_field(rank_data, "SkillEffects", nil)
        local original_effects = array_values(effects)
        local original_description = get_field(
            rank_data,
            "SkillDescriptionMain",
            nil
        )
        local original_text = U.to_text(original_description, "")
        local key = tostring(skill_type) .. ":" .. tostring(rank)
        originals[key] = {
            skill_type = skill_type,
            rank = rank,
            effects = original_effects,
            description_text = original_text or "",
        }
        for _, effect in ipairs(original_effects) do
            root_effect(effect)
        end
        if effects ~= nil then
            local keep = {}
            local removed = {}
            for _, effect in ipairs(original_effects) do
                if is_overkill_effect(effect) then
                    removed[#removed + 1] = effect
                else
                    keep[#keep + 1] = effect
                end
            end
            if #removed == 0 and #original_effects > 0 then
                -- The rule's only gameplay effect is being replaced; clear all
                -- entries if the OverkillOnlyFinish reference cannot be found.
                keep = {}
                removed = original_effects
                debug_log(
                    env,
                    "no OverkillOnlyFinish effect identified; clearing all SkillEffects."
                )
            end
            if #removed > 0 then
                removed_count = removed_count + #removed
                for _, effect in ipairs(removed) do
                    local cls = effect_class_name(effect)
                    if cls ~= "" then
                        removed_classes[#removed_classes + 1] = cls
                    end
                end
            end
            array_empty(effects)
            for _, effect in ipairs(keep) do
                if U.is_valid(effect) then
                    array_add(effects, effect)
                end
            end
        end
        pcall(function()
            rank_data.SkillDescriptionMain = U.make_ftext(LAST_CALL_DESCRIPTION)
        end)
        if not call_entry_set(rank_entry, rank_data) then
            debug_log(env, "failed to write rank data back to RankDataMap.")
        end
    end
    local processed = iter_skill_rank_entries(skill_map, env, on_rank)
    if processed == 0 then
        local pairs_count = "?"
        pcall(function()
            pairs_count = #skill_map
        end)
        debug_log(env, string.format(
            "rule asset has no rank data (SkillDataMap pairs=%s); native effect not patched.",
            tostring(pairs_count)
        ))
        return false
    end
    state.rule_asset = asset
    state.rule_originals = originals
    state.rule_patched = true
    local classes = #removed_classes > 0
        and table.concat(removed_classes, ", ") or "none"
    log(env, string.format(
        "native rule patched (ranks=%d, removed_effects=%d, classes=%s).",
        processed,
        removed_count,
        classes
    ))
    if removed_count == 0 then
        debug_log(env, "no SkillEffects were removed; the original rule may implement its effect elsewhere.")
    end
    neutralize_running_original_effect(env)
    return true
end

local function ensure_native_rule_patched(env)
    if state.rule_patched and U.is_valid(state.rule_asset) then
        return true
    end
    local asset = nil
    if env ~= nil and type(env.get_rule_asset) == "function" then
        local ok, result = pcall(env.get_rule_asset, LAST_CALL_ID)
        if ok and U.is_valid(result) then
            asset = result
        end
    end
    if not U.is_valid(asset) then
        asset = U.load_class(rule_path())
    end
    if not U.is_valid(asset) then
        debug_log(env, "rule asset is not loaded yet.")
        return false
    end
    return patch_rule_asset(asset, env)
end

local function restore_native_rule(env)
    if not state.rule_patched then
        return
    end
    local asset = state.rule_asset
    local originals = state.rule_originals or {}
    if U.is_valid(asset) then
        local skill_map = U.get(asset, "SkillDataMap", nil)
        if skill_map ~= nil then
            iter_skill_rank_entries(skill_map, env, function(skill_type, rank, rank_entry, rank_data)
                local original = originals[tostring(skill_type) .. ":" .. tostring(rank)]
                if original == nil then
                    return
                end
                local effects = get_field(rank_data, "SkillEffects", nil)
                if effects ~= nil then
                    array_empty(effects)
                    for _, effect in ipairs(original.effects or {}) do
                        if U.is_valid(effect) then
                            array_add(effects, effect)
                        end
                    end
                end
                pcall(function()
                    rank_data.SkillDescriptionMain = U.make_ftext(
                        original.description_text or ""
                    )
                end)
                if not call_entry_set(rank_entry, rank_data) then
                    debug_log(env, "failed to restore rank data in RankDataMap.")
                end
            end)
        end
    end
    for _, original in pairs(originals) do
        for _, effect in ipairs(original.effects or {}) do
            unroot_effect(effect)
        end
    end
    state.rule_patched = false
    state.rule_asset = nil
    state.rule_originals = nil
    state.rule_name_text = ""
    state.description_hook_logged = false
    log(env, "native rule restored.")
end

local function apply_division(env, main_game)
    if not U.is_valid(main_game) then
        return false
    end
    local player = U.get(main_game, "Player", nil)
    local player_status = U.get(player, "DrinkerStatus", nil)
    if U.is_valid(player_status) and U.get(player_status, "bBusted", false) == true then
        debug_log(env, "player busted; goddess alcohol division skipped.")
        return false
    end
    local bartender = U.get(main_game, "Bartender", nil)
    local status = U.get(bartender, "DrinkerStatus", nil)
    if not U.is_valid(status) then
        status = bartender
    end
    if not U.is_valid(status) then
        return false
    end
    local current = tonumber(U.get(status, "AlcoholCurrent", nil))
    local maximum = tonumber(U.get(status, "AlcoholMax", nil))
    local busted = U.get(status, "bBusted", false) == true
    if current == nil or maximum == nil then
        return false
    end
    if busted or current >= maximum then
        debug_log(env, string.format(
            "goddess at or above max (%s/%s); division skipped.",
            tostring(current),
            tostring(maximum)
        ))
        return false
    end
    local new_value = math.floor(current * HALF_MULTIPLIER)
    local ok, err = U.call(status, "SetCurrentAlcohol", new_value, true)
    if not ok then
        log(env, string.format(
            "failed to set goddess alcohol %s -> %s: %s",
            tostring(current),
            tostring(new_value),
            tostring(err)
        ))
        return false
    end
    log(env, string.format("goddess alcohol %s -> %s.", tostring(current), tostring(new_value)))
    return true
end

local function deactivate(env, reason)
    if not state.active then
        return
    end
    state.active = false
    state.turn_started = false
    state.hand_zeroed = false
    log(env, string.format(
        "deactivated (%s; card requirements remain zeroed).",
        tostring(reason)
    ))
end

local function finish_turn(env, reason, allow_division)
    if not state.active then
        return
    end
    if allow_division and not state.division_done and state.turn_started then
        local main_game = find_main_game(env)
        local current_round = read_round_number(main_game)
        local same_round = state.activation_round == nil
            or current_round == nil
            or current_round == state.activation_round
        if same_round then
            apply_division(env, main_game)
        else
            debug_log(env, "round changed; goddess alcohol division skipped.")
        end
        state.division_done = true
    end
    deactivate(env, reason)
end

local function activate(env)
    if state.active then
        -- Re-selecting Last Call while a previous turn is still active starts
        -- a fresh effect lifecycle instead of silently skipping it.
        deactivate(env, "superseded by a new acceptance")
    end
    local turn_already_started = state.turn_started
    state.active = true
    state.turn_started = false
    state.hand_zeroed = false
    state.division_done = false
    state.env = env
    local main_game = find_main_game(env)
    state.activation_round = read_round_number(main_game)
    neutralize_running_original_effect(env)
    log(env, string.format(
        "activated for the acceptance turn (round=%s).",
        tostring(state.activation_round)
    ))
    if turn_already_started then
        zero_hand_for_turn()
    end
end

local install_hooks

local function on_apply_fam_skill_pre(env, ctx, fam_skill_param)
    install_hooks(env)
    local asset = U.unwrap_param(fam_skill_param)
    if rule_id_of(asset, env) == LAST_CALL_ID then
        ensure_native_rule_patched(env)
        patch_rule_asset(asset, env)
    end
end

local function on_apply_fam_skill_combo_pre(env, ctx, primary_param, partner_param)
    install_hooks(env)
    local primary = U.unwrap_param(primary_param)
    local partner = U.unwrap_param(partner_param)
    if rule_id_of(primary, env) == LAST_CALL_ID then
        ensure_native_rule_patched(env)
        patch_rule_asset(primary, env)
    end
    if rule_id_of(partner, env) == LAST_CALL_ID then
        ensure_native_rule_patched(env)
        patch_rule_asset(partner, env)
    end
end

local function on_rank_post(env, ctx, ...)
    if not (state.enabled and state.installed) then
        return nil
    end
    local args = table.pack(...)
    local skill_item = nil
    for i = 1, args.n do
        local value = U.unwrap_param(args[i])
        if is_trick_card(value) then
            skill_item = value
            break
        end
    end
    if skill_item == nil or not state.zeroed_cards[U.object_key(skill_item) or ""] then
        return nil
    end
    debug_log_once(env, "rank_called", "GetEffectiveTrickRank post hook called.")
    return read_unlocked_rank(env, skill_item)
end

local function on_skill_description_main_post(env, ...)
    if not (state.enabled and state.installed) then
        return nil
    end
    local args = table.pack(...)
    local matched = false
    for i = 1, args.n do
        local skill_data = U.unwrap_param(args[i])
        if skill_data ~= nil then
            local name = U.to_text(get_field(skill_data, "SkillName", nil), "")
            if type(name) == "string" and name ~= "" then
                local target = state.rule_name_text or ""
                if (target ~= "" and name == target)
                    or name:find("终杯宣告", 1, true) ~= nil
                    or name:find("終杯宣告", 1, true) ~= nil
                    or name:find("Last Call", 1, true) ~= nil then
                    matched = true
                    break
                end
            end
        end
    end
    if not matched then
        return nil
    end
    if not state.description_hook_logged then
        state.description_hook_logged = true
        log(env, "description getter matched; returning updated Last Call text.")
    end
    return U.make_ftext(LAST_CALL_DESCRIPTION)
end

local function on_play_drink_to_board(env)
    install_hooks(env)
    if not state.active then
        return
    end
    if not state.turn_started then
        state.turn_started = true
        local count = zero_hand_for_turn()
        log(env, string.format("acceptance turn started (hand_zeroed=%d).", count))
    else
        log(env, "new deal while Last Call effect is still active; ending the previous turn.")
        finish_turn(env, "next deal fallback", true)
    end
end

local function on_suggest_change_rules(env)
    install_hooks(env)
    if not state.active then
        return
    end
    if state.turn_started then
        finish_turn(env, "next rule phase fallback", true)
    elseif not state.pending_last_call then
        finish_turn(env, "next rule phase fallback", true)
    else
        debug_log(env, "rule phase started while Last Call acceptance is pending; keeping it active.")
    end
end

local function on_draw_card(env)
    install_hooks(env)
    if not state.active then
        return
    end
    if not state.turn_started then
        debug_log(env, "DrawCard fired before the acceptance turn started; leaving the effect active.")
        return
    end
    finish_turn(env, "turn ended (draw card)", true)
end

local function on_bust(env, reason)
    install_hooks(env)
    if state.active then
        finish_turn(env, reason, false)
    end
end

local function on_reset_progress(env)
    if state.active then
        deactivate(env, "new game")
    end
    state.pending_last_call = false
    state.division_done = false
end

local function safe_callback(env, name, fn)
    return function(...)
        if not (state.enabled and state.installed) then
            return nil
        end
        local args = table.pack(...)
        local ok, result = pcall(fn, table.unpack(args, 1, args.n))
        if not ok then
            log(env, name .. " failed: " .. tostring(result))
            return nil
        end
        return result
    end
end

local function register_hook(env, target, pre_cb, post_cb)
    if state.hooks[target] then
        return true
    end
    if type(target) ~= "string" or target == ""
        or env == nil or type(env.register_hook) ~= "function" then
        return false
    end
    local ok, result = pcall(function()
        return env.register_hook(target, pre_cb, post_cb)
    end)
    if not ok or result == false then
        debug_log(env, "failed to register hook " .. tostring(target) .. ": " .. tostring(result))
        return false
    end
    state.hooks[target] = true
    return true
end

local function load_class(env, path)
    if type(path) ~= "string" or path == "" then
        return nil
    end
    local cached = state.classes[path]
    if U.is_valid(cached) then
        return cached
    end
    local class = U.load_class(path)
    if U.is_valid(class) then
        state.classes[path] = class
        return class
    end
    return nil
end

local function register_bp_hook(env, class_path, callback, name)
    if type(class_path) ~= "string" or class_path == "" then
        return false
    end
    local target = class_path .. ":K2_ActivateAbility"
    if state.hooks[target] then
        return true
    end
    local class = load_class(env, class_path)
    if class == nil then
        debug_log(env, "lifecycle class not loaded yet: " .. class_path)
        return false
    end
    return register_hook(env, target, safe_callback(env, name, callback), nil)
end

install_hooks = function(env)
    if env == nil or type(env.register_hook) ~= "function" then
        return
    end
    -- Native rule lifecycle and trick requirement paths.
    register_hook(
        env,
        asset_path("apply_fam_skill_fn", "/Script/Bacchus.BCS_MainGameSubsystem:ApplyFamSkill"),
        safe_callback(env, "ApplyFamSkill pre", function(ctx, fam_skill_param)
            on_apply_fam_skill_pre(env, ctx, fam_skill_param)
        end),
        nil
    )
    register_hook(
        env,
        asset_path("apply_fam_skill_combo_fn", "/Script/Bacchus.BCS_MainGameSubsystem:ApplyFamSkillCombo"),
        safe_callback(env, "ApplyFamSkillCombo pre", function(ctx, primary_param, partner_param)
            on_apply_fam_skill_combo_pre(env, ctx, primary_param, partner_param)
        end),
        nil
    )
    register_hook(
        env,
        "/Script/Bacchus.BCS_SkillDataFunctionLibrary:GetEffectiveTrickRank",
        function() end,
        safe_callback(env, "GetEffectiveTrickRank post", function(ctx, ...)
            return on_rank_post(env, ctx, ...)
        end)
    )
    register_hook(
        env,
        "/Script/Bacchus.BCS_SkillDataFunctionLibrary:GetSkillDescriptionMain",
        function() end,
        function(ctx, ...)
            local ok, result = pcall(on_skill_description_main_post, env, ctx, ...)
            if ok then
                return result
            end
            return nil
        end
    )
    register_hook(
        env,
        "/Script/Bacchus.BCS_PlayerProgressSubsystem:ResetProgressForNewGame",
        safe_callback(env, "ResetProgressForNewGame pre", function()
            on_reset_progress(env)
        end),
        nil
    )
    -- Turn/round lifecycle states. These are Blueprint functions, so the
    -- second RegisterHook callback is the post-execution callback.
    register_bp_hook(
        env,
        asset_path(
            "play_drink_to_board_class",
            "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_PlayDrinkToBoard.GA_MainGameState_PlayDrinkToBoard_C"
        ),
        function(ctx)
            on_play_drink_to_board(env)
        end,
        "PlayDrinkToBoard"
    )
    register_bp_hook(
        env,
        asset_path(
            "suggest_change_rules_class",
            "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_SuggestChangeRules.GA_MainGameState_SuggestChangeRules_C"
        ),
        function(ctx)
            on_suggest_change_rules(env)
        end,
        "SuggestChangeRules"
    )
    register_bp_hook(
        env,
        asset_path(
            "draw_card_class",
            "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_DrawCard.GA_MainGameState_DrawCard_C"
        ),
        function(ctx)
            on_draw_card(env)
        end,
        "DrawCard"
    )
    register_bp_hook(
        env,
        asset_path(
            "bust_player_class",
            "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_BustPlayer.GA_MainGameState_BustPlayer_C"
        ),
        function(ctx)
            on_bust(env, "player bust")
        end,
        "BustPlayer"
    )
    register_bp_hook(
        env,
        asset_path(
            "bust_bartender_class",
            "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_BustBartender.GA_MainGameState_BustBartender_C"
        ),
        function(ctx)
            on_bust(env, "goddess bust")
        end,
        "BustBartender"
    )
    register_bp_hook(
        env,
        asset_path(
            "bust_both_class",
            "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_BustBoth.GA_MainGameState_BustBoth_C"
        ),
        function(ctx)
            on_bust(env, "both bust")
        end,
        "BustBoth"
    )
    register_bp_hook(
        env,
        asset_path(
            "game_over_class",
            "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_GameOver.GA_MainGameState_GameOver_C"
        ),
        function(ctx)
            on_bust(env, "game over")
        end,
        "GameOver"
    )
end

function M.install(env)
    state.env = env
    state.enabled = true
    state.installed = true
    install_hooks(env)
    ensure_native_rule_patched(env)
end

function M.uninstall(env)
    state.enabled = false
    if state.active then
        deactivate(env, "effect uninstalled")
    end
    restore_native_rule(env)
    state.pending_last_call = false
    state.installed = false
end

function M.on_rule_selected(payload, env)
    if not (state.enabled and state.installed) then
        return
    end
    install_hooks(env)
    local main_id = payload and payload.main_rule_id
    local partner_id = payload and payload.partner_rule_id
    if main_id == LAST_CALL_ID or partner_id == LAST_CALL_ID then
        state.pending_last_call = true
        ensure_native_rule_patched(env)
    else
        state.pending_last_call = false
    end
    debug_log(env, string.format(
        "rule_selected main=%s partner=%s pending=%s.",
        tostring(main_id),
        tostring(partner_id),
        tostring(state.pending_last_call)
    ))
end

function M.on_rule_applied(payload, env)
    if not (state.enabled and state.installed) then
        return
    end
    install_hooks(env)
    local added = (payload and payload.added) or {}
    local has_last_call = false
    for _, id in ipairs(added) do
        if id == LAST_CALL_ID then
            has_last_call = true
            break
        end
    end
    debug_log(env, string.format(
        "rule_applied added=%s pending=%s.",
        table.concat(added, ","),
        tostring(state.pending_last_call)
    ))
    if has_last_call then
        ensure_native_rule_patched(env)
        state.pending_last_call = false
        -- Every actual application of Last Call starts a fresh acceptance
        -- turn, including a re-selection of the already-active rule.
        activate(env)
    end
end

function M.on_rule_removed(payload, env)
    if not (state.enabled and state.installed) then
        return
    end
    install_hooks(env)
    local removed = (payload and payload.removed) or {}
    for _, id in ipairs(removed) do
        if id == LAST_CALL_ID then
            if state.active then
                deactivate(env, "rule removed")
            end
            break
        end
    end
end

M._test = {
    state = state,
    reset = function()
        state.pending_last_call = false
        state.active = false
        state.turn_started = false
        state.division_done = false
        state.activation_round = nil
        state.hand_zeroed = false
        state.zeroed_cards = {}
        state.diag_logged = {}
        state.rule_asset = nil
        state.rule_originals = nil
        state.rule_patched = false
        state.progress_subsystem = nil
        state.env = nil
        state.rule_name_text = ""
        state.description_hook_logged = false
    end,
    activate = activate,
    deactivate = deactivate,
    finish_turn = finish_turn,
    ensure_native_rule_patched = ensure_native_rule_patched,
    patch_rule_asset = patch_rule_asset,
    restore_native_rule = restore_native_rule,
    zero_current_hand = zero_current_hand,
    zero_hand_for_turn = zero_hand_for_turn,
    is_trick_card = is_trick_card,
    is_overkill_effect = is_overkill_effect,
    read_unlocked_rank = read_unlocked_rank,
    on_rank_post = on_rank_post,
    on_skill_description_main_post = on_skill_description_main_post,
    LAST_CALL_DESCRIPTION = LAST_CALL_DESCRIPTION,
}

local Rules = rawget(_G, "Femme_EnhancementRules")
if type(Rules) == "table" then
    Rules.register_effect({
        id = EFFECT_ID,
        install = M.install,
        uninstall = M.uninstall,
        on_rule_selected = M.on_rule_selected,
        on_rule_applied = M.on_rule_applied,
        on_rule_removed = M.on_rule_removed,
    })
end

return M
