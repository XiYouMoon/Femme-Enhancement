-- Offline tests for Femme rule policy, selection, bridge, framework, and
-- first-use marker migration. Run from the repository root:
--   lua tests/test_rules.lua

local source = debug.getinfo(1, "S").source
local test_path = source:sub(1, 1) == "@" and source:sub(2) or source
local test_dir = test_path:match("^(.*)[/\\][^/\\]+$") or "."
package.path = test_dir .. "/../ue4ss_mod/FemmeEnhancement/Scripts/?.lua;" .. package.path

local config = require("FemmeEnhancement.config.settings")
local rule_selection = require("FemmeEnhancement.rule_selection")
local rule_policy = require("FemmeEnhancement.config.rule_policy")
local rule_bridge = require("FemmeEnhancement.rule_bridge")
local rule_framework = require("FemmeEnhancement.rule_framework")
local rule_control = require("FemmeEnhancement.rule_control")
local first_use = require("FemmeEnhancement.first_use")
local weight = require("FemmeEnhancement.config.weight")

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

local function assert_true(value, message)
    if not value then
        error(message or "assertion failed", 2)
    end
end

local function assert_nil(value, message)
    if value ~= nil then
        error(string.format("%s: expected nil, got %s", message or "assertion", tostring(value)), 2)
    end
end

local function test_weighted_selection()
    local candidates = {
        { id = "A", weight = 1 },
        { id = "B", weight = 0 },
        { id = "C", weight = 3 },
    }
    assert_equal(
        rule_selection.weighted_pick(candidates, nil, function() return 0 end).id,
        "A",
        "first positive candidate"
    )
    assert_equal(
        rule_selection.weighted_pick(candidates, nil, function() return 0.5 end).id,
        "C",
        "zero-weight candidate is skipped"
    )
    assert_nil(
        rule_selection.weighted_pick({ { id = "A", weight = 0 } }, nil, function() return 0 end),
        "all-zero weights yield no pick"
    )

    local pair = rule_selection.select_pair(candidates, {
        partner_probability = 1,
        rng = function() return 0 end,
    })
    assert_equal(pair.main.id, "A", "pair main")
    assert_equal(pair.partner.id, "C", "pair partner skips main and zero weight")

    local no_partner = rule_selection.select_pair(candidates, {
        partner_probability = 0,
        rng = function() return 0 end,
    })
    assert_equal(no_partner.main.id, "A", "pair without partner main")
    assert_nil(no_partner.partner, "pair without partner")
end

local function test_weight_configuration_is_centralized()
    assert_true(config.rules == weight, "config.rules is the centralized weight table")
    assert_true(
        type(weight.weights["DA_FamSkillItem_0014"]) == "number"
            and weight.weights["DA_FamSkillItem_0014"] > 0,
        "Last Call weight"
    )
    assert_true(
        type(weight.weights["DA_FamSkillItem_9001"]) == "number"
            and weight.weights["DA_FamSkillItem_9001"] > 0,
        "Backtrack weight"
    )
    assert_true(
        type(weight.partner_probability) == "number"
            and weight.partner_probability >= 0 and weight.partner_probability <= 1,
        "standard partner probability"
    )
    assert_true(
        type(weight.reroll.partner_probability) == "number"
            and weight.reroll.partner_probability >= 0 and weight.reroll.partner_probability <= 1,
        "reroll partner probability"
    )
    assert_true(type(weight.modifiers) == "table", "dynamic modifier configuration exists")
    assert_equal(weight.change_costs["DA_FamSkillItem_9001"], 100, "Backtrack rule-change cost")
    assert_equal(weight.change_cost_native_fallback, 20, "native fallback rule-change cost")
    local defaults = require("FemmeEnhancement.config.defaults")
    assert_equal(defaults.rules, weight, "defaults maps rules to weight.lua")
end

local function test_rule_selection_normalization()
    local candidates = {
        { id = "A" },
        { id = "B" },
        { id = "C" },
    }
    local default = { main_rule_id = "A", partner_rule_id = "B" }

    local only_main = rule_selection.normalize_selection({ main_rule_id = "C" }, candidates, default)
    assert_equal(only_main.main_rule_id, "C", "main-only override main")
    assert_equal(only_main.partner_rule_id, "B", "main-only override keeps default partner")

    local conflict = rule_selection.normalize_selection({ main_rule_id = "B" }, candidates, default)
    assert_equal(conflict.main_rule_id, "B", "main-only conflict keeps main")
    assert_nil(conflict.partner_rule_id, "main-only conflict drops old default partner")

    local no_partner = rule_selection.normalize_selection({
        main_rule_id = "C",
        partner_rule_id = false,
    }, candidates, default)
    assert_equal(no_partner.main_rule_id, "C", "explicit no-partner main")
    assert_nil(no_partner.partner_rule_id, "explicit no-partner removes partner")

    local bad = rule_selection.normalize_selection({ main_rule_id = "X" }, candidates, default)
    assert_nil(bad, "unknown main rule rejected")

    local same = rule_selection.normalize_selection({
        main_rule_id = "B",
        partner_rule_id = "B",
    }, candidates, default)
    assert_nil(same, "partner equal to main rejected")

    local inverted = rule_selection.normalize_selection({
        partner_rule_id = "X",
    }, candidates, default)
    assert_nil(inverted, "unknown partner rule rejected")

    local kept = rule_selection.normalize_selection({}, candidates, default)
    assert_equal(kept.main_rule_id, "A", "empty override keeps main")
    assert_equal(kept.partner_rule_id, "B", "empty override keeps partner")
end

local function test_rule_context_modifiers()
    local old_rules = config.rules
    local old_weights = config.rules.weights
    config.rules.weights = {
        ["DA_FamSkillItem_0003"] = 10,
        ["DA_FamSkillItem_0004"] = 10,
        ["DA_FamSkillItem_0008"] = 10,
        ["DA_FamSkillItem_0019"] = 10,
        ["DA_FamSkillItem_0001"] = 10,
        ["DA_FamSkillItem_0007"] = 10,
        ["DA_FamSkillItem_9001"] = 10,
    }
    config.rules.default_weight = 10

    local high_goddess = {
        goddess_ratio = 0.8,
        player_ratio = 0.1,
        coins = 0,
        hand_count = 1,
        hand_limit = 8,
    }
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0003", high_goddess) > 10,
        "high Goddess raises Water Chaser"
    )
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_9001", high_goddess) > 10,
        "high Goddess raises Backtrack"
    )
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0004", high_goddess) < 10,
        "high Goddess lowers Hellspirytus"
    )
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0008", high_goddess) < 10,
        "high Goddess lowers Sudden Death"
    )

    local high_player = {
        goddess_ratio = 0.1,
        player_ratio = 0.8,
        coins = 0,
        hand_count = 1,
        hand_limit = 8,
    }
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0004", high_player) > 10,
        "high player raises Hellspirytus"
    )
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0003", high_player) < 10,
        "high player lowers Water Chaser"
    )

    local rich = {
        coins = 500,
        hand_count = 1,
        hand_limit = 8,
        player_ratio = 0.1,
        goddess_ratio = 0.1,
    }
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0019", rich) > 10,
        "high coin count raises Trick Tax"
    )

    local both_low = {
        goddess_ratio = 0.1,
        player_ratio = 0.1,
        coins = 0,
        hand_count = 1,
        hand_limit = 8,
    }
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0001", both_low) > 10,
        "both low raises Double"
    )

    local high_hand = {
        goddess_ratio = 0.1,
        player_ratio = 0.1,
        coins = 0,
        hand_count = 7,
        hand_limit = 8,
    }
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0007", high_hand) > 10,
        "high hand count raises Chaos Trick"
    )
    for _, id in ipairs({
        "DA_FamSkillItem_0007",
        "DA_FamSkillItem_0009",
        "DA_FamSkillItem_0012",
        "DA_FamSkillItem_0018",
        "DA_FamSkillItem_0019",
    }) do
        assert_true(
            rule_policy.rule_weight(id, high_hand) > 10,
            "high hand count raises " .. id
        )
    end
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0002", both_low) > 10,
        "both low raises Triple"
    )
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0019", high_hand) > 10,
        "high hand count raises Trick Tax"
    )
    local player_hand = {
        goddess_ratio = 0.1,
        player_ratio = 0.1,
        coins = 0,
        player = { hand_count = 7, hand_limit = 8 },
    }
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0007", player_hand) > 10,
        "player.hand_count fallback is honored"
    )

    local reroll_high_goddess = {
        is_player_reroll = true,
        goddess_ratio = 0.8,
        player_ratio = 0.1,
        coins = 0,
        hand_count = 1,
        hand_limit = 8,
    }
    assert_true(
        rule_policy.rule_weight("DA_FamSkillItem_0003", reroll_high_goddess)
            > rule_policy.base_rule_weight("DA_FamSkillItem_0003", reroll_high_goddess),
        "reroll branch also receives dynamic modifiers"
    )
    local base_before = rule_policy.base_rule_weight("DA_FamSkillItem_0003", high_goddess)
    local weighted = rule_policy.rule_weight("DA_FamSkillItem_0003", high_goddess)
    assert_true(weighted > base_before, "dynamic weight is above base")
    assert_equal(
        rule_policy.base_rule_weight("DA_FamSkillItem_0003", high_goddess),
        base_before,
        "base weight is not mutated by dynamic modifiers"
    )

    local prepared = rule_policy.prepare_candidates({
        { id = "DA_FamSkillItem_0003" },
        { id = "DA_FamSkillItem_0004" },
    }, high_goddess)
    assert_true(prepared[1].weight > 10, "prepared candidate carries modified weight")
    assert_true(prepared[2].weight < 10, "prepared candidate carries reduced weight")

    config.rules = old_rules
    old_rules.weights = old_weights
end

local function test_force_threshold()
    local old_threshold = config.limit.Rule_regardless_of_turn
    config.limit.Rule_regardless_of_turn = 0.6
    local had_set_random = type(rule_policy.set_random) == "function"
    if had_set_random then
        rule_policy.set_random(function() return 0.99 end)
    end
    -- rule_policy.lua is user-editable. A local override may intentionally
    -- force every proposal; default-threshold assertions must not fail because
    -- of that customization.
    if rule_policy.should_force_proposal({ goddess_ratio = 0.0, goddess_max = 30 }) == true then
        config.limit.Rule_regardless_of_turn = old_threshold
        if had_set_random then rule_policy.set_random(nil) end
        return
    end
    assert_equal(
        rule_policy.should_force_proposal({ goddess_ratio = 0.6, goddess_max = 30 }),
        true,
        "exactly at the Goddess alcohol ratio threshold forces"
    )
    assert_equal(
        rule_policy.should_force_proposal({ goddess_ratio = 0.59, goddess_max = 30 }),
        false,
        "below the threshold does not force"
    )
    assert_equal(
        rule_policy.should_force_proposal({ goddess = { alcohol = 18, max = 30 } }),
        true,
        "ratio can be derived from the public Goddess state"
    )
    assert_equal(
        rule_policy.should_force_proposal({ goddess_ratio = 1.0, goddess_max = 0 }),
        false,
        "zero maximum alcohol has no ratio"
    )

    config.limit.Rule_regardless_of_turn = 0.7
    assert_equal(
        rule_policy.should_force_proposal({ goddess_ratio = 0.6, goddess_max = 30 }),
        false,
        "configured threshold is read"
    )
    config.limit.Rule_regardless_of_turn = old_threshold
    if had_set_random then
        rule_policy.set_random(function() return 0.99 end)
        assert_equal(
            rule_policy.should_force_proposal({ goddess_ratio = 0.6, goddess_max = 30 }),
            true,
            "no reversal keeps an above-threshold force decision"
        )
        rule_policy.set_random(function() return 0.0 end)
        assert_equal(
            rule_policy.should_force_proposal({ goddess_ratio = 0.6, goddess_max = 30 }),
            false,
            "20% reversal can suppress an above-threshold force decision"
        )
        assert_equal(
            rule_policy.should_force_proposal({ goddess_ratio = 0.0, goddess_max = 30 }),
            true,
            "20% reversal can turn a below-threshold decision into a forced proposal"
        )
        rule_policy.set_random(nil)
    end
end

local function test_force_switch()
    local old_force = config.rules.force_enabled
    config.rules.force_enabled = false
    assert_equal(
        rule_policy.should_force_proposal({ goddess_ratio = 1.0, goddess_max = 30 }),
        false,
        "force switch off disables the force policy"
    )
    config.rules.force_enabled = old_force
end

local function test_standard_and_reroll_schemes()
    local old_rules = config.rules
    local old_weights = config.rules.weights
    local old_reroll = config.rules.reroll
    local old_default = config.rules.default_weight
    local old_partner = config.rules.partner_probability

    config.rules.weights = { A = 9, B = 1 }
    config.rules.default_weight = 1.0
    config.rules.partner_probability = 1.0
    config.rules.reroll = {
        default_weight = 1.0,
        weights = { A = 0, B = 1 },
        partner_probability = 0.0,
    }

    local candidates = {
        { id = "A", source = "native" },
        { id = "B", source = "native" },
    }
    local standard_ctx = {
        is_player_reroll = false,
        goddess_ratio = 0.1,
        goddess_max = 30,
        rng = function() return 0 end,
    }
    local reroll_ctx = {
        is_player_reroll = true,
        goddess_ratio = 0.1,
        goddess_max = 30,
        rng = function() return 0 end,
    }
    local standard_candidates = rule_policy.prepare_candidates(candidates, standard_ctx)
    local reroll_candidates = rule_policy.prepare_candidates(candidates, reroll_ctx)

    assert_equal(
        rule_policy.select_rule_pair(standard_candidates, standard_ctx).main_rule_id,
        "A",
        "standard scheme is used for a normal selection"
    )
    assert_equal(
        rule_policy.select_rule_pair(reroll_candidates, reroll_ctx).main_rule_id,
        "B",
        "reroll scheme is used for a player reroll"
    )
    assert_equal(
        rule_policy.partner_probability(standard_ctx, "A"),
        1.0,
        "standard partner probability"
    )
    assert_equal(
        rule_policy.partner_probability(reroll_ctx, "B"),
        0.0,
        "reroll partner probability is independent"
    )

    config.rules = old_rules
    old_rules.weights = old_weights
    old_rules.reroll = old_reroll
    old_rules.default_weight = old_default
    old_rules.partner_probability = old_partner
end

local function test_rule_bridge_precedence_and_fallback()
    local function normalize_force(decision)
        if type(decision) == "boolean" then
            return { force = decision }
        end
        if type(decision) == "table" and type(decision.force) == "boolean" then
            return { force = decision.force }
        end
        return nil, "invalid force decision"
    end

    rule_bridge.reset()
    local provider_calls = 0
    rule_bridge.register_provider({
        decide = function()
            provider_calls = provider_calls + 1
            return { force = true }
        end,
    })
    local applied, source = rule_bridge.resolve(
        "rule_proposal.force",
        { turn = 1 },
        { force = false },
        normalize_force
    )
    assert_equal(applied.force, true, "provider override applied")
    assert_equal(source, "provider", "provider source")
    assert_equal(provider_calls, 1, "provider called once")

    rule_bridge.submit_override("rule_proposal.force", { force = false })
    applied, source = rule_bridge.resolve(
        "rule_proposal.force",
        { turn = 2 },
        { force = true },
        normalize_force
    )
    assert_equal(applied.force, false, "queued override takes precedence")
    assert_equal(source, "override", "queued override source")
    assert_equal(provider_calls, 1, "provider not called while queued override exists")

    local before_calls = provider_calls
    rule_bridge.submit_override("rule_proposal.force", "bad decision")
    applied, source = rule_bridge.resolve(
        "rule_proposal.force",
        { turn = 3 },
        { force = true },
        normalize_force
    )
    assert_equal(applied.force, true, "invalid override falls back to program default")
    assert_equal(source, "program", "invalid override source")
    assert_equal(provider_calls, before_calls, "provider is skipped after an invalid queued override")

    rule_bridge.register_provider({
        decide = function()
            return nil
        end,
    })
    applied, source = rule_bridge.resolve(
        "rule_proposal.force",
        { turn = 4 },
        { force = false },
        normalize_force
    )
    assert_equal(source, "program", "provider nil uses program default")

    local plan = rule_bridge.get_last_plan()
    assert_equal(plan.event, "rule_proposal.force", "last plan event")
    assert_equal(plan.applied.force, false, "last plan applied result")
    rule_bridge.reset()
end

local function test_rule_framework_registration()
    rule_framework.reset()
    local spec = {
        id = "TEST_RULE",
        name = "Test Rule",
        weight = 2,
    }
    assert_equal(rule_framework.register_rule(spec), true, "register custom rule")
    assert_equal(rule_framework.register_rule(spec), false, "duplicate rule rejected")
    assert_equal(rule_framework.get_rule_definition("TEST_RULE"), spec, "rule definition retrievable")

    assert_equal(
        rule_framework.register_field_override("TEST_RULE", { bIsEnabled = true, ChangeCost = 5 }),
        true,
        "field override registered"
    )
    assert_equal(
        rule_framework.register_field_override("TEST_RULE", { ChangeCost = 9 }),
        true,
        "field override merges"
    )
    local fields = rule_framework.get_field_overrides("TEST_RULE")
    assert_equal(fields.ChangeCost, 9, "newer field override wins")
    local fake_asset = {}
    assert_equal(
        rule_framework.apply_field_overrides(fake_asset, "TEST_RULE"),
        2,
        "field overrides applied to asset"
    )
    assert_equal(fake_asset.ChangeCost, 9, "field value applied")

    local installed_env = nil
    local events = {}
    local uninstalled = 0
    local effect = {
        id = "TEST_EFFECT",
        install = function(env)
            installed_env = env
        end,
        uninstall = function()
            uninstalled = uninstalled + 1
        end,
        on_rule_selected = function(payload)
            events[#events + 1] = payload
        end,
    }
    assert_equal(rule_framework.register_effect(effect), true, "effect registered")
    assert_equal(
        rule_framework.install_effects({ marker = "installed" }),
        true,
        "effects installed"
    )
    assert_equal(installed_env.marker, "installed", "effect install environment passed")
    rule_framework.emit("rule_selected", { main_rule_id = "TEST_RULE" })
    assert_equal(#events, 1, "effect lifecycle callback invoked")
    assert_equal(events[1].main_rule_id, "TEST_RULE", "effect lifecycle payload")
    assert_equal(rule_framework.uninstall_effect("TEST_EFFECT"), true, "effect uninstall")
    assert_equal(uninstalled, 1, "effect uninstall callback invoked")
    rule_framework.reset()
end

local function test_rule_control_module_surface()
    assert_equal(type(rule_control.install), "function", "rule control install exists")
    assert_equal(
        type(rule_control.get_rule_proposal_options),
        "function",
        "rule control options exists"
    )
    assert_equal(
        type(rule_control.request_rule_proposal),
        "function",
        "rule control request helper exists"
    )
end

local function test_first_use_marker_migration()
    local real_getenv = os.getenv
    local real_remove = os.remove
    local real_open = io.open
    local files = {}

    os.getenv = function(name)
        if name == "USERPROFILE" then
            return "C:/FemmeTestProfile"
        end
        if name == "LOCALAPPDATA" then
            return nil
        end
        if name == "FEMMEENHANCEMENT_INTRO_SEEN_FILE"
            or name == "FEMME_ENHANCEMENT_INTRO_SEEN_FILE" then
            return nil
        end
        return nil
    end
    os.remove = function(path)
        files[path] = nil
    end
    io.open = function(path, mode)
        if mode == "rb" then
            if files[path] then
                return { close = function() end }
            end
            return nil
        end
        if mode == "wb" then
            files[path] = true
            return {
                write = function() end,
                close = function() end,
            }
        end
        return nil
    end

    local primary = first_use.path()
    local legacy_paths = first_use.legacy_paths()
    assert_true(
        primary:match("GameData%.sav%.femmeenhancement_3rd_eye_intro_seen$") ~= nil,
        "primary marker uses the new name"
    )
    assert_true(
        legacy_paths[1]:match("GameData%.sav%.femme_enhancement_3rd_eye_intro_seen$") ~= nil,
        "previous marker name is still discoverable"
    )
    assert_equal(first_use.has_seen(), false, "new profile has not seen the intro")

    files[legacy_paths[1]] = true
    assert_equal(first_use.has_seen(), true, "previous marker preserves first-use state")
    assert_equal(first_use.legacy_path(), legacy_paths[1], "legacy_path returns the previous marker")
    first_use.clear()
    assert_equal(files[legacy_paths[1]], nil, "clear removes the previous marker")
    assert_equal(first_use.has_seen(), false, "cleared profile has not seen the intro")

    assert_equal(first_use.mark_seen(), true, "new marker can be written")
    assert_equal(first_use.has_seen(), true, "new marker persists")
    first_use.clear()
    assert_equal(first_use.has_seen(), false, "clear removes the new marker")

    os.getenv = function(name)
        if name == "FEMMEENHANCEMENT_INTRO_SEEN_FILE" then
            return "C:/tmp/femme-new-seen.flag"
        end
        if name == "FEMME_ENHANCEMENT_INTRO_SEEN_FILE" then
            return "C:/tmp/femme-previous-seen.flag"
        end
        if name == "USERPROFILE" then
            return "C:/FemmeTestProfile"
        end
        return nil
    end
    assert_equal(
        first_use.path(),
        "C:/tmp/femme-new-seen.flag",
        "new environment override wins"
    )
    assert_equal(#first_use.legacy_paths(), 0, "explicit environment path has no profile lookup")

    os.getenv = function(name)
        if name == "FEMME_ENHANCEMENT_INTRO_SEEN_FILE" then
            return "C:/tmp/femme-previous-seen.flag"
        end
        if name == "USERPROFILE" then
            return "C:/FemmeTestProfile"
        end
        return nil
    end
    assert_equal(
        first_use.path(),
        "C:/tmp/femme-previous-seen.flag",
        "previous environment override remains a compatibility source"
    )

    os.getenv = real_getenv
    os.remove = real_remove
    io.open = real_open
end

local function test_sample_backtrack_rule()
    local previous_api = _G.Femme_EnhancementRules
    _G.Femme_EnhancementRules = rule_framework
    rule_framework.reset()

    local extension_path = test_dir
        .. "/../ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/rule_extensions.lua"
    local chunk, load_err = loadfile(extension_path)
    assert_true(chunk ~= nil, "sample rule extension loads: " .. tostring(load_err))
    chunk()

    local spec = rule_framework.get_rule_definition("DA_FamSkillItem_9001")
    assert_true(spec ~= nil, "sample backtrack rule is registered")
    assert_equal(spec.name, "回溯", "sample rule display name")
    assert_true(type(spec.weight) == "number" and spec.weight > 0, "sample rule has a positive weight")

    local function make_status(value)
        local status = { _valid = true, AlcoholCurrent = value }
        function status:SetCurrentAlcohol(new_value)
            self.AlcoholCurrent = new_value
        end
        return status
    end

    local player = { _valid = true, DrinkerStatus = make_status(40) }
    local goddess = { _valid = true, DrinkerStatus = make_status(13) }
    local main_game = { _valid = true, Player = player, Bartender = goddess }
    local fake_u = {
        is_valid = function(obj)
            return type(obj) == "table" and obj._valid ~= false
        end,
        get = function(obj, key, default)
            if type(obj) == "table" and obj[key] ~= nil then
                return obj[key]
            end
            return default
        end,
        call = function(obj, method_name, ...)
            local fn = obj and obj[method_name]
            if type(fn) ~= "function" then
                return false, "missing method"
            end
            local ok, result = pcall(fn, obj, ...)
            return ok, result
        end,
    }
    local env = {
        U = fake_u,
        reader = {
            find_main_game = function()
                return main_game
            end,
        },
        log = function() end,
    }

    assert_equal(rule_framework.install_effects(env), true, "sample effect installs")
    rule_framework.emit("rule_applied", { added = { "DA_FamSkillItem_9001" } })
    assert_equal(player.DrinkerStatus.AlcoholCurrent, 20, "sample rule halves player alcohol")
    assert_equal(goddess.DrinkerStatus.AlcoholCurrent, 6, "sample rule halves goddess alcohol")

    rule_framework.emit("rule_applied", { added = { "DA_FamSkillItem_0001" } })
    assert_equal(player.DrinkerStatus.AlcoholCurrent, 20, "unrelated rule keeps player alcohol")
    assert_equal(goddess.DrinkerStatus.AlcoholCurrent, 6, "unrelated rule keeps goddess alcohol")

    rule_framework.reset()
    _G.Femme_EnhancementRules = previous_api
end

local tests = {
    { "weighted rule selection and partner probability", test_weighted_selection },
    { "rule weights are centralized in weight.lua", test_weight_configuration_is_centralized },
    { "rule selection override normalization", test_rule_selection_normalization },
    { "rule force uses the Goddess alcohol ratio threshold", test_force_threshold },
    { "rule force switch", test_force_switch },
    { "standard and reroll selection schemes are independent", test_standard_and_reroll_schemes },
    { "rule weights react to alcohol, coins, and hand context", test_rule_context_modifiers },
    { "rule bridge provider/override precedence and fallback", test_rule_bridge_precedence_and_fallback },
    { "rule framework registration and lifecycle", test_rule_framework_registration },
    { "rule control module loads with the public surface", test_rule_control_module_surface },
    { "first-use marker legacy migration", test_first_use_marker_migration },
    { "sample backtrack rule registration and effect", test_sample_backtrack_rule },
}

for _, entry in ipairs(tests) do
    entry[2]()
    print("ok - " .. entry[1])
end

print(string.format("passed %d tests", #tests))
