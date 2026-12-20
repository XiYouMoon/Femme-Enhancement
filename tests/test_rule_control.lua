-- Offline integration test for rule_control's hook orchestration.
--
-- UE object access is replaced with small Lua fakes; the real rule policy,
-- selection, bridge, and framework modules are exercised. Run from the
-- repository root:
--   lua tests/test_rule_control.lua

local source = debug.getinfo(1, "S").source
local test_path = source:sub(1, 1) == "@" and source:sub(2) or source
local test_dir = test_path:match("^(.*)[/\\][^/\\]+$") or "."
package.path = test_dir .. "/../ue4ss_mod/FemmeEnhancement/Scripts/?.lua;" .. package.path

local config = require("FemmeEnhancement.config.settings")
local rule_bridge = require("FemmeEnhancement.rule_bridge")
local rule_policy = require("FemmeEnhancement.config.rule_policy")
local rule_framework = require("FemmeEnhancement.rule_framework")

if type(rule_policy.set_random) == "function" then
    rule_policy.set_random(function() return 0.99 end)
end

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

local function deep_copy(value)
    if type(value) ~= "table" then
        return value
    end
    local copy = {}
    for key, item in pairs(value) do
        copy[deep_copy(key)] = deep_copy(item)
    end
    return copy
end

local function fake_is_valid(value)
    return type(value) == "table" and value._valid ~= false
end

local function fake_call(object, method, ...)
    local fn = object[method]
    if type(fn) ~= "function" then
        return false, "missing method"
    end
    local args = table.pack(...)
    local ok, result = pcall(fn, object, table.unpack(args, 1, args.n))
    if ok then
        return true, result
    end
    return false, result
end

local fake_u = {
    is_valid = fake_is_valid,
    deep_copy = deep_copy,
    unwrap_param = function(value)
        if type(value) == "table" and type(value.get) == "function" then
            return value:get()
        end
        return value
    end,
    call = fake_call,
    get = function(object, key, default)
        if object[key] ~= nil then
            return object[key]
        end
        return default
    end,
}

local hooks = {}
_G.RegisterHook = function(target, pre_cb, post_cb)
    hooks[target] = { pre = pre_cb, post = post_cb }
end

local asset_a = { _valid = true, id = "A" }
local asset_b = { _valid = true, id = "B" }
local goddess_alcohol = 18
local current_turn = 1
local current_round = 1
local main_game = {
    _valid = true,
    CurrentTurn = 1,
    FamRuleGauge = 1,
    LastSuggestedFamSkill = nil,
    LastSuggestedFamSkillPartner = nil,
    PendingNextFamSkill = nil,
    PendingNextFamSkillPartner = nil,
}
function main_game:AddFamRuleGauge(delta)
    self.FamRuleGauge = math.max(0, math.min(3, (self.FamRuleGauge or 0) + delta))
end
function main_game:GetCurrentRoundNumber()
    return current_round
end
function main_game:GetCurrentTurn()
    return current_turn
end
local ability = { _valid = true, ForceSuggest = false }

local fake_reader = {
    find_main_game = function()
        return main_game
    end,
    read_public_context = function()
        return {
            turn = current_turn,
            round = current_round,
            player = {},
            goddess = { alcohol = goddess_alcohol, max = 30, busted = false },
            coins = 0,
            hand_count = 0,
            hand_limit = 6,
            lives = 1,
            max_lives = 1,
            rules = { active_ids = {}, gauge = main_game.FamRuleGauge, gauge_max = 3 },
        }
    end,
    read_unlocked_drinks = function()
        return nil
    end,
    read_rule_assets = function()
        return {
            { id = "A", asset = asset_a },
            { id = "B", asset = asset_b },
        }
    end,
    rule_metadata = function(asset)
        return {
            id = asset.id,
            name = asset.id,
            description = "",
            enabled = true,
            required_fam_alcohol_percent = 0,
        }
    end,
    rule_condition_met = function()
        return true
    end,
    read_pending_rule_ids = function()
        local main = main_game.LastSuggestedFamSkill
        local partner = main_game.LastSuggestedFamSkillPartner
        return {
            main_id = main and main.id or nil,
            partner_id = partner and partner.id or nil,
        }
    end,
    read_active_rule_ids = function()
        return {}
    end,
    read_rule_gauge = function()
        return main_game.FamRuleGauge, 3
    end,
}

package.loaded["FemmeEnhancement.ue_util"] = fake_u
package.loaded["FemmeEnhancement.game_reader"] = fake_reader

config.limit.Rule_regardless_of_turn = 0.6
config.rules.enabled = true
config.rules.selection_enabled = true
config.rules.default_weight = 0
config.rules.weights = { A = 1, B = 0 }
config.rules.partner_probability = 0
config.rules.reroll = {
    default_weight = 0,
    weights = { A = 0, B = 1 },
    partner_probability = 0,
}

local control = require("FemmeEnhancement.rule_control")

rule_bridge.reset()
local events = {}
local provider_decisions = {}
rule_bridge.register_provider({
    decide = function(event, context, default)
        events[#events + 1] = {
            event = event,
            context = context,
            default = default,
        }
        return provider_decisions[event]
    end,
})

local function last_event(event_name)
    for index = #events, 1, -1 do
        if events[index].event == event_name then
            return events[index]
        end
    end
    return nil
end

assert_equal(control.install(), true, "rule control install")
local rules_path = config.assets.suggest_change_rules_class
local select_path = config.assets.select_random_fam_rule_fn
local gauge_check_path = "/Script/Bacchus.BCS_MainGameSubsystem:IsFamRuleGaugeFull"
local gauge_read_path = "/Script/Bacchus.BCS_MainGameSubsystem:GetFamRuleGauge"
local gauge_drink_path = "/Script/Bacchus.BCS_MainGameSubsystem:OnBartenderDrinkedForFamRuleGauge"
local gauge_check_hook = hooks[gauge_check_path]
local gauge_read_hook = hooks[gauge_read_path]
local gauge_drink_hook = hooks[gauge_drink_path]
local phase_hook = hooks[rules_path .. ":K2_ActivateAbility"]
local select_hook = hooks[select_path]
local pay_hook = hooks[config.assets.pay_fam_rule_change_cost_fn]
assert_equal(type(gauge_check_hook.pre), "function", "gauge-full check pre-hook registered")
assert_equal(type(gauge_read_hook.pre), "function", "gauge getter pre-hook registered")
assert_equal(type(gauge_drink_hook.pre), "function", "gauge drink handler hook registered")
assert_equal(type(phase_hook.pre), "function", "rule activation hook registered")
assert_equal(type(select_hook.post), "function", "rule picker hook registered")
assert_equal(type(pay_hook.pre), "function", "PayFamRuleChangeCost hook registered")
assert_equal(type(hooks[config.assets.fam_rule_change_cost_fn].post), "function", "rule change cost hook registered")
assert_equal(type(hooks[config.assets.coin_change_fam_rule_cost_fn].post), "function", "coin rule change cost hook registered")
assert_equal(hooks[rules_path .. ":Change"], nil, "Blueprint Change hook not used when payment hook is available")

-- The native gauge-full check runs inside SuggestChangeRules' body. Its
-- pre-hook must fill the gauge before the Blueprint body reads it.
current_turn = 1
main_game.CurrentTurn = current_turn
main_game.FamRuleGauge = 1
gauge_check_hook.pre({ get = function() return main_game end })
assert_equal(main_game.FamRuleGauge, 3, "force fills the rule gauge")
local force_event = last_event("rule_proposal.force")
assert_equal(force_event.context.goddess_ratio, 0.6, "force context exposes ratio")
assert_equal(force_event.context.force_program, true, "force program result")
assert_equal(force_event.default.force, true, "force default result")

-- The Blueprint activation hook runs after the ability body and must not
-- be relied upon for forcing.
main_game.FamRuleGauge = 1
phase_hook.pre({ get = function() return main_game end })
assert_equal(main_game.FamRuleGauge, 1, "activation post-hook does not fill gauge")

-- Standard selection picks A and clears a stale native partner.
main_game.LastSuggestedFamSkillPartner = asset_b
main_game.PendingNextFamSkillPartner = asset_b
select_hook.post({ get = function() return main_game end }, nil)
local standard_event = last_event("rule_pair.select")
assert_equal(standard_event.context.is_player_reroll, false, "normal selection flag")
assert_equal(main_game.LastSuggestedFamSkill, asset_a, "standard main rule A")
assert_equal(main_game.PendingNextFamSkill, asset_a, "standard pending main rule A")
assert_equal(main_game.LastSuggestedFamSkillPartner, nil, "normal selection clears partner")
assert_equal(main_game.PendingNextFamSkillPartner, nil, "normal selection clears pending partner")

-- Player Change switches to the independent reroll scheme (A=0, B=1).
pay_hook.pre()
select_hook.post({ get = function() return main_game end }, nil)
local reroll_event = last_event("rule_pair.select")
assert_equal(reroll_event.context.is_player_reroll, true, "player reroll flag")
assert_equal(reroll_event.context.previous_main_rule_id, "A", "reroll records previous main")
assert_equal(main_game.LastSuggestedFamSkill, asset_b, "reroll main rule B")

-- The marker is consumed by that pick; the next normal selection is standard.
select_hook.post({ get = function() return main_game end }, nil)
local after_reroll_event = last_event("rule_pair.select")
assert_equal(after_reroll_event.context.is_player_reroll, false, "reroll marker consumed")
assert_equal(main_game.LastSuggestedFamSkill, asset_a, "post-reroll normal rule A")

-- Provider override wins over the program default.
provider_decisions["rule_pair.select"] = {
    main_rule_id = "B",
    partner_rule_id = false,
}
select_hook.post({ get = function() return main_game end }, nil)
assert_equal(main_game.LastSuggestedFamSkill, asset_b, "provider selection override")
assert_equal(rule_bridge.get_last_plan().source, "provider", "provider decision source")
provider_decisions["rule_pair.select"] = nil

-- Runtime-created Backtrack has no level-table entry, so its native
-- rule-change cost falls back to 20. The cost hook raises that fallback to
-- the configured 100 while preserving native costs and free changes.
main_game.LastSuggestedFamSkill = { _valid = true, id = "DA_FamSkillItem_9001" }
assert_equal(
    hooks[config.assets.fam_rule_change_cost_fn].post(nil, { get = function() return 20 end }),
    100,
    "Backtrack rule-change cost is raised to 100"
)
assert_equal(
    hooks[config.assets.coin_change_fam_rule_cost_fn].post(nil, { get = function() return 20 end }),
    100,
    "Backtrack repeated-rule-change cost is raised to 100"
)
assert_equal(
    hooks[config.assets.fam_rule_change_cost_fn].post(nil, { get = function() return 0 end }),
    nil,
    "free change is left untouched"
)
main_game.LastSuggestedFamSkill = { _valid = true, id = "DA_FamSkillItem_0001" }
assert_equal(
    hooks[config.assets.fam_rule_change_cost_fn].post(nil, { get = function() return 100 end }),
    nil,
    "native rule-change costs are left untouched"
)
main_game.LastSuggestedFamSkill = asset_a

-- Turning off custom proposal forcing leaves the native gauge and rule
-- picker untouched, even if a provider or the default policy would force.
provider_decisions["rule_proposal.force"] = { force = true }
config.rules.force_enabled = false
current_turn = 4
main_game.CurrentTurn = current_turn
main_game.FamRuleGauge = 1
gauge_check_hook.pre({ get = function() return main_game end })
assert_equal(main_game.FamRuleGauge, 1, "force switch off leaves gauge untouched")
provider_decisions["rule_proposal.force"] = nil
config.rules.force_enabled = true

-- Turning off custom selection returns before touching native rule fields or
-- invoking the selection policy, including custom rules such as Backtrack.
main_game.LastSuggestedFamSkill = asset_a
main_game.PendingNextFamSkill = asset_a
config.rules.selection_enabled = false
select_hook.post({ get = function() return main_game end }, nil)
assert_equal(main_game.LastSuggestedFamSkill, asset_a, "selection switch off leaves native rule unchanged")
config.rules.selection_enabled = true

-- Below the ratio threshold the default force decision is false.
-- rule_policy.lua is user-editable; skip these default-policy assertions when
-- a local override intentionally forces every proposal.
config.rules.force_enabled = true
local default_policy_forces = rule_policy.should_force_proposal({ goddess_ratio = 0.0, goddess_max = 30 }) == true
config.rules.force_enabled = false
local force_switch_off = rule_policy.should_force_proposal({ goddess_ratio = 0.0, goddess_max = 30 })
config.rules.force_enabled = true
if not default_policy_forces then
    goddess_alcohol = 15
    current_turn = 2
    main_game.CurrentTurn = current_turn
    main_game.FamRuleGauge = 1
    provider_decisions["rule_proposal.force"] = nil
    gauge_check_hook.pre({ get = function() return main_game end })
    assert_equal(main_game.FamRuleGauge, 1, "below-threshold gauge untouched")
    force_event = last_event("rule_proposal.force")
    assert_equal(force_event.context.force_program, false, "below-threshold force program false")
    assert_equal(force_event.default.force, false, "below-threshold force default false")
end
assert_equal(force_switch_off, false, "rule force switch disables the default policy")

-- Explicit provider force override still works below the ratio threshold.
provider_decisions["rule_proposal.force"] = { force = true }
current_turn = 3
main_game.CurrentTurn = current_turn
main_game.FamRuleGauge = 1
gauge_drink_hook.pre({ get = function() return main_game end })
assert_equal(main_game.FamRuleGauge, 3, "provider force fills gauge")
assert_equal(rule_bridge.get_last_plan().source, "provider", "forced provider decision source")

-- Custom rules are excluded from the candidate set when custom selection is
-- disabled, even when force evaluation still builds the native context.
local custom_asset = { _valid = true, id = "CUSTOM_BACKTRACK" }
assert_equal(
    rule_framework.register_rule({
        id = "DA_FamSkillItem_9001",
        name = "Custom Backtrack",
        description = "",
        enabled = true,
        weight = 100,
        required_fam_alcohol_percent = 0,
        asset_factory = function()
            return custom_asset
        end,
    }),
    true,
    "custom rule registration for selection test"
)
local function candidate_ids(options)
    local ids = {}
    for _, candidate in ipairs((options and options.candidates) or {}) do
        ids[candidate.id] = true
    end
    return ids
end
config.rules.selection_enabled = false
local options_off = control.get_rule_proposal_options()
assert_equal(candidate_ids(options_off)["DA_FamSkillItem_9001"], nil, "custom rules excluded when selection is off")
config.rules.selection_enabled = true
local options_on = control.get_rule_proposal_options()
assert_equal(candidate_ids(options_on)["DA_FamSkillItem_9001"], true, "custom rules included when selection is on")

print("ok - rule control force, selection, reroll, and provider hooks")
print("passed 1 test")
