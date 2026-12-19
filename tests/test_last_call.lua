-- Offline tests for the Last Call rule effect.
-- Run independently: lua tests/test_last_call.lua

local source = debug.getinfo(1, "S").source
local test_path = source:sub(1, 1) == "@" and source:sub(2) or source
local test_dir = test_path:match("^(.*)[/\\][^/\\]+$") or "."
package.path = test_dir .. "/../ue4ss_mod/FemmeEnhancement/Scripts/?.lua;" .. package.path

local config = require("FemmeEnhancement.config.settings")
local rule_framework = require("FemmeEnhancement.rule_framework")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(string.format(
            "%s: expected %s, got %s",
            message or "assertion",
            tostring(expected),
            tostring(actual)
        ), 2)
    end
end

local old_api = _G.Femme_EnhancementRules
_G.Femme_EnhancementRules = rule_framework
rule_framework.reset()

local last_call = require("FemmeEnhancement.rule_effects.last_call")
local test = last_call._test
test.reset()
last_call.install({ register_hook = function() return true end, log = function() end })
test.reset()

local function make_array(values)
    local array = { _valid = true, _n = #values }
    for i, value in ipairs(values) do
        array[i] = value
    end
    function array:GetArrayNum()
        return self._n
    end
    function array:Empty()
        local n = self._n
        self._n = 0
        for i = 1, n do
            self[i] = nil
        end
    end
    function array:Add(value)
        self._n = self._n + 1
        self[self._n] = value
    end
    return array
end

local function make_asset(full_name, values)
    local asset = {
        _valid = true,
        _name = full_name,
        _address = full_name,
        RequiredAlcohol = values and values.RequiredAlcohol or 0,
        bRequiredAlcoholIsPercentage = values and values.bRequiredAlcoholIsPercentage or false,
        RankRequiredAlcohol = make_array(values and values.RankRequiredAlcohol or {}),
        RankRequiredAlcoholMode = values and values.RankRequiredAlcoholMode or 0,
        bCanSelect = values and values.bCanSelect or false,
        SkillItemID = tonumber(tostring(full_name):match("(%d+)$")) or 0,
    }
    function asset:IsValid() return self._valid end
    function asset:GetAddress() return self._address end
    function asset:GetFullName() return self._name end
    function asset:GetName() return self._name end
    return asset
end

local function make_effect(class_name, ability_name)
    local effect = { _valid = true, _class = class_name, _root = false, _ends = 0 }
    function effect:IsValid() return self._valid end
    function effect:GetClass()
        return {
            GetFName = function()
                return {
                    ToString = function()
                        return effect._class
                    end,
                }
            end,
        }
    end
    function effect:AddToRoot() self._root = true end
    function effect:RemoveFromRoot() self._root = false end
    function effect:OnEnd() self._ends = self._ends + 1 end
    if ability_name ~= nil then
        effect.FamAbilityClass = {
            _valid = true,
            GetFName = function() return { ToString = function() return ability_name end } end,
            GetFullName = function() return ability_name end,
        }
    end
    return effect
end

local function make_map(entries)
    local map = { _entries = entries }
    function map:Find(_)
        error("simulated TMap:Find unavailable", 2)
    end
    function map:ForEach(callback)
        for key, entry in pairs(self._entries) do
            local inner = entry
            if type(entry) == "table" and type(entry.get) == "function" then
                local ok, unwrapped = pcall(function()
                    return entry:get()
                end)
                if ok then
                    inner = unwrapped
                end
            end
            local ok, value = pcall(callback, key, {
                get = function()
                    return inner
                end,
                set = function(_, new_value)
                    map._entries[key] = new_value
                end,
            })
            if not ok then
                error(value, 2)
            end
        end
    end
    return map
end

local function make_rule_asset(effect, keep_effect)
    local rank_data = {
        _valid = true,
        SkillEffects = make_array({ effect, keep_effect }),
        SkillDescriptionMain = "native text",
    }
    local skill_data = {
        _valid = true,
        RankDataMap = make_map({ [0] = rank_data }),
    }
    local asset = make_asset("DA_FamSkillItem_0014", { bCanSelect = false })
    asset.SkillItemID = 14
    asset.SkillDataMap = make_map({ [1] = skill_data })
    return asset, rank_data
end

local function make_status(current, maximum)
    local status = {
        _valid = true,
        AlcoholCurrent = current,
        AlcoholMax = maximum,
        bBusted = false,
        _sets = {},
    }
    function status:SetCurrentAlcohol(value)
        self.AlcoholCurrent = value
        self._sets[#self._sets + 1] = value
    end
    return status
end

local function make_env(rank)
    local status = make_status(10, 30)
    local player_status = make_status(0, 30)
    local player = { _valid = true, DrinkerStatus = player_status }
    local game = {
        _valid = true,
        CurrentRoundNumber = 1,
        CurrentTurn = 1,
        Player = player,
        Bartender = status,
        CurrentFamSkills = {},
    }
    local progress = { _valid = true, _hand = {} }
    function progress:IsValid() return self._valid end
    function progress:GetSkillRankByAsset(asset)
        return rank[asset._name] or 0
    end
    function progress:GetCurrentSkillItems()
        return self._hand
    end
    function game:IsValid() return self._valid end
    function game:GetCurrentRoundNumber() return self.CurrentRoundNumber end
    function game:OnTrickUseConditionChangedDelegate() end
    function game:OnTrickUseConditionChangedDelegate__DelegateSignature() end
    function player:IsValid() return self._valid end
    function status:IsValid() return self._valid end
    function player_status:IsValid() return self._valid end
    local env = {
        _game = game,
        _progress = progress,
        _status = status,
        _log = {},
        U = {
            is_valid = function(obj)
                return type(obj) == "table" and obj._valid ~= false
            end,
            get = function(obj, key, default)
                if type(obj) == "table" and obj[key] ~= nil then
                    return obj[key]
                end
                return default
            end,
            call = function(obj, method, ...)
                local fn = type(obj) == "table" and obj[method] or nil
                if type(fn) ~= "function" then
                    return false, "missing method"
                end
                return pcall(fn, obj, ...)
            end,
            tarray = function(value)
                local out = {}
                for i = 1, value._n or #value do
                    out[#out + 1] = value[i]
                end
                return out
            end,
            unwrap_param = function(value) return value end,
            object_key = function(obj)
                return obj and obj:GetAddress() or nil
            end,
            same_uobj = function(a, b)
                return a == b
            end,
            asset_id = function(asset, prefix, numeric_id)
                return string.format("%s_%04d", prefix, numeric_id or 0)
            end,
            find_first = function(name)
                if name == "BCS_MainGameSubsystem" then
                    return game
                end
                if name == "BCS_PlayerProgressSubsystem" then
                    return progress
                end
                return nil
            end,
            find_all = function(name)
                if name == "BCS_SkillItemDataAsset" then
                    return env._cards or {}
                end
                return {}
            end,
            load_class = function() return nil end,
            make_ftext = function(text) return text end,
            to_text = function(value) return tostring(value or "") end,
        },
        reader = {
            find_main_game = function() return game end,
        },
        register_hook = function() return true end,
        log = function(message)
            env._log[#env._log + 1] = message
        end,
    }
    return env, status, game
end

local function test_hand_card_requirement_zeroed_permanently()
    test.reset()
    local env = make_env({})
    test.state.env = env
    local card = make_asset("DA_SkillItemV2_0001", {
        RequiredAlcohol = 12,
        bRequiredAlcoholIsPercentage = true,
        RankRequiredAlcohol = { 1, 13, 25, 37 },
        RankRequiredAlcoholMode = 1,
        bCanSelect = true,
    })
    local outside = make_asset("DA_SkillItemV2_0002", {
        RequiredAlcohol = 8,
        RankRequiredAlcohol = { 2, 14, 26, 38 },
        bCanSelect = true,
    })
    env._progress._hand = { { SkillItemData = card } }
    env._cards = { outside }
    test.state.progress_subsystem = env._progress
    assert_equal(test.is_trick_card(card), true, "trick card detection")
    assert_equal(card.RequiredAlcohol, 12, "requirement unchanged before activation")
    test.state.active = true
    local count = test.zero_current_hand()
    assert_equal(count, 1, "one hand card patched")
    assert_equal(card.RequiredAlcohol, 0, "rank 0 requirement")
    assert_equal(card.bRequiredAlcoholIsPercentage, false, "percentage disabled")
    assert_equal(card.RankRequiredAlcohol[1], 0, "rank requirement 1 zeroed")
    assert_equal(card.RankRequiredAlcohol[4], 0, "rank requirement MAX zeroed")
    assert_equal(outside.RequiredAlcohol, 8, "non-hand card is untouched")
    assert_equal(test.zero_current_hand(), 0, "same card is not patched again")
    test.state.active = false
    test.deactivate(env, "turn end")
    assert_equal(card.RequiredAlcohol, 0, "hand card requirement remains zero after deactivate")
    assert_equal(card.RankRequiredAlcohol[2], 0, "rank requirement remains zero after deactivate")
    last_call.on_rule_removed({ removed = { "DA_FamSkillItem_0014" } }, env)
    assert_equal(card.RequiredAlcohol, 0, "hand card requirement remains zero after rule removal")
    local before_uninstall = card.RequiredAlcohol
    last_call.uninstall(env)
    assert_equal(before_uninstall, 0, "hand card requirement was zero before uninstall")
    assert_equal(card.RequiredAlcohol, 0, "hand card requirement remains zero after uninstall")
end

local function test_rank_lookup_and_overkill_detection()
    test.reset()
    test.state.enabled = true
    test.state.installed = true
    local card = make_asset("DA_SkillItemV2_0001", { bCanSelect = true })
    local env = make_env({ ["DA_SkillItemV2_0001"] = 2 })
    test.state.progress_subsystem = env._progress
    assert_equal(test.read_unlocked_rank(env, card), 2, "highest unlocked trick rank")
    assert_equal(test.on_rank_post(env, {}, env._game, card), nil, "unmodified card uses native rank")
    test.state.zeroed_cards[card:GetAddress()] = card
    assert_equal(test.on_rank_post(env, {}, env._game, card), 2, "zeroed card uses unlocked max rank")
    test.state.active = false
    assert_equal(test.on_rank_post(env, {}, env._game, card), 2, "rank override persists after turn")

    local overkill = make_effect("BCS_DrinkResultEffect_OverkillOnly")
    local other = make_effect("BCS_DrinkResultEffect_AddAlcohol")
    assert_equal(test.is_overkill_effect(overkill), true, "OverkillOnly detected")
    assert_equal(test.is_overkill_effect(other), false, "other drink effect remains untouched")

    -- Trick cards remain identifiable when bCanSelect is false.
    local unselectable = make_asset("DA_SkillItemV2_0002", { bCanSelect = false })
    assert_equal(test.is_trick_card(unselectable), true, "unselectable trick card is recognized")
    local runtime_asset = make_asset("BCS_SkillItemDataAsset_42", { bCanSelect = false })
    assert_equal(test.is_trick_card(runtime_asset), true, "runtime trick asset is recognized")
    test.reset()
end

local function test_rule_asset_patch_and_restore()
    test.reset()
    local env = make_env({})
    local overkill = make_effect("BCS_DrinkResultEffect_OverkillOnly")
    local other = make_effect("BCS_DrinkResultEffect_AddAlcohol")
    local rule, rank_data = make_rule_asset(overkill, other)
    assert_equal(test.patch_rule_asset(rule, env), true, "Last Call rule asset patched")
    assert_equal(rank_data.SkillEffects._n, 1, "only the non-Overkill effect remains")
    assert_equal(rank_data.SkillEffects[1], other, "other rule effect preserved")
    assert_equal(rank_data.SkillDescriptionMain, test.LAST_CALL_DESCRIPTION, "description replaced")
    assert_equal(overkill._root, true, "removed effect kept alive for restore")
    test.restore_native_rule(env)
    assert_equal(rank_data.SkillEffects._n, 2, "original rule effects restored")
    assert_equal(rank_data.SkillEffects[1], overkill, "Overkill effect restored")
    assert_equal(rank_data.SkillEffects[2], other, "other effect still present")
    assert_equal(rank_data.SkillDescriptionMain, "native text", "native description restored")
    assert_equal(overkill._root, false, "restored effect unrooted")
end

local function test_turn_ends_in_alcohol_division()
    test.reset()
    local env, status, game = make_env({})
    test.state.enabled = true
    test.state.installed = true
    test.activate(env)
    test.state.turn_started = true
    status.AlcoholCurrent = 7
    status.AlcoholMax = 30
    test.finish_turn(env, "draw card", true)
    assert_equal(status.AlcoholCurrent, 3, "goddess alcohol is floor(current / 2)")
    assert_equal(#status._sets, 1, "division applies once")
    assert_equal(test.state.active, false, "one-turn effect is inactive after turn end")
end

local function test_max_alcohol_and_busted_skip_division()
    test.reset()
    local env, status = make_env({})
    test.state.enabled = true
    test.state.installed = true
    test.activate(env)
    test.state.turn_started = true
    status.AlcoholCurrent = 30
    status.AlcoholMax = 30
    test.finish_turn(env, "draw card", true)
    assert_equal(status.AlcoholCurrent, 30, "at max alcohol leaves the finished game untouched")
    assert_equal(#status._sets, 0, "no setter call at max alcohol")

    test.reset()
    local env2, status2 = make_env({})
    test.state.enabled = true
    test.state.installed = true
    test.activate(env2)
    test.state.turn_started = true
    status2.AlcoholCurrent = 10
    status2.AlcoholMax = 30
    status2.bBusted = true
    test.finish_turn(env2, "draw card", true)
    assert_equal(status2.AlcoholCurrent, 10, "busted drinker is left alone")
end

local function test_removed_paths_not_registered()
    local hooks = test.state.hooks
    assert_equal(hooks["/Script/Bacchus.BCS_SkillDataFunctionLibrary:GetEffectiveTrickRequiredAlcohol"], nil, "no requirement override hook")
    assert_equal(hooks["/Script/Bacchus.BCS_MainGameSubsystem:CanUseTrick"], nil, "no CanUseTrick hook")
    assert_equal(hooks["/Script/Bacchus.BCS_SkillItem:CanUseTrick"], nil, "no card actor CanUseTrick hook")
    assert_equal(hooks["/Script/Bacchus.BCS_SkillItem:HandleTrickUseConditionChanged"], nil, "no card actor refresh hook")
    assert_equal(hooks["/Script/Bacchus.BCS_MainGameSubsystem:SelectRandomFamSkillItem"], nil, "selection pending is driven by rule_selected")
    assert_equal(hooks["/Script/Bacchus.BCS_SkillDataFunctionLibrary:GetEffectiveTrickRank"], true, "highest rank hook remains")
    assert_equal(hooks["/Script/Bacchus.BCS_SkillDataFunctionLibrary:GetSkillDescriptionMain"], true, "description hook remains")
end


local function test_rule_lifecycle_pending()
    test.reset()
    test.state.enabled = true
    test.state.installed = true
    local env = make_env({})
    last_call.on_rule_selected({ main_rule_id = "DA_FamSkillItem_0014" }, env)
    assert_equal(test.state.pending_last_call, true, "selected Last Call is pending acceptance")
    last_call.on_rule_applied({ added = { "DA_FamSkillItem_0014" } }, env)
    assert_equal(test.state.active, true, "newly applied Last Call activates its one-turn effect")
    assert_equal(test.state.pending_last_call, false, "acceptance consumes the pending marker")
    last_call.on_rule_removed({ removed = { "DA_FamSkillItem_0014" } }, env)
    assert_equal(test.state.active, false, "removed Last Call ends its effect")

    test.reset()
    test.state.enabled = true
    test.state.installed = true
    last_call.on_rule_applied({ added = { "DA_FamSkillItem_0014" } }, env)
    assert_equal(test.state.active, true, "Last Call application starts a fresh acceptance even without a selection marker")

    test.reset()
    test.state.enabled = true
    test.state.installed = true
    last_call.on_rule_selected({ main_rule_id = "DA_FamSkillItem_0014" }, env)
    last_call.on_rule_selected({ main_rule_id = "DA_FamSkillItem_0001" }, env)
    assert_equal(test.state.pending_last_call, false, "another selection clears the pending marker")

    -- Re-selecting an already-active Last Call must arm a fresh acceptance.
    test.reset()
    test.state.enabled = true
    test.state.installed = true
    test.state.active = true
    test.state.turn_started = true
    test.state.hand_zeroed = true
    test.deactivate(env, "turn ended")
    last_call.on_rule_selected({ main_rule_id = "DA_FamSkillItem_0014" }, env)
    last_call.on_rule_removed({ removed = { "DA_FamSkillItem_0014" } }, env)
    assert_equal(test.state.pending_last_call, true, "removal does not consume a fresh selection")
    last_call.on_rule_applied({ added = { "DA_FamSkillItem_0008" } }, env)
    assert_equal(test.state.pending_last_call, true, "unrelated rule_applied does not consume the marker")
    last_call.on_rule_applied({ added = { "DA_FamSkillItem_0014" } }, env)
    assert_equal(test.state.active, true, "re-selected Last Call activates again")
    assert_equal(test.state.pending_last_call, false, "re-application consumes the pending marker")
end

local function test_turn_snapshot_runs_once_and_excludes_rule_asset()
    test.reset()
    local env = make_env({})
    test.state.env = env
    test.state.progress_subsystem = env._progress
    test.state.active = true
    local card = make_asset("DA_SkillItemV2_0003", {
        RequiredAlcohol = 18,
        RankRequiredAlcohol = { 18, 22, 26, 30 },
        bCanSelect = true,
    })
    env._progress._hand = { { SkillItemData = card } }
    local count = test.zero_hand_for_turn()
    assert_equal(count, 1, "current hand card is patched")
    assert_equal(card.RequiredAlcohol, 0, "hand card requirement zeroed")
    assert_equal(test.zero_hand_for_turn(), 0, "turn snapshot only runs once")

    test.reset()
    test.state.env = env
    test.state.progress_subsystem = env._progress
    test.state.active = true
    env._progress._hand = {}
    local rule = make_asset("DA_FamSkillItem_0014", { bCanSelect = true })
    assert_equal(test.is_trick_card(rule), false, "rule asset is never treated as a trick card")
    assert_equal(test.zero_current_hand(), 0, "rule asset is not patched as a trick card")

    test.reset()
end

local function test_description_getter_override()
    test.reset()
    test.state.enabled = true
    test.state.installed = true
    test.state.rule_name_text = "终杯宣告"
    local env = make_env({})
    local result = test.on_skill_description_main_post(env, { SkillName = "终杯宣告" })
    assert_equal(result, test.LAST_CALL_DESCRIPTION, "rule description getter returns new text")
    local other = test.on_skill_description_main_post(env, { SkillName = "双倍" })
    assert_equal(other, nil, "other skill descriptions remain untouched")

    -- TMap values returned via ForEach are RemoteUnrealParams (userdata-like)
    local wrapped_value = { SkillName = "终杯宣告" }
    local wrapped = setmetatable({}, {
        __index = function(_, key)
            if key == "get" then
                return function()
                    return wrapped_value
                end
            end
            return nil
        end,
    })
    local wrapped_result = test.on_skill_description_main_post(env, wrapped)
    assert_equal(wrapped_result, test.LAST_CALL_DESCRIPTION, "wrapped TMap description value is handled")
end

local tests = {
    { "hand card requirement zeroed permanently", test_hand_card_requirement_zeroed_permanently },
    { "highest rank lookup and OverkillOnly detection", test_rank_lookup_and_overkill_detection },
    { "rule asset patch and restore", test_rule_asset_patch_and_restore },
    { "turn end halves goddess alcohol", test_turn_ends_in_alcohol_division },
    { "max alcohol and busted state skip division", test_max_alcohol_and_busted_skip_division },
    { "removed requirement paths are not registered", test_removed_paths_not_registered },
    { "Last Call acceptance lifecycle and pending marker", test_rule_lifecycle_pending },
    { "turn snapshot runs once and excludes rule asset", test_turn_snapshot_runs_once_and_excludes_rule_asset },
    { "rule description getter override", test_description_getter_override },
}

for _, entry in ipairs(tests) do
    entry[2]()
    print("ok - " .. entry[1])
end
print(string.format("passed %d tests", #tests))

rule_framework.reset()
_G.Femme_EnhancementRules = old_api
