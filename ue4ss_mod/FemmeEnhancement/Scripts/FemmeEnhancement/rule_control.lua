-- UE-side orchestration for Femme rule proposals.
--
-- Normal rule proposals, our forced proposals, and player-paid rule rerolls
-- all pass through the same RulePolicy.select_rule_pair entry. Player rerolls
-- are marked from SuggestChangeRules:Change() so the policy can use the
-- separate gentle profile in config.rules.reroll.

local config = require("FemmeEnhancement.config.settings")
local U = require("FemmeEnhancement.ue_util")
local reader = require("FemmeEnhancement.game_reader")
local rule_policy = require("FemmeEnhancement.config.rule_policy")
local rule_selection = require("FemmeEnhancement.rule_selection")
local rule_bridge = require("FemmeEnhancement.rule_bridge")
local rule_framework = require("FemmeEnhancement.rule_framework")
local timers = require("FemmeEnhancement.timers")

local RC = {
    installed = false,
    disabled = false,
    retry_count = 0,
    retry_scheduled = false,
    hooks = {},
    log = function() end,
    active_rule_ids = nil,
    custom_asset_warned = {},
    reroll = {
        active = false,
        token = 0,
        previous_main_rule_id = nil,
        previous_partner_rule_id = nil,
        source = nil,
    },
    force_gate = {
        evaluating = false,
        filling = false,
        turn = nil,
        round = nil,
        armed = true,
        decision = false,
        source = nil,
        filled = false,
        context = nil,
    },
}

local REROLL_TIMEOUT_MS = 1500
local extension_hook_sequence = 0

local function log(message)
    if type(RC.log) == "function" then
        RC.log(message)
    end
end

local function debug_log(message)
    if config.debug and config.debug.log_decisions then
        log(message)
    end
end

function RC.set_logger(logger)
    if type(logger) == "function" then
        RC.log = logger
    end
end

local function hook_object(ctx)
    if ctx == nil then
        return nil
    end
    local ok, obj = pcall(function()
        if ctx.get ~= nil then
            return ctx:get()
        end
        return ctx
    end)
    if ok then
        local inner = U.unwrap_param(obj)
        if U.is_valid(inner) then
            return inner
        end
    end
    if U.is_valid(ctx) then
        return ctx
    end
    return nil
end

local function register_hook(key, target, pre_cb, post_cb)
    if RC.hooks[key] then
        return true
    end
    if type(target) ~= "string" or target == "" or type(RegisterHook) ~= "function" then
        return false
    end
    local ok, err = pcall(function()
        if post_cb ~= nil then
            RegisterHook(target, pre_cb or function() end, post_cb)
        else
            RegisterHook(target, pre_cb or function() end)
        end
    end)
    if not ok then
        log(string.format("Failed to register rule hook %s: %s", target, tostring(err)))
        return false
    end
    RC.hooks[key] = true
    return true
end

local function assign_property(obj, field, value)
    if not U.is_valid(obj) then
        return false, "invalid object"
    end
    local ok, err = pcall(function()
        obj[field] = value
    end)
    if not ok then
        return false, err
    end
    return true
end

local function begin_reroll(source)
    if RC.reroll.active then
        return
    end
    local main_game = reader.find_main_game()
    local previous = reader.read_pending_rule_ids(main_game)
    RC.reroll.token = RC.reroll.token + 1
    RC.reroll.active = true
    RC.reroll.previous_main_rule_id = previous and previous.main_id or nil
    RC.reroll.previous_partner_rule_id = previous and previous.partner_id or nil
    RC.reroll.source = source
    local token = RC.reroll.token
    debug_log(string.format(
        "Player rule reroll marker set (source=%s, previous_main=%s, previous_partner=%s).",
        tostring(source),
        tostring(RC.reroll.previous_main_rule_id),
        tostring(RC.reroll.previous_partner_rule_id)
    ))
    if timers.available() then
        timers.after(REROLL_TIMEOUT_MS, function()
            if RC.reroll.active and RC.reroll.token == token then
                RC.clear_reroll_marker("timeout")
            end
        end)
    end
end

function RC.clear_reroll_marker(reason)
    if RC.reroll.active and reason ~= nil then
        debug_log("Player rule reroll marker cleared: " .. tostring(reason))
    end
    RC.reroll.token = RC.reroll.token + 1
    RC.reroll.active = false
    RC.reroll.previous_main_rule_id = nil
    RC.reroll.previous_partner_rule_id = nil
    RC.reroll.source = nil
end

local function later_main_game()
    return reader.find_main_game()
end

local function read_rule_option_assets(main_game)
    return reader.read_rule_assets(main_game, {
        path_template = config.assets and config.assets.fam_rule_path_template,
        fallback_count = config.assets and config.assets.fam_rule_fallback_count,
    })
end

local function rule_asset_extension_env()
    return {
        config = config,
        U = U,
        reader = reader,
        log = log,
        get_active_rule_ids = function()
            return reader.read_active_rule_ids(reader.find_main_game())
        end,
    }
end

local function resolve_custom_rule_asset(spec)
    if type(spec) ~= "table" then
        return nil
    end
    if U.is_valid(spec.asset) then
        return spec.asset
    end
    if type(spec.asset_path) == "string" and spec.asset_path ~= "" then
        local asset = U.load_class(spec.asset_path)
        if U.is_valid(asset) then
            return asset
        end
    end
    if type(spec.asset_factory) == "function" then
        local ok, asset = pcall(spec.asset_factory, spec, rule_asset_extension_env())
        if ok and U.is_valid(asset) then
            return asset
        end
        if not ok then
            log(string.format(
                "Custom rule asset_factory failed for %s: %s",
                tostring(spec.id),
                tostring(asset)
            ))
        end
    end
    return nil
end

local function warn_custom_asset_once(spec_id)
    if spec_id == nil or RC.custom_asset_warned[spec_id] then
        return
    end
    RC.custom_asset_warned[spec_id] = true
    log(string.format(
        "Custom rule %s has no usable asset/factory and will not be selectable.",
        tostring(spec_id)
    ))
end

local function make_base_context(public, extra)
    extra = extra or {}
    local goddess = public.goddess or {}
    local player = public.player or {}
    local alcohol = tonumber(goddess.alcohol) or 0
    local max_alcohol = tonumber(goddess.max) or 0
    local player_alcohol = tonumber(player.alcohol) or 0
    local player_max_alcohol = tonumber(player.max) or 0
    local ratio = max_alcohol > 0 and (alcohol / max_alcohol) or nil
    local player_ratio = player_max_alcohol > 0
        and (player_alcohol / player_max_alcohol) or nil
    local percent = max_alcohol > 0
        and math.floor((alcohol * 100) / max_alcohol) or 0
    return {
        turn = public.turn,
        round = public.round,
        player = U.deep_copy(player),
        goddess = U.deep_copy(public.goddess),
        coins = public.coins,
        hand_count = public.hand_count or player.hand_count,
        hand_limit = public.hand_limit or player.hand_limit,
        lives = public.lives,
        max_lives = public.max_lives,
        rules = U.deep_copy(public.rules or {}),
        active_rule_ids = U.deep_copy((public.rules and public.rules.active_ids) or {}),
        gauge = public.rules and public.rules.gauge,
        gauge_max = public.rules and public.rules.gauge_max,
        goddess_ratio = ratio,
        player_ratio = player_ratio,
        goddess_alcohol_percent = percent,
        goddess_max = max_alcohol,
        force_threshold = rule_policy.force_threshold(),
        is_player_reroll = extra.is_player_reroll == true,
        selection_cause = extra.selection_cause
            or ((extra.is_player_reroll == true) and "player_reroll" or "standard"),
        previous_main_rule_id = extra.previous_main_rule_id,
        previous_partner_rule_id = extra.previous_partner_rule_id,
        candidates = {},
        partner_probabilities = {},
    }
end

local function build_candidates(main_game, context)
    local candidates = {}
    local assets_by_id = {}
    local seen = {}
    local native_ids = {}
    local percent = tonumber(context.goddess_alcohol_percent) or 0
    local unlocked = reader.read_unlocked_drinks()

    local records = read_rule_option_assets(main_game)
    for _, record in ipairs(records or {}) do
        local id = record.id
        local asset = record.asset
        if type(id) == "string" and id ~= "" then
            native_ids[id] = true
            rule_framework.apply_field_overrides(asset, id)
            local metadata = reader.rule_metadata(asset)
            local allowed = metadata.enabled ~= false
                and (tonumber(metadata.required_fam_alcohol_percent) or 0) <= percent
            if allowed then
                allowed = reader.rule_condition_met(asset, unlocked)
            end
            if allowed and not seen[id] then
                seen[id] = true
                local candidate = {
                    id = id,
                    name = (metadata.name ~= nil and metadata.name ~= "")
                        and metadata.name or id,
                    description = metadata.description or "",
                    source = "native",
                    native = true,
                    required_fam_alcohol_percent =
                        tonumber(metadata.required_fam_alcohol_percent) or 0,
                }
                candidates[#candidates + 1] = candidate
                assets_by_id[id] = asset
            end
        end
    end

    -- Let custom rule predicates inspect the native candidates gathered so
    -- far. The provider-facing context receives the weighted copy later.
    context.candidates = candidates
    -- Selection and force evaluation use the same candidate builder. When the
    -- custom selector is off, custom rules must not be resolved or weighed
    -- even if force evaluation still runs for the native rule phase.
    if config.rules and config.rules.selection_enabled then
        for _, spec in ipairs(rule_framework.get_custom_rules()) do
            if type(spec) == "table" and type(spec.id) == "string"
                and spec.id ~= "" and not native_ids[spec.id] and not seen[spec.id] then
                local asset = resolve_custom_rule_asset(spec)
                if asset == nil then
                    warn_custom_asset_once(spec.id)
                else
                    rule_framework.apply_field_overrides(asset, spec.id)
                    local metadata = reader.rule_metadata(asset)
                    local enabled = spec.enabled
                    if enabled == nil then
                        enabled = metadata.enabled ~= false
                    end
                    local required = spec.required_fam_alcohol_percent
                    if required == nil then
                        required = tonumber(metadata.required_fam_alcohol_percent) or 0
                    end
                    local allowed = (enabled ~= false)
                        and (tonumber(required) or 0) <= percent
                    if allowed then
                        allowed = reader.rule_condition_met(asset, unlocked)
                    end
                    if allowed and type(spec.allowed) == "function" then
                        local ok, result = pcall(spec.allowed, context, spec)
                        if not ok then
                            log(string.format(
                                "Custom rule %s allowed() failed: %s",
                                tostring(spec.id),
                                tostring(result)
                            ))
                            allowed = false
                        elseif result == false then
                            allowed = false
                        end
                    end
                    if allowed then
                        seen[spec.id] = true
                        local name = spec.name
                        if type(name) ~= "string" or name == "" then
                            name = metadata.name
                        end
                        if type(name) ~= "string" or name == "" then
                            name = spec.id
                        end
                        local description = spec.description
                        if type(description) ~= "string" then
                            description = metadata.description or ""
                        end
                        local candidate = {
                            id = spec.id,
                            name = name,
                            description = description,
                            source = "custom",
                            native = false,
                            registered_weight = tonumber(spec.weight),
                        }
                        candidates[#candidates + 1] = candidate
                        assets_by_id[spec.id] = asset
                    end
                end
            end
        end
    end

    return candidates, assets_by_id
end

local function build_rule_context(main_game, extra)
    local public = reader.read_public_context(main_game)
    local context = make_base_context(public, extra)
    local candidates, assets_by_id = build_candidates(main_game, context)
    context.candidates = candidates

    local ok_prepare, prepared = pcall(rule_policy.prepare_candidates, candidates, context)
    if not ok_prepare then
        log("Rule candidate preparation failed: " .. tostring(prepared))
        prepared = {}
    end
    context.candidates = prepared

    local probabilities = {}
    for _, candidate in ipairs(prepared) do
        local ok, probability = pcall(rule_policy.partner_probability, context, candidate.id)
        local number = ok and tonumber(probability) or 0
        if number < 0 then
            number = 0
        elseif number > 1 then
            number = 1
        end
        candidate.partner_probability = number
        probabilities[candidate.id] = number
    end
    context.partner_probabilities = probabilities
    return context, assets_by_id
end

local function normalize_force(decision)
    if type(decision) == "boolean" then
        return { force = decision }
    end
    if type(decision) == "table" and type(decision.force) == "boolean" then
        return { force = decision.force }
    end
    return nil, "force decision must be boolean or { force = boolean }"
end

local function normalize_selection(decision, context, default)
    return rule_selection.normalize_selection(
        decision,
        (context and context.candidates) or {},
        default
    )
end

local function reconcile_active_rules(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = reader.find_main_game()
    end
    if not U.is_valid(mg) then
        return
    end
    local ids = reader.read_active_rule_ids(mg)
    local previous = RC.active_rule_ids
    if previous == nil then
        RC.active_rule_ids = ids
        if #ids > 0 then
            rule_framework.emit("rule_applied", {
                added = U.deep_copy(ids),
                active_rule_ids = U.deep_copy(ids),
            })
        end
        return
    end

    local old_set = {}
    local new_set = {}
    for _, id in ipairs(previous) do
        old_set[id] = true
    end
    for _, id in ipairs(ids) do
        new_set[id] = true
    end
    local removed = {}
    local added = {}
    for _, id in ipairs(previous) do
        if not new_set[id] then
            removed[#removed + 1] = id
        end
    end
    for _, id in ipairs(ids) do
        if not old_set[id] then
            added[#added + 1] = id
        end
    end

    RC.active_rule_ids = ids
    if #removed > 0 then
        rule_framework.emit("rule_removed", {
            removed = removed,
            active_rule_ids = U.deep_copy(ids),
        })
    end
    if #added > 0 then
        rule_framework.emit("rule_applied", {
            added = added,
            active_rule_ids = U.deep_copy(ids),
        })
    end
end

function RC.get_active_rule_ids()
    return reader.read_active_rule_ids(reader.find_main_game())
end

local function get_rule_asset(rule_id)
    if type(rule_id) ~= "string" then
        return nil
    end
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return nil
    end
    for _, record in ipairs(read_rule_option_assets(main_game)) do
        if record.id == rule_id then
            return record.asset
        end
    end
    local spec = rule_framework.get_rule_definition(rule_id)
    if spec ~= nil then
        return resolve_custom_rule_asset(spec)
    end
    return nil
end

local function fill_rule_gauge(main_game, context, source)
    local current, max_value = reader.read_rule_gauge(main_game)
    if max_value <= 0 or current >= max_value then
        return false
    end
    local ok_add = U.call(main_game, "AddFamRuleGauge", max_value - current)
    if not ok_add then
        local ok_set, err = assign_property(main_game, "FamRuleGauge", max_value)
        if not ok_set then
            log("Failed to fill rule gauge: " .. tostring(err))
            return false
        end
    end
    debug_log(string.format(
        "Rule proposal forced at gauge check (source=%s, ratio=%s, threshold=%s, gauge=%s/%s).",
        tostring(source),
        tostring(context and context.goddess_ratio),
        tostring(context and context.force_threshold),
        tostring(current),
        tostring(max_value)
    ))
    return true
end

local function read_force_turn_key(main_game)
    local turn = math.floor(tonumber(U.get(main_game, "CurrentTurn", 0)) or 0)
    local round = 0
    local ok, result = U.call(main_game, "GetCurrentRoundNumber")
    if ok and type(result) == "number" then
        round = math.floor(result)
    end
    return round, turn
end

local function evaluate_force_gate(main_game)
    local gate = RC.force_gate
    if not (config.rules and config.rules.force_enabled ~= false) then
        gate.armed = false
        gate.decision = false
        gate.source = nil
        gate.context = nil
        gate.filled = false
        return gate
    end
    local round, turn = read_force_turn_key(main_game)
    if gate.round ~= round or gate.turn ~= turn then
        gate.round = round
        gate.turn = turn
        gate.armed = true
        gate.decision = false
        gate.source = nil
        gate.filled = false
        gate.context = nil
    end
    if not gate.armed then
        return gate
    end
    gate.armed = false
    if gate.evaluating then
        return gate
    end
    gate.evaluating = true
    local ok, err = pcall(function()
        local context = build_rule_context(main_game, {
            is_player_reroll = false,
            selection_cause = "standard",
        })
        local force_default = false
        local ok_force, result = pcall(rule_policy.should_force_proposal, context)
        if not ok_force then
            log("Rule force policy failed: " .. tostring(result))
        else
            force_default = result == true
        end
        context.force_program = force_default == true
        local applied, source = rule_bridge.resolve(
            "rule_proposal.force",
            context,
            { force = force_default == true },
            normalize_force
        )
        gate.decision = applied ~= nil and applied.force == true
        gate.source = source
        gate.context = context
        if not gate.decision then
            debug_log(string.format(
                "Rule proposal not forced (source=%s, ratio=%s, threshold=%s).",
                tostring(source),
                tostring(context.goddess_ratio),
                tostring(context.force_threshold)
            ))
        end
    end)
    gate.evaluating = false
    if not ok then
        log("Rule force evaluation failed: " .. tostring(err))
        gate.decision = false
        gate.context = nil
    end
    return gate
end

local function on_gauge_check(ctx)
    if not (config.rules and config.rules.enabled) then
        return
    end
    local main_game = hook_object(ctx)
    if not U.is_valid(main_game) then
        main_game = reader.find_main_game()
    end
    if not U.is_valid(main_game) then
        return
    end
    local gate = RC.force_gate
    if gate.filling then
        return
    end
    local was_evaluating = gate.evaluating
    local state = evaluate_force_gate(main_game)
    if was_evaluating or not state.decision or state.filled then
        return
    end
    gate.filling = true
    local ok, err = pcall(function()
        if fill_rule_gauge(main_game, state.context, state.source) then
            state.filled = true
        end
    end)
    gate.filling = false
    if not ok then
        log("Rule force fill failed: " .. tostring(err))
    end
end

local function on_gauge_drink(ctx)
    if not (config.rules and config.rules.enabled) then
        return
    end
    local gate = RC.force_gate
    if gate.filling or gate.evaluating then
        return
    end
    -- Re-evaluate after each drink so a threshold crossing during the turn
    -- fills the gauge for the next rule phase, even if the blueprint checks
    -- the gauge property directly instead of calling a getter.
    gate.armed = true
    gate.decision = false
    gate.source = nil
    gate.filled = false
    gate.context = nil
    on_gauge_check(ctx)
end

local function on_rule_activate(ctx)
    RC.clear_reroll_marker("rule phase start")
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return
    end
    reconcile_active_rules(main_game)
    -- K2_ActivateAbility is a Blueprint function, so UE4SS calls this after
    -- the ability body. Forcing happens in the native gauge-check pre-hooks
    -- above, before the body reads the gauge.
end

local function on_rule_selected(ctx, return_value)
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return nil
    end

    local was_reroll = RC.reroll.active
    local previous_main = RC.reroll.previous_main_rule_id
    local previous_partner = RC.reroll.previous_partner_rule_id
    if was_reroll then
        RC.clear_reroll_marker("consumed by rule pick")
    end

    if not (config.rules and config.rules.selection_enabled) then
        debug_log("Rule selection disabled; leaving native selection unchanged.")
        return nil
    end

    local context, assets_by_id = build_rule_context(main_game, {
        is_player_reroll = was_reroll,
        selection_cause = was_reroll and "player_reroll" or "standard",
        previous_main_rule_id = previous_main,
        previous_partner_rule_id = previous_partner,
    })
    local candidates = context.candidates or {}
    if #candidates == 0 then
        debug_log("Rule selection skipped: no eligible rule candidates.")
        return nil
    end

    local ok_program, program = pcall(rule_policy.select_rule_pair, candidates, context)
    if not ok_program then
        log("Rule selection policy failed: " .. tostring(program))
        return nil
    end
    local program_pair, program_err = rule_selection.normalize_selection(program, candidates, nil)
    if program_pair == nil then
        debug_log("Rule selection fallback: invalid program selection: " .. tostring(program_err))
        return nil
    end

    local ok_probability, partner_probability = pcall(
        rule_policy.partner_probability,
        context,
        program_pair.main_rule_id
    )
    context.partner_probability = ok_probability and tonumber(partner_probability) or 0
    local applied, source = rule_bridge.resolve(
        "rule_pair.select",
        context,
        program_pair,
        normalize_selection
    )
    if type(applied) ~= "table" then
        return nil
    end

    local main_asset = assets_by_id[applied.main_rule_id]
    if not U.is_valid(main_asset) then
        log("Rule selection fallback: selected main rule has no native asset.")
        return nil
    end
    local partner_asset = nil
    if applied.partner_rule_id ~= nil then
        partner_asset = assets_by_id[applied.partner_rule_id]
        if not U.is_valid(partner_asset) then
            log("Rule selection fallback: selected partner rule has no native asset.")
            return nil
        end
    end

    local function set_field(field, value)
        local ok, err = assign_property(main_game, field, value)
        if not ok then
            log(string.format(
                "Failed to write rule field %s: %s",
                tostring(field),
                tostring(err)
            ))
        end
    end
    set_field("LastSuggestedFamSkill", main_asset)
    set_field("PendingNextFamSkill", main_asset)
    set_field("LastSuggestedFamSkillPartner", partner_asset)
    set_field("PendingNextFamSkillPartner", partner_asset)

    if return_value ~= nil then
        pcall(function()
            if return_value.set ~= nil then
                return_value:set(main_asset)
            end
        end)
    end

    rule_framework.emit("rule_selected", {
        main_rule_id = applied.main_rule_id,
        partner_rule_id = applied.partner_rule_id,
        cause = was_reroll and "player_reroll" or "standard",
        source = source,
    })

    debug_log(string.format(
        "Rule selected: main=%s partner=%s cause=%s source=%s.",
        tostring(applied.main_rule_id),
        tostring(applied.partner_rule_id),
        was_reroll and "player_reroll" or "standard",
        tostring(source)
    ))
    return main_asset
end

function RC.get_rule_proposal_options()
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return nil
    end
    local was_reroll = RC.reroll.active
    local ok, context = pcall(build_rule_context, main_game, {
        is_player_reroll = was_reroll,
        selection_cause = was_reroll and "player_reroll" or "standard",
        previous_main_rule_id = was_reroll and RC.reroll.previous_main_rule_id or nil,
        previous_partner_rule_id = was_reroll and RC.reroll.previous_partner_rule_id or nil,
    })
    if not ok or type(context) ~= "table" then
        log("Failed to build rule proposal options: " .. tostring(context))
        return nil
    end
    local ok_force, force_program = pcall(rule_policy.should_force_proposal, context)
    if not ok_force then
        log("Rule force preview failed: " .. tostring(force_program))
        force_program = false
    end
    context.force_program = force_program == true
    return context
end

function RC.request_rule_proposal(options)
    if type(options) ~= "table" then
        return false
    end
    local force = options.force
    if force == nil then
        force = true
    end
    if force == true then
        rule_bridge.submit_override("rule_proposal.force", { force = true })
    end
    if options.main_rule_id ~= nil or options.partner_rule_id ~= nil then
        local selection = {}
        if options.main_rule_id ~= nil then
            selection.main_rule_id = options.main_rule_id
        end
        if options.partner_rule_id ~= nil then
            selection.partner_rule_id = options.partner_rule_id
        end
        rule_bridge.submit_override("rule_pair.select", selection)
    end
    return true
end

function RC.on_new_game()
    RC.clear_reroll_marker("new game")
    RC.active_rule_ids = nil
    RC.custom_asset_warned = {}
    RC.force_gate.armed = true
    RC.force_gate.turn = nil
    RC.force_gate.round = nil
    RC.force_gate.decision = false
    RC.force_gate.source = nil
    RC.force_gate.filled = false
    RC.force_gate.context = nil
    rule_bridge.clear_overrides()
end

function RC.on_new_deal()
    RC.clear_reroll_marker("new deal")
    reconcile_active_rules(later_main_game())
end

local function schedule_retry()
    if RC.installed or RC.disabled or RC.retry_count >= 30
        or RC.retry_scheduled then
        return
    end
    if not timers.available() then
        return
    end
    RC.retry_count = RC.retry_count + 1
    RC.retry_scheduled = true
    timers.after(1000, function()
        RC.retry_scheduled = false
        if not RC.installed and not RC.disabled then
            RC.install(RC.log)
        end
    end)
end

local function make_effect_env()
    local function extension_register_hook(target, pre_cb, post_cb)
        extension_hook_sequence = extension_hook_sequence + 1
        local key = "FemmeEnhancement:Extension:" .. tostring(extension_hook_sequence) .. ":" .. tostring(target)
        return register_hook(key, target, pre_cb, post_cb)
    end
    return {
        config = config,
        U = U,
        reader = reader,
        log = log,
        register_hook = extension_register_hook,
        get_active_rule_ids = RC.get_active_rule_ids,
        get_rule_asset = get_rule_asset,
    }
end

local function install_optional_hooks(rules_path)
    local function current_rule_change_cost_target()
        local main_game = reader.find_main_game()
        if not U.is_valid(main_game) then
            return nil
        end
        local pending = reader.read_pending_rule_ids(main_game)
        if pending ~= nil and pending.main_id ~= nil then
            return pending.main_id
        end
        return nil
    end

    local function configured_change_cost()
        local rules_cfg = config.rules or {}
        local costs = rules_cfg.change_costs or {}
        local rule_id = current_rule_change_cost_target()
        if rule_id == nil then
            return nil
        end
        local target = tonumber(costs[rule_id])
        return target, rule_id
    end

    local function adjusted_change_cost(return_value)
        local target = configured_change_cost()
        if target == nil then
            return nil
        end
        local value = tonumber(U.unwrap_param(return_value))
        if value == nil or value <= 0 then
            return nil
        end
        local fallback = tonumber((config.rules or {}).change_cost_native_fallback) or 20
        if math.abs(value - fallback) < 0.5 then
            return target
        end
        local steps = math.floor(value / fallback + 0.5)
        if steps < 1 then
            steps = 1
        end
        return steps * target
    end

    local cost_target = config.assets and config.assets.fam_rule_change_cost_fn
    if cost_target and cost_target ~= "" then
        register_hook(
            "FemmeEnhancement:RuleChangeCost",
            cost_target,
            function() end,
            function(_, return_value)
                local ok, adjusted = pcall(adjusted_change_cost, return_value)
                if not ok then
                    log("Rule change cost hook failed: " .. tostring(adjusted))
                    return nil
                end
                return adjusted
            end
        )
    end
    local coin_cost_target = config.assets and config.assets.coin_change_fam_rule_cost_fn
    if coin_cost_target and coin_cost_target ~= "" then
        register_hook(
            "FemmeEnhancement:RuleCoinChangeCost",
            coin_cost_target,
            function() end,
            function(_, return_value)
                local ok, adjusted = pcall(adjusted_change_cost, return_value)
                if not ok then
                    log("Rule coin change cost hook failed: " .. tostring(adjusted))
                    return nil
                end
                return adjusted
            end
        )
    end

    -- PayFamRuleChangeCost is native, so its pre-hook runs before Change()
    -- selects the replacement rule. Change() itself is a Blueprint function,
    -- so a Change hook would only run after the selection and is therefore
    -- only a last-resort fallback.
    local pay_target = config.assets and config.assets.pay_fam_rule_change_cost_fn
    local pay_ok = false
    if pay_target and pay_target ~= "" then
        pay_ok = register_hook(
            "FemmeEnhancement:RulePayChangeCost",
            pay_target,
            function()
                begin_reroll("payment")
            end,
            function(_, return_value)
                local ok, adjusted = pcall(adjusted_change_cost, return_value)
                if not ok then
                    log("Rule change payment cost hook failed: " .. tostring(adjusted))
                    return nil
                end
                return adjusted
            end
        )
    end
    if not pay_ok then
        local change_ok = register_hook(
            "FemmeEnhancement:RuleChange",
            rules_path .. ":Change",
            function()
                begin_reroll("change")
            end
        )
        if change_ok then
            log("Warning: PayFamRuleChangeCost hook unavailable; Change is a Blueprint post-hook and reroll detection may be late.")
        else
            log("Warning: both PayFamRuleChangeCost and Change hooks unavailable; rule rerolls will use the standard scheme.")
        end
    end

    register_hook(
        "FemmeEnhancement:RuleAccept",
        rules_path .. ":Accept",
        function() end,
        function()
            RC.clear_reroll_marker("rule accepted")
        end
    )
    register_hook(
        "FemmeEnhancement:RuleEnd",
        rules_path .. ":K2_OnEndAbility",
        function() end,
        function()
            RC.clear_reroll_marker("rule phase ended")
        end
    )

    local combo_target = config.assets and config.assets.apply_fam_skill_combo_fn
    if combo_target and combo_target ~= "" then
        register_hook(
            "FemmeEnhancement:RuleAppliedCombo",
            combo_target,
            function() end,
            function()
                reconcile_active_rules(reader.find_main_game())
            end
        )
    end
    local single_target = config.assets and config.assets.apply_fam_skill_fn
    if single_target and single_target ~= "" then
        register_hook(
            "FemmeEnhancement:RuleAppliedSingle",
            single_target,
            function() end,
            function()
                reconcile_active_rules(reader.find_main_game())
            end
        )
    end
end

function RC.install(logger)
    if type(logger) == "function" then
        RC.log = logger
    end
    if not (config.rules and config.rules.enabled) then
        RC.disabled = true
        return true
    end
    if RC.installed then
        return true
    end
    local rules_path = config.assets and config.assets.suggest_change_rules_class
    local select_target = config.assets and config.assets.select_random_fam_rule_fn
    if type(rules_path) ~= "string" or rules_path == ""
        or type(select_target) ~= "string" or select_target == "" then
        log("Rule hook configuration is incomplete; cannot install rule control.")
        schedule_retry()
        return false
    end

    local ok_force = register_hook(
        "FemmeEnhancement:RuleGaugeCheck",
        "/Script/Bacchus.BCS_MainGameSubsystem:IsFamRuleGaugeFull",
        function(ctx)
            local ok, err = pcall(on_gauge_check, ctx)
            if not ok then
                log("Rule gauge check hook failed: " .. tostring(err))
            end
        end
    )
    local ok_gauge_fill = register_hook(
        "FemmeEnhancement:RuleGaugeFill",
        "/Script/Bacchus.BCS_MainGameSubsystem:GetFamRuleGauge",
        function(ctx)
            local ok, err = pcall(on_gauge_check, ctx)
            if not ok then
                log("Rule gauge get hook failed: " .. tostring(err))
            end
        end
    )
    local ok_drink = register_hook(
        "FemmeEnhancement:RuleGaugeDrink",
        "/Script/Bacchus.BCS_MainGameSubsystem:OnBartenderDrinkedForFamRuleGauge",
        function(ctx)
            local ok, err = pcall(on_gauge_drink, ctx)
            if not ok then
                log("Rule gauge drink hook failed: " .. tostring(err))
            end
        end
    )
    local ok_phase = register_hook(
        "FemmeEnhancement:RuleActivation",
        rules_path .. ":K2_ActivateAbility",
        function(ctx)
            local ok, err = pcall(on_rule_activate, ctx)
            if not ok then
                log("Rule activation hook failed: " .. tostring(err))
            end
        end
    )
    local ok_select = register_hook(
        "FemmeEnhancement:RuleRandomSelect",
        select_target,
        function() end,
        function(ctx, return_value)
            local ok, result = pcall(on_rule_selected, ctx, return_value)
            if not ok then
                log("Rule selection hook failed: " .. tostring(result))
                return nil
            end
            return result
        end
    )
    if not (ok_force and ok_gauge_fill and ok_drink and ok_phase and ok_select) then
        schedule_retry()
        return false
    end

    install_optional_hooks(rules_path)
    local ok_effects, err = pcall(rule_framework.install_effects, make_effect_env())
    if not ok_effects then
        log("Rule effect installation failed: " .. tostring(err))
    end

    RC.installed = true
    RC.retry_count = 0
    log("Rule control hooks installed (gauge force + weighted rule selection).")
    return true
end

return RC
