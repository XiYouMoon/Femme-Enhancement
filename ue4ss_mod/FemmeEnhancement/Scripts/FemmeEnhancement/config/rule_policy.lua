-- User-editable policy for Femme rule proposals and rule selection.
--
-- The rule bridge calls select_rule_pair for normal, forced, and player-reroll
-- selections. `ctx.is_player_reroll` selects the separate reroll profile in
-- config.rules.reroll. The functions below are deliberately small and safe to
-- replace with project-specific logic.

local config = require("FemmeEnhancement.config.settings")
local rule_selection = require("FemmeEnhancement.rule_selection")

local RulePolicy = {}

-- 20% chance to flip a force-proposal decision. Native gauge-based proposal
-- timing remains the fallback when a forced proposal is suppressed.
local FORCE_REVERSAL_CHANCE = 0.20
local force_random = function()
    return math.random()
end

function RulePolicy.set_random(fn)
    force_random = type(fn) == "function" and fn or function()
        return math.random()
    end
end

local function rule_settings(ctx)
    local rules = config.rules or {}
    if ctx and ctx.is_player_reroll and rules.reroll ~= nil then
        return rules.reroll
    end
    return rules
end

local function clamp_probability(value)
    local number = tonumber(value) or 0
    if number < 0 then
        return 0
    end
    if number > 1 then
        return 1
    end
    return number
end

-- The Goddess's alcohol ratio threshold for forcing a rule proposal. This is
-- config.limit.Rule_regardless_of_turn, not a chance roll.
function RulePolicy.force_threshold()
    return tonumber(config.limit and config.limit.Rule_regardless_of_turn)
end

-- Default force decision. At or above the configured ratio, normally ask the
-- native rule phase to run even when the gauge is not full; a 20% reversal can
-- suppress or create a force decision.
function RulePolicy.should_force_proposal(ctx)
    if config.rules and config.rules.force_enabled == false then
        return false
    end
    if type(ctx) ~= "table" then
        return false
    end
    local threshold = RulePolicy.force_threshold()
    if threshold == nil then
        return false
    end
    local max_alcohol = tonumber(ctx.goddess_max)
    if max_alcohol ~= nil and max_alcohol <= 0 then
        return false
    end
    local ratio = tonumber(ctx.goddess_ratio)
    if ratio == nil then
        local goddess = ctx.goddess
        local alcohol = tonumber(goddess and goddess.alcohol)
        local max = tonumber(goddess and goddess.max)
        if alcohol ~= nil and max ~= nil and max > 0 then
            ratio = alcohol / max
        end
    end
    if ratio == nil then
        return false
    end
    local result = ratio >= threshold
    if force_random() < FORCE_REVERSAL_CHANCE then
        return not result
    end
    return result
end

function RulePolicy.allow_rule(rule, ctx)
    return true
end

function RulePolicy.base_rule_weight(rule, ctx)
    local settings = rule_settings(ctx)
    local rule_id = type(rule) == "table" and rule.id or rule
    local configured = settings.weights and settings.weights[rule_id]
    if configured ~= nil then
        return tonumber(configured) or 0
    end
    if type(rule) == "table" and rule.registered_weight ~= nil then
        return tonumber(rule.registered_weight) or 0
    end
    return tonumber(settings.default_weight) or 0
end

local function ratio(drinker)
    if type(drinker) ~= "table" then
        return nil
    end
    local alcohol = tonumber(drinker.alcohol)
    local max = tonumber(drinker.max)
    if alcohol == nil or max == nil or max <= 0 then
        return nil
    end
    return alcohol / max
end

local function current_rule_ratio(ctx, who)
    if type(ctx) ~= "table" then
        return nil
    end
    local key = who == "player" and "player_ratio" or "goddess_ratio"
    if ctx[key] ~= nil then
        return tonumber(ctx[key])
    end
    if who == "player" then
        return ratio(ctx.player)
    end
    return ratio(ctx.goddess)
end

local function context_modifier(rule_id, ctx)
    local settings = rule_settings(ctx)
    local root = config.rules or {}
    local cfg = root.modifiers or settings.modifiers or {}
    local groups = cfg.groups or {}
    local boost = tonumber(cfg.boost) or 1.5
    local reduce = tonumber(cfg.reduce) or (2 / 3)
    local goddess_ratio = current_rule_ratio(ctx, "goddess")
    local player_ratio = current_rule_ratio(ctx, "player")
    local goddess_high = goddess_ratio ~= nil
        and goddess_ratio >= (tonumber(cfg.high_alcohol_ratio) or 0.70)
    local goddess_low = goddess_ratio ~= nil
        and goddess_ratio <= (tonumber(cfg.low_alcohol_ratio) or 0.30)
    local player_high = player_ratio ~= nil
        and player_ratio >= (tonumber(cfg.high_alcohol_ratio) or 0.70)
    local player_low = player_ratio ~= nil
        and player_ratio <= (tonumber(cfg.low_alcohol_ratio) or 0.30)
    local coins = tonumber(ctx and ctx.coins) or 0
    local hand_count = tonumber(ctx and (
        ctx.hand_count
        or ctx.player_hand_count
        or ctx.player_hand_size
        or (ctx.player and ctx.player.hand_count)
    ))
    local hand_limit = tonumber(ctx and (ctx.hand_limit or (ctx.player and ctx.player.hand_limit)))
    local high_hand = false
    if hand_count ~= nil then
        local threshold = tonumber(cfg.high_hand_min) or 4
        if hand_limit ~= nil and hand_limit > 0 then
            threshold = math.max(
                threshold,
                math.ceil(hand_limit * (tonumber(cfg.high_hand_ratio) or 0.75))
            )
        end
        high_hand = hand_count >= threshold
    end
    local modifier = 1
    local function scale(value)
        modifier = modifier * value
    end
    local function in_group(name)
        for _, id in ipairs(groups[name] or {}) do
            if id == rule_id then
                return true
            end
        end
        return false
    end

    if goddess_high then
        if in_group("high_goddess_boost") then
            scale(boost)
        elseif in_group("high_goddess_reduce") then
            scale(reduce)
        end
    end

    if player_high then
        if in_group("high_player_boost") then
            scale(boost)
        elseif in_group("high_player_reduce") then
            scale(reduce)
        end
    end

    if coins >= (tonumber(cfg.high_coin_threshold) or 200)
        and in_group("coins_high_boost") then
        scale(boost)
    end

    if goddess_low and player_low and in_group("both_low_boost") then
        scale(boost)
    end

    if high_hand and in_group("hand_high_boost") then
        scale(boost)
    end
    return modifier
end

function RulePolicy.modifier_for(rule, ctx)
    local rule_id = type(rule) == "table" and rule.id or rule
    if type(rule_id) ~= "string" then
        return 1
    end
    return context_modifier(rule_id, ctx)
end

function RulePolicy.rule_weight(rule, ctx)
    return RulePolicy.base_rule_weight(rule, ctx) * RulePolicy.modifier_for(rule, ctx)
end

function RulePolicy.partner_probability(ctx, main_rule_id)
    local settings = rule_settings(ctx)
    local value = settings.partner_probability
    if type(value) == "function" then
        value = value(ctx, main_rule_id)
    end
    return clamp_probability(value)
end

-- Add the active scheme's weight and apply the policy-level availability
-- filter. Candidates are plain tables and are not mutated.
function RulePolicy.prepare_candidates(candidates, ctx)
    local prepared = {}
    for _, rule in ipairs(candidates or {}) do
        if type(rule) == "table" and type(rule.id) == "string"
            and RulePolicy.allow_rule(rule, ctx) then
            local copy = {}
            for key, value in pairs(rule) do
                copy[key] = value
            end
            copy.weight = RulePolicy.rule_weight(rule, ctx)
            copy.allowed = true
            prepared[#prepared + 1] = copy
        end
    end
    return prepared
end

-- The one selection entry used for normal, forced, and player-reroll rule
-- choices. Expected return:
--   { main_rule_id = "DA_FamSkillItem_XXXX", partner_rule_id = "..." or nil }
function RulePolicy.select_rule_pair(candidates, ctx)
    local result = rule_selection.select_pair(candidates, {
        weight_getter = function(rule)
            if rule.weight ~= nil then
                return rule.weight
            end
            return RulePolicy.rule_weight(rule, ctx)
        end,
        partner_probability = function(main_rule_id)
            return RulePolicy.partner_probability(ctx, main_rule_id)
        end,
        rng = ctx and ctx.rng or nil,
    })
    if result == nil or result.main == nil then
        return nil
    end
    return {
        main_rule_id = result.main.id,
        partner_rule_id = result.partner and result.partner.id or nil,
    }
end

return RulePolicy
