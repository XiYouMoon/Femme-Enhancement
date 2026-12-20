-- Offline tests for the pure-Lua observation and decision modules.
-- Run with Lua 5.4 from the repository root:
--   lua tests/test_decision.lua

local source = debug.getinfo(1, "S").source
local test_path = source:sub(1, 1) == "@" and source:sub(2) or source
local test_dir = test_path:match("^(.*)[/\\][^/\\]+$") or "."
package.path = test_dir .. "/../ue4ss_mod/FemmeEnhancement/Scripts/?.lua;" .. package.path

local observations = require("FemmeEnhancement.observations")
local decision = require("FemmeEnhancement.decision")
local policy = require("FemmeEnhancement.config.policy")
local config = require("FemmeEnhancement.config.settings")
local interactions = require("FemmeEnhancement.interactions")
local first_use = require("FemmeEnhancement.first_use")

if type(policy.set_gate_random) == "function" then
    policy.set_gate_random(function() return 0.99 end)
end

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", message, tostring(expected), tostring(actual)), 2)
    end
end

local function assert_true(value, message)
    if not value then
        error(message or "assertion failed", 2)
    end
end

local function policy_gate_forced_on()
    -- policy.lua is user-editable. A local override may intentionally make the
    -- gate always return true while debugging; default-policy assertions should
    -- not overwrite that customization.
    local allowed = policy.allow_3rdeye({})
    policy.reset_3rdeye_gate()
    return allowed == true
end

local function make_public()
    return {
        goddess = { alcohol = 10, max = 30, busted = false },
        player = { alcohol = 12, max = 30, busted = false },
        rules = { active_ids = {}, gauge = 1, gauge_max = 3 },
        coins = 100,
        lives = 3,
        max_lives = 3,
        round = 1,
        turn = 2,
    }
end

local function make_candidates()
    return {
        {
            index = 0,
            position = "left",
            player_sees = true,
            player_card_count = 2,
            drink_id = "DA_Drink_0001",
            base_abv = 5,
            default_abv = 5,
            multiplier = 2.0,
            effective_abv = 10,
            is_special = false,
            tp = 0,
            glass = "UObject:left",
        },
        {
            index = 1,
            position = "center",
            player_sees = false,
            player_card_count = 0,
            drink_id = "DA_Drink_0002",
            base_abv = 9,
            default_abv = 9,
            multiplier = 1.0,
            effective_abv = 9,
            is_special = true,
            tp = 2,
            glass = "UObject:center",
        },
    }
end

local function make_multiset()
    return {
        { drink_id = "DA_Drink_0001", base_abv = 5 },
        { drink_id = "DA_Drink_0002", base_abv = 9 },
    }
end

local function test_blind_observation_hides_contents()
    local obs = observations.build_blind(make_candidates(), make_multiset(), make_public())
    assert_equal(obs.mode, "blind", "blind mode")
    assert_equal(#obs.options, 2, "blind option count")
    assert_equal(#obs.table_multiset, 2, "blind multiset count")
    for _, option in ipairs(obs.options) do
        assert_equal(option.index ~= nil, true, "option index exists")
        assert_true(option.position ~= nil, "option position exists")
        assert_equal(option.player_sees ~= nil, true, "player_sees exists")
        -- This tests the whitelist directly, including a glass the player can see.
        assert_equal(option.drink_id, nil, "blind option drink_id must be hidden")
        assert_equal(option.base_abv, nil, "blind option base_abv must be hidden")
        assert_equal(option.default_abv, nil, "blind option default_abv must be hidden")
        assert_equal(option.effective_abv, nil, "blind option effective_abv must be hidden")
        assert_equal(option.multiplier, nil, "blind option multiplier must be hidden")
        assert_equal(option.glass, nil, "blind option UObject must be hidden")
    end
    assert_equal(obs.options[1].player_sees, true, "player_sees is preserved")
    assert_equal(obs.options[1].player_card_count, 2, "blind option card count is preserved")
    assert_equal(obs.goddess.max, 30, "public state is copied")
end

local function test_3rdeye_observation_exposes_current_contents()
    local obs = observations.build_3rdeye(make_candidates(), make_multiset(), make_public())
    assert_equal(obs.mode, "3rdeye", "3rdeye mode")
    assert_equal(obs.options[1].drink_id, "DA_Drink_0001", "3rdeye drink id")
    assert_equal(obs.options[1].effective_abv, 10, "3rdeye effective abv")
    assert_equal(obs.options[1].default_abv, 5, "3rdeye default abv")
    assert_equal(obs.options[1].player_card_count, 2, "3rdeye option card count is preserved")
    assert_equal(obs.options[2].is_special, true, "3rdeye special flag")
    assert_equal(obs.options[2].glass, nil, "UObject still hidden")
end

local function test_forced_skips_policy()
    local calls = 0
    local stub = {
        allow_3rdeye = function() calls = calls + 1; return true end,
        choose_with_3rdeye = function() calls = calls + 1; return 0 end,
        choose_blind = function() calls = calls + 1; return 0 end,
    }
    local index, reason = decision.choose({
        forced = true,
        candidates = make_candidates(),
        table_multiset = make_multiset(),
        public = make_public(),
    }, stub)
    assert_equal(index, nil, "forced returns no index")
    assert_equal(reason, "forced", "forced reason")
    assert_equal(calls, 0, "forced does not call policy")
end

local function test_decision_tree_calls_blind_or_3rdeye()
    local calls = { allow = 0, the_3rd_eye = 0, blind = 0 }
    local allow = false
    local stub = {
        allow_3rdeye = function(gate_obs)
            calls.allow = calls.allow + 1
            assert_equal(gate_obs.mode, "blind", "3rdeye gate sees blind observation")
            assert_equal(gate_obs.options[1].drink_id, nil, "3rdeye gate cannot see contents")
            return allow
        end,
        choose_with_3rdeye = function(obs)
            calls.the_3rd_eye = calls.the_3rd_eye + 1
            assert_equal(obs.options[2].drink_id, "DA_Drink_0002", "3rdeye chooser sees contents")
            return 1
        end,
        choose_blind = function(obs)
            calls.blind = calls.blind + 1
            assert_equal(obs.options[2].drink_id, nil, "blind chooser cannot see contents")
            return 0
        end,
    }

    local index, mode = decision.choose({
        forced = false,
        candidates = make_candidates(),
        table_multiset = make_multiset(),
        public = make_public(),
    }, stub)
    assert_equal(index, 0, "blind result")
    assert_equal(mode, "blind", "blind mode")
    assert_equal(calls.blind, 1, "blind chooser called")
    assert_equal(calls.the_3rd_eye, 0, "3rdeye chooser not called")

    allow = true
    index, mode = decision.choose({
        forced = false,
        candidates = make_candidates(),
        table_multiset = make_multiset(),
        public = make_public(),
    }, stub)
    assert_equal(index, 1, "3rdeye result")
    assert_equal(mode, "3rdeye", "3rdeye mode")
    assert_equal(calls.the_3rd_eye, 1, "3rdeye chooser called")
    assert_equal(calls.blind, 1, "blind chooser remains at one call")
end

local function test_early_3rdeye_gate_evaluation()
    local calls = 0
    local stub = {
        allow_3rdeye = function(blind_obs)
            calls = calls + 1
            assert_equal(blind_obs.mode, "blind", "early gate sees blind observation")
            assert_equal(blind_obs.options[1].drink_id, nil, "early gate cannot see contents")
            return true
        end,
    }
    local allowed, reason = decision.evaluate_the_3rd_eye({
        candidates = make_candidates(),
        table_multiset = make_multiset(),
        public = make_public(),
    }, stub)
    assert_equal(allowed, true, "early gate returns allowed")
    assert_equal(reason, nil, "early gate succeeds without error")
    assert_equal(calls, 1, "early gate calls policy once")
end

local function test_invalid_choice_is_rejected()
    local stub = {
        allow_3rdeye = function() return false end,
        choose_blind = function() return 99 end,
        choose_with_3rdeye = function() return 98 end,
    }
    local index, reason = decision.choose({
        forced = false,
        candidates = make_candidates(),
        table_multiset = make_multiset(),
        public = make_public(),
    }, stub)
    assert_equal(index, nil, "invalid index rejected")
    assert_equal(reason, "invalid_choice", "invalid index reason")
end

local function test_gate_error_is_rejected()
    local stub = {
        allow_3rdeye = function() error("gate failed") end,
        choose_blind = function() return 0 end,
        choose_with_3rdeye = function() return 0 end,
    }
    local index, reason = decision.choose({
        forced = false,
        candidates = make_candidates(),
        table_multiset = make_multiset(),
        public = make_public(),
    }, stub)
    assert_equal(index, nil, "gate failure returns no choice")
    assert_true(reason:find("allow_3rdeye_error", 1, true) ~= nil, "gate error reason")
end

local function test_default_3rdeye_policy_prefers_safe_lowest_abv()
    local obs = {
        goddess = { alcohol = 20, max = 25 },
        options = {
            { index = 0, effective_abv = 10 },
            { index = 1, effective_abv = 4 },
            { index = 2, effective_abv = 9 },
        },
    }
    policy.set_random(function() return 0 end)
    assert_equal(policy.choose_with_3rdeye(obs), 1, "4 ABV safe glass is preferred over 9 and 10")
    obs.goddess.alcohol = 24
    assert_equal(policy.choose_with_3rdeye(obs), 1, "when all glasses bust, choose the lowest projected glass")
end

local function test_default_3rdeye_policy_tie_is_deterministic()
    local obs = {
        goddess = { alcohol = 0, max = 30 },
        options = {
            { index = 0, effective_abv = 5 },
            { index = 1, effective_abv = 5 },
        },
    }
    policy.set_random(function() return 0 end)
    assert_equal(policy.choose_with_3rdeye(obs), 0, "tie broken by canonical index")
end

local function test_default_policy_is_blind_safe()
    policy.reset_3rdeye_gate()
    if not policy_gate_forced_on() then
        assert_equal(policy.allow_3rdeye({}), false, "default 3rdeye gate is off")
        policy.reset_3rdeye_gate()
    end
    local obs = {
        goddess = { alcohol = 10, max = 30 },
        options = {
            { index = 0, position = "left", player_sees = true },
            { index = 1, position = "right", player_sees = false },
        },
    }
    policy.set_random(function() return 0 end)
    assert_equal(policy.choose_blind(obs), 0, "default blind policy picks first option")
end

local function test_weighted_blind_policy_uses_interactions_when_low()
    local obs = {
        goddess = { alcohol = 5, max = 30 },
        options = {
            { index = 0, player_card_count = 0 },
            { index = 1, player_card_count = 3 },
            { index = 2, player_card_count = 1 },
        },
    }
    local counts = {}
    for i = 1, 400 do
        policy.set_random(function() return (i - 0.5) / 400 end)
        local index = policy.choose_blind(obs)
        counts[index] = (counts[index] or 0) + 1
    end
    assert_true(counts[1] > counts[0], "low alcohol blind strategy favors the most interacted glass")
    assert_true(counts[1] > counts[2], "blind interaction weight is ordered by player_card_count")
    local low0 = policy._test.blind_count_weight(0, true)
    local low1 = policy._test.blind_count_weight(1, true)
    assert_true(math.abs(low0 - low1) / math.max(low0, low1) < 0.25, "low alcohol counts 0 and 1 are close")
    assert_true(policy._test.blind_count_weight(2, true) > low1, "low alcohol count 2 outweighs count 1")
end

local function test_blind_policy_reverses_interaction_preference_when_not_low()
    local obs = {
        goddess = { alcohol = 29, max = 30 },
        options = {
            { index = 0, player_card_count = 0 },
            { index = 1, player_card_count = 1 },
            { index = 2, player_card_count = 3 },
        },
    }
    local counts = {}
    for i = 1, 400 do
        policy.set_random(function() return (i - 0.5) / 400 end)
        local index = policy.choose_blind(obs)
        counts[index] = (counts[index] or 0) + 1
    end
    assert_true(counts[0] > counts[2], "non-low blind strategy favors less modified glasses")
    assert_true(counts[1] > counts[2], "non-low blind strategy favors count 1 over count 3")
    local w0 = policy._test.blind_count_weight(0, false)
    local w1 = policy._test.blind_count_weight(1, false)
    local w2 = policy._test.blind_count_weight(2, false)
    assert_true(math.abs(w0 - w1) / math.max(w0, w1) < 0.25, "non-low counts 0 and 1 are close")
    assert_true(w1 > w2, "non-low weight drops from count 1 to count 2")
end

local function test_weighted_3rdeye_policy_prefers_five_when_safe()
    local obs = {
        goddess = { alcohol = 0, max = 30 },
        options = {
            { index = 0, effective_abv = 1 },
            { index = 1, effective_abv = 5 },
            { index = 2, effective_abv = 9 },
        },
    }
    local picks = {}
    for i = 1, 400 do
        policy.set_random(function() return (i - 0.5) / 400 end)
        local index = policy.choose_with_3rdeye(obs)
        picks[index] = (picks[index] or 0) + 1
    end
    assert_true(picks[1] > picks[0], "3rdeye 5 ABV has higher weight than 1 ABV")
    assert_true(picks[1] > picks[2], "3rdeye 5 ABV has higher weight than 9 ABV")
end

local function test_3rdeye_bust_projection_uses_active_rule_multiplier()
    local obs = {
        goddess = { alcohol = 24, max = 30 },
        rules = { active_ids = { "DA_FamSkillItem_0001" } },
        options = {
            { index = 0, effective_abv = 7, default_abv = 7 },
            { index = 1, effective_abv = 2, default_abv = 2 },
            { index = 2, effective_abv = 9, default_abv = 9 },
        },
    }
    policy.set_random(function() return 0 end)
    -- 7 and 9 are projected above the limit under Double; only 2 remains safe.
    assert_equal(policy.choose_with_3rdeye(obs), 1, "rule-scaled bust projection excludes unsafe glasses")
end

local function test_3rdeye_rule_multiplier_is_not_applied_twice()
    local obs = { rules = { active_ids = { "DA_FamSkillItem_0001" } } }
    assert_equal(policy._test.drink_multiplier(obs), 2, "Double rule multiplier")
    assert_equal(
        policy._test.drink_multiplier({ rules = { active_ids = { "DA_FamSkillItem_0002" } } }),
        3,
        "Triple rule multiplier"
    )
    assert_equal(
        policy._test.drink_multiplier({ rules = { active_ids = {
            "DA_FamSkillItem_0001",
            "DA_FamSkillItem_0002",
        } } }),
        5,
        "Double plus Triple combination multiplier"
    )
    assert_equal(
        policy._test.rule_scaled_abv(obs, { effective_abv = 10, base_abv = 10, default_abv = 5 }),
        10,
        "already-scaled live drink is not doubled"
    )
    assert_equal(
        policy._test.rule_scaled_abv(obs, { effective_abv = 5, base_abv = 5, default_abv = 5 }),
        10,
        "unscaled live drink receives the active rule multiplier"
    )
end

local function test_3rdeye_inverted_rule_prefers_high_abv()
    policy.set_random(function() return 0.9 end)
    local obs = {
        goddess = { alcohol = 10, max = 30 },
        rules = { active_ids = { "DA_FamSkillItem_0013" } },
        options = {
            { index = 0, effective_abv = 2 },
            { index = 1, effective_abv = 9 },
        },
    }
    assert_equal(policy.choose_with_3rdeye(obs), 1, "Demon's Decree prefers the higher ABV glass")
end

local function test_allow_3rdeye_uses_public_ratios_and_config_limit()
    if policy_gate_forced_on() then
        return
    end
    local old_ratio = config.limit.the_3rd_eye_drunk_ratio_limit
    local old_time = config.limit.the_3rd_eye_time_limit
    local old_restrict = config.limit.the_3rd_eye_restrict
    config.limit.the_3rd_eye_drunk_ratio_limit = 0.5
    config.limit.the_3rd_eye_time_limit = 999
    config.limit.the_3rd_eye_restrict = 0
    local had_gate_random = type(policy.set_gate_random) == "function"
    if had_gate_random then
        policy.set_gate_random(function() return 0.99 end)
    end
    local turn = 0
    local function gate(goddess_alcohol, player_alcohol)
        turn = turn + 1
        return policy.allow_3rdeye({
            rules = { active_ids = {} },
            turn = turn,
            round = 1,
            goddess = { alcohol = goddess_alcohol, max = 30 },
            player = { alcohol = player_alcohol, max = 30 },
        })
    end
    policy.reset_3rdeye_gate()
    assert_equal(gate(5, 10), false, "below both player ratio and configured limit")
    assert_equal(gate(10, 5), true, "goddess ratio above player ratio")
    assert_equal(gate(15, 30), true, "goddess ratio reaches configured limit while below player ratio")
    config.limit.the_3rd_eye_drunk_ratio_limit = 0.2
    assert_equal(gate(6, 10), true, "configured limit is read from config.lua")
    config.limit.the_3rd_eye_drunk_ratio_limit = old_ratio
    config.limit.the_3rd_eye_time_limit = old_time
    config.limit.the_3rd_eye_restrict = old_restrict
    if had_gate_random then
        policy.set_gate_random(function() return 0.99 end)
    end
    policy.reset_3rdeye_gate()
end

local function test_allow_3rdeye_checks_for_actual_active_rules()
    if policy_gate_forced_on() then
        return
    end
    local old_time = config.limit.the_3rd_eye_time_limit
    local old_restrict = config.limit.the_3rd_eye_restrict
    config.limit.the_3rd_eye_time_limit = 999
    config.limit.the_3rd_eye_restrict = 0
    local had_gate_random = type(policy.set_gate_random) == "function"
    if had_gate_random then
        policy.set_gate_random(function() return 0.99 end)
    end
    policy.reset_3rdeye_gate()
    assert_equal(policy.allow_3rdeye({
        rules = { active_ids = {} },
        turn = 1,
        round = 1,
        goddess = { alcohol = 0, max = 30 },
        player = { alcohol = 30, max = 30 },
    }), false, "empty active rule list is not an active rule")
    assert_equal(policy.allow_3rdeye({
        rules = { active_ids = { "DA_FamSkillItem_0009" } },
        turn = 2,
        round = 1,
        goddess = { alcohol = 0, max = 30 },
        player = { alcohol = 30, max = 30 },
    }), true, "active rule enables 3rdeye")
    config.limit.the_3rd_eye_time_limit = old_time
    config.limit.the_3rd_eye_restrict = old_restrict
    if had_gate_random then
        policy.set_gate_random(function() return 0.99 end)
    end
    policy.reset_3rdeye_gate()
end

local function test_allow_3rdeye_respects_consecutive_restriction()
    if policy_gate_forced_on() then
        return
    end
    local old_time = config.limit.the_3rd_eye_time_limit
    local old_restrict = config.limit.the_3rd_eye_restrict
    config.limit.the_3rd_eye_time_limit = 999
    local had_gate_random = type(policy.set_gate_random) == "function"
    if had_gate_random then
        policy.set_gate_random(function() return 0.99 end)
    end
    policy.reset_3rdeye_gate()

    local function gate(turn)
        return policy.allow_3rdeye({
            rules = { active_ids = { "DA_FamSkillItem_0009" } },
            turn = turn,
            round = 1,
            goddess = { alcohol = 0, max = 30 },
            player = { alcohol = 0, max = 30 },
        })
    end

    -- A run of 2 consecutive enabled turns is forbidden: at most 1 in a row.
    config.limit.the_3rd_eye_restrict = 2
    assert_equal(gate(1), true, "first 3rdeye turn")
    assert_equal(gate(2), false, "second consecutive 3rdeye turn blocked")
    assert_equal(gate(2), false, "same turn is cached and does not consume the streak")
    assert_equal(gate(3), true, "blocked turn resets the streak")
    assert_equal(gate(5), true, "skipped game turns break the streak")
    assert_equal(gate(6), false, "run restarts after a skipped turn")

    -- A run of 3 is forbidden: at most 2 in a row.
    config.limit.the_3rd_eye_restrict = 3
    policy.reset_3rdeye_gate()
    assert_equal(gate(10), true, "run of 3, first turn")
    assert_equal(gate(11), true, "run of 3, second turn")
    assert_equal(gate(12), false, "run of 3, third turn blocked")
    assert_equal(gate(13), true, "run of 3 restarts")

    config.limit.the_3rd_eye_restrict = 0
    policy.reset_3rdeye_gate()
    assert_equal(gate(20), true, "restriction disabled, first turn")
    assert_equal(gate(21), true, "restriction disabled, second turn")
    assert_equal(gate(22), true, "restriction disabled, third turn")

    config.limit.the_3rd_eye_time_limit = old_time
    config.limit.the_3rd_eye_restrict = old_restrict
    if had_gate_random then
        policy.set_gate_random(function() return 0.99 end)
    end
    policy.reset_3rdeye_gate()
end

local function test_3rdeye_random_reversal_preserves_hard_limit()
    if type(policy.set_gate_random) ~= "function" then
        return
    end
    local old_time = config.limit.the_3rd_eye_time_limit
    local old_restrict = config.limit.the_3rd_eye_restrict
    config.limit.the_3rd_eye_time_limit = 999
    config.limit.the_3rd_eye_restrict = 2
    policy.reset_3rdeye_gate()
    local function gate(turn, active)
        return policy.allow_3rdeye({
            rules = { active_ids = active and { "DA_FamSkillItem_0009" } or {} },
            turn = turn,
            round = 1,
            goddess = { alcohol = 0, max = 30 },
            player = { alcohol = 30, max = 30 },
        })
    end

    policy.set_gate_random(function() return 0.0 end)
    assert_equal(gate(1, false), true, "20% reversal can enable a base-denied turn")
    policy.set_gate_random(function() return 0.99 end)
    assert_equal(gate(1, false), true, "same turn returns the cached reversal result")
    assert_equal(gate(2, false), false, "reversed enable still counts toward the hard limit")
    policy.reset_3rdeye_gate()
    policy.set_gate_random(function() return 0.0 end)
    assert_equal(gate(3, true), false, "20% reversal can suppress a base-allowed turn")
    policy.set_gate_random(function() return 0.99 end)
    assert_equal(gate(4, true), true, "a suppressed turn does not consume the streak")
    assert_equal(gate(4, true), true, "same turn cached")
    assert_equal(gate(5, true), false, "hard limit still blocks the consecutive turn")
    policy.set_gate_random(function() return 0.0 end)
    assert_equal(gate(6, true), false, "a new streak can still be reversed off")
    policy.set_gate_random(function() return 0.99 end)
    config.limit.the_3rd_eye_time_limit = old_time
    config.limit.the_3rd_eye_restrict = old_restrict
    policy.reset_3rdeye_gate()
end

local function test_policy_can_check_specific_active_rule()
    if policy.is_rule_active({}, "__probe_rule__") then
        return
    end
    local obs = {
        rules = {
            active_ids = { "DA_FamSkillItem_0009", "DA_FamSkillItem_0013" },
        },
    }
    assert_equal(policy.is_rule_active(obs, "DA_FamSkillItem_0013"), true, "specific active rule found")
    assert_equal(policy.is_rule_active(obs, "DA_FamSkillItem_0001"), false, "inactive rule not found")
    assert_equal(policy.is_rule_active({}, "DA_FamSkillItem_0013"), false, "missing rule list is safe")
end

local function fake_glass(address)
    local glass = {}
    function glass:IsValid()
        return true
    end
    function glass:GetAddress()
        return address
    end
    return glass
end

local function test_player_card_interaction_tracker()
    local tracker = interactions.new()
    local glass_a = fake_glass(101)
    local glass_b = fake_glass(102)

    tracker:increment(glass_a)
    assert_equal(tracker:get(glass_a), 1, "modification increments once")
    assert_equal(tracker:get(glass_b), 0, "other glass untouched")

    -- Opening outside Check must not count as an observation.
    tracker:on_glass_opened(glass_b)
    assert_equal(tracker:get(glass_b), 0, "open outside Check ignored")

    tracker:begin_check()
    tracker:on_glass_opened(glass_a)
    tracker:on_glass_opened(glass_b)
    tracker:on_glass_opened(glass_b) -- duplicate reveal in one Check
    tracker:end_check()
    assert_equal(tracker:get(glass_a), 2, "check adds to existing count")
    assert_equal(tracker:get(glass_b), 1, "one Check counts each revealed glass once")

    tracker:reset()
    assert_equal(tracker:get(glass_a), 0, "reset clears new-round counts")
    assert_equal(tracker:get(glass_b), 0, "reset clears all counters")
end

local function test_first_use_seen_marker()
    if type(io.open) == "function" then
        local path = os.tmpname()
        os.remove(path)
        first_use.clear(path)
        assert_equal(first_use.has_seen(path), false, "new save has not seen the intro")
        assert_equal(first_use.mark_seen(path), true, "marker can be written")
        assert_equal(first_use.has_seen(path), true, "marker persists")
        first_use.clear(path)
        assert_equal(first_use.has_seen(path), false, "clear removes the marker")
        os.remove(path)
        return
    end

    -- Fengari's browser-style stdlib has no file API. Exercise the same module
    -- against a tiny in-memory filesystem instead.
    local files = {}
    local real_open = io.open
    local real_remove = os.remove
    io.open = function(path, mode)
        if mode == "rb" then
            if files[path] then
                return { close = function() end }
            end
            return nil
        end
        if mode == "wb" then
            files[path] = true
            return { write = function() end, close = function() end }
        end
        return nil
    end
    os.remove = function(path)
        files[path] = nil
    end

    local path = "mock_first_use.flag"
    first_use.clear(path)
    assert_equal(first_use.has_seen(path), false, "mock new save has not seen the intro")
    assert_equal(first_use.mark_seen(path), true, "mock marker can be written")
    assert_equal(first_use.has_seen(path), true, "mock marker persists")
    first_use.clear(path)
    assert_equal(first_use.has_seen(path), false, "mock clear removes the marker")
    io.open = real_open
    os.remove = real_remove
end

local function test_native_dialogue_show_does_not_hide()
local U = require("FemmeEnhancement.ue_util")
    local calls = {}
    local fake_sub = {
        ChangeCurrentDialogueText = function() end,
        SetDialogueVisible = function() end,
    }
    local saved = {
        find_first = U.find_first,
        is_valid = U.is_valid,
        call = U.call,
        make_ftext = U.make_ftext,
    }
    U.find_first = function()
        return fake_sub
    end
    U.is_valid = function(obj)
        return obj == fake_sub
    end
    U.call = function(_obj, method, ...)
        calls[#calls + 1] = { method = method, args = table.pack(...) }
        return true, nil
    end
    U.make_ftext = function(text)
        return text
    end

package.loaded["FemmeEnhancement.native_dialogue"] = nil
local native_dialogue = require("FemmeEnhancement.native_dialogue")
    local shown = native_dialogue.show("hello", 0.2)
    assert_equal(shown, true, "native dialogue show succeeds")
    assert_equal(calls[1].method, "SetDialogueVisible", "show requests dialogue visibility")
    assert_equal(calls[1].args[1], true, "show never hides the dialogue")
    assert_equal(calls[2].method, "ChangeCurrentDialogueText", "show changes dialogue text")
    for _, call in ipairs(calls) do
        assert_true(
            not (call.method == "SetDialogueVisible" and call.args[1] == false),
            "show must never hide the dialogue"
        )
    end

    calls = {}
    native_dialogue.clear_text()
    assert_equal(calls[1].method, "ChangeCurrentDialogueText", "clear_text only changes dialogue text")
    assert_equal(calls[1].args[1], " ", "clear_text uses a blank line")
    for _, call in ipairs(calls) do
        assert_true(
            not (call.method == "SetDialogueVisible" and call.args[1] == false),
            "clear_text must never hide the dialogue"
        )
    end

    U.find_first = saved.find_first
    U.is_valid = saved.is_valid
    U.call = saved.call
    U.make_ftext = saved.make_ftext
package.loaded["FemmeEnhancement.native_dialogue"] = nil
end

local function test_native_dialogue_voice_state()
    local U = require("FemmeEnhancement.ue_util")
    local voice = {
        playing = true,
        IsPlaying = function(self) return self.playing end,
    }
    local subsystem = { CurrentDialogueVoice = voice }
    local saved = {
        find_first = U.find_first,
        is_valid = U.is_valid,
        get = U.get,
        call = U.call,
    }
    U.find_first = function(class_name)
        if class_name == "BCS_DialogueSubsystem" then
            return subsystem
        end
        return nil
    end
    U.is_valid = function(obj)
        return obj == subsystem or obj == voice
    end
    U.get = function(obj, key, default)
        if obj[key] ~= nil then
            return obj[key]
        end
        return default
    end
    U.call = function(obj, method, ...)
        if obj[method] == nil then
            return false, nil
        end
        local ok, result = pcall(obj[method], obj, ...)
        return ok, result
    end

package.loaded["FemmeEnhancement.native_dialogue"] = nil
    local native_dialogue = require("FemmeEnhancement.native_dialogue")
    local playing, component = native_dialogue.voice_playing()
    assert_equal(playing, true, "native dialogue voice detects active playback")
    assert_equal(component, voice, "native dialogue voice returns its component")

    voice.playing = false
    playing, component = native_dialogue.voice_playing()
    assert_equal(playing, false, "native dialogue voice reports completion")
    assert_equal(component, voice, "completed voice component remains identifiable")

    subsystem.CurrentDialogueVoice = nil
    playing, component = native_dialogue.voice_playing()
    assert_equal(playing, false, "missing native dialogue voice is not playing")
    assert_equal(component, nil, "missing native dialogue voice has no component")

    U.find_first = saved.find_first
    U.is_valid = saved.is_valid
    U.get = saved.get
    U.call = saved.call
package.loaded["FemmeEnhancement.native_dialogue"] = nil
end

local function test_native_talk_waits_for_voice_finish()
    local saved_execute = rawget(_G, "ExecuteInGameThreadWithDelay")
    local saved_loop = rawget(_G, "LoopInGameThreadWithDelay")
    local saved_autostart = rawget(_G, "FEMMEENHANCEMENT_NO_AUTOSTART")
    _G.FEMMEENHANCEMENT_NO_AUTOSTART = true
    local scheduled = {}
    _G.ExecuteInGameThreadWithDelay = function(delay_ms, callback)
        scheduled[#scheduled + 1] = { delay_ms = delay_ms, callback = callback }
        return #scheduled
    end
    _G.LoopInGameThreadWithDelay = function()
        error("voice wait must use one-shot timers")
    end
package.loaded["main"] = nil
    local main = require("main")
    local test = main._test
    assert_true(type(test.wait_for_native_talk_voice) == "function", "voice wait helper is exposed")

    local calls = 0
    local playing = false
    local voice = { playing = playing, IsPlaying = function(self) return self.playing end }
    local native_dialogue = require("FemmeEnhancement.native_dialogue")
    local saved_voice_playing = native_dialogue.voice_playing
    native_dialogue.voice_playing = function()
        voice.playing = playing
        return playing, voice
    end
    local old_cfg = config.ui.the_3rd_eye_intro
    config.ui.the_3rd_eye_intro = {
        enabled = true,
        pause_seconds = 1,
        wait_for_native_talk = true,
        native_talk_delay_seconds = 4.0,
        native_voice_timeout_seconds = 2.0,
    }
    test.intro_state.generation = 7
    test.wait_for_native_talk_voice(7, function() calls = calls + 1 end)
    assert_equal(calls, 0, "no-voice fallback waits before display")
    assert_equal(#scheduled, 1, "fallback schedules a poll tick")
    assert_equal(scheduled[1].delay_ms, 100, "poll tick uses 100ms")
    playing = true
    scheduled[1].callback()
    assert_equal(calls, 0, "detected voice blocks display")
    playing = false
    scheduled[2].callback()
    assert_equal(calls, 1, "voice completion starts display")

    config.ui.the_3rd_eye_intro = old_cfg
    native_dialogue.voice_playing = saved_voice_playing
    _G.ExecuteInGameThreadWithDelay = saved_execute
    _G.LoopInGameThreadWithDelay = saved_loop
    _G.FEMMEENHANCEMENT_NO_AUTOSTART = saved_autostart
package.loaded["main"] = nil
end

local function test_timers_after_uses_one_shot_api()
    local saved_execute = rawget(_G, "ExecuteInGameThreadWithDelay")
    local saved_loop = rawget(_G, "LoopInGameThreadWithDelay")
package.loaded["FemmeEnhancement.timers"] = nil
local timers = require("FemmeEnhancement.timers")
    local calls = {}
    _G.ExecuteInGameThreadWithDelay = function(delay_ms, callback)
        calls[#calls + 1] = { delay_ms = delay_ms, callback = callback }
        return 4242
    end
    _G.LoopInGameThreadWithDelay = function()
        error("timers.after must use the one-shot API when available")
    end

    local invoked = false
    local handle = timers.after(250.4, function()
        invoked = true
    end)
    assert_equal(handle, 4242, "one-shot handle is returned")
    assert_equal(#calls, 1, "one matching action is scheduled")
    assert_equal(calls[1].delay_ms, 250, "delay is rounded to integer milliseconds")
    calls[1].callback()
    assert_equal(invoked, true, "one-shot callback runs")

    _G.ExecuteInGameThreadWithDelay = saved_execute
    _G.LoopInGameThreadWithDelay = saved_loop
package.loaded["FemmeEnhancement.timers"] = nil
end

local function test_timers_after_fallback_runs_once()
    local saved_execute = rawget(_G, "ExecuteInGameThreadWithDelay")
    local saved_loop = rawget(_G, "LoopInGameThreadWithDelay")
package.loaded["FemmeEnhancement.timers"] = nil
local timers = require("FemmeEnhancement.timers")
    local loop_callbacks = {}
    _G.ExecuteInGameThreadWithDelay = nil
    _G.LoopInGameThreadWithDelay = function(_, callback)
        loop_callbacks[#loop_callbacks + 1] = callback
        return 99
    end

    local fired = 0
    timers.after(10, function()
        fired = fired + 1
    end)
    loop_callbacks[1]()
    loop_callbacks[1]()
    assert_equal(fired, 1, "fallback loop callback still runs only once")

    _G.ExecuteInGameThreadWithDelay = saved_execute
    _G.LoopInGameThreadWithDelay = saved_loop
package.loaded["FemmeEnhancement.timers"] = nil
end

local tests = {
    { "blind observation hides all contents", test_blind_observation_hides_contents },
    { "3rdeye observation exposes current contents", test_3rdeye_observation_exposes_current_contents },
    { "forced choice skips policy", test_forced_skips_policy },
    { "decision tree selects blind or 3rdeye path", test_decision_tree_calls_blind_or_3rdeye },
    { "early 3rdeye gate evaluation uses blind observation", test_early_3rdeye_gate_evaluation },
    { "invalid choice is rejected", test_invalid_choice_is_rejected },
    { "3rdeye gate failure is rejected", test_gate_error_is_rejected },
    { "default 3rdeye policy avoids bust and chooses the least harmful fallback", test_default_3rdeye_policy_prefers_safe_lowest_abv },
    { "default 3rdeye policy tie-break is deterministic", test_default_3rdeye_policy_tie_is_deterministic },
    { "default policy is blind and deterministic", test_default_policy_is_blind_safe },
    { "weighted blind policy uses per-glass interactions at low alcohol", test_weighted_blind_policy_uses_interactions_when_low },
    { "blind policy reverses interaction preference above the low band", test_blind_policy_reverses_interaction_preference_when_not_low },
    { "weighted 3rdeye policy makes 5 ABV the preferred safe glass", test_weighted_3rdeye_policy_prefers_five_when_safe },
    { "3rdeye bust projection accounts for Double/Triple rules", test_3rdeye_bust_projection_uses_active_rule_multiplier },
    { "3rdeye rule multiplier is not applied twice", test_3rdeye_rule_multiplier_is_not_applied_twice },
    { "3rdeye inverted rule prefers high ABV", test_3rdeye_inverted_rule_prefers_high_abv },
    { "3rdeye gate reads ratios and config limit", test_allow_3rdeye_uses_public_ratios_and_config_limit },
    { "3rdeye gate checks for actual active rules", test_allow_3rdeye_checks_for_actual_active_rules },
    { "3rdeye respects the consecutive-turn restriction", test_allow_3rdeye_respects_consecutive_restriction },
    { "3rdeye random reversal preserves the consecutive-turn hard limit", test_3rdeye_random_reversal_preserves_hard_limit },
    { "policy can check one specific active rule", test_policy_can_check_specific_active_rule },
    { "player card interaction tracker counts and resets", test_player_card_interaction_tracker },
    { "first-use introduction marker persists and clears", test_first_use_seen_marker },
    { "native dialogue show and clear never hide via SetDialogueVisible(false)", test_native_dialogue_show_does_not_hide },
    { "native dialogue voice state reports playing and completion", test_native_dialogue_voice_state },
    { "native talk wait follows voice completion", test_native_talk_waits_for_voice_finish },
    { "timers.after uses ExecuteInGameThreadWithDelay for one-shot delays", test_timers_after_uses_one_shot_api },
    { "timers.after fallback fires only once", test_timers_after_fallback_runs_once },
}

for _, entry in ipairs(tests) do
    entry[2]()
    print("ok - " .. entry[1])
end

print(string.format("passed %d tests", #tests))
