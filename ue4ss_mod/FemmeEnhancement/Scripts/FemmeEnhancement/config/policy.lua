-- User-editable policy and 3rdeye gate.
--
-- Return value contract:
--   choose_with_3rdeye(obs) / choose_blind(obs) return an option.index (0-based).
--
-- The default implementations below use a rule-aware weighted strategy. The
-- numeric tuning is intentionally kept near the relevant helper so a custom
-- policy can override it without touching observation/decision plumbing.

local config = require("FemmeEnhancement.config.settings")

local Policy = {}

-- Glass-selection strategy tuning. These are strategy constants, not rule
-- selection weights; edit them directly if you want to change the feel.
local BLIND_LOW_ALCOHOL_RATIO = 0.30
local BLIND_LOW_ALCOHOL_CAP = 40
-- Blind selection weights indexed by player_card_count + 1. Low alcohol
-- prefers more-manipulated (probably stronger) glasses while keeping 0 and 1
-- close; outside the low band the preference is reversed, with 0 and 1 again
-- close and 2+ falling off quickly.
local BLIND_LOW_WEIGHTS = { 2.0, 2.2, 4.0, 6.0, 8.0 }
local BLIND_HIGH_WEIGHTS = { 5.0, 4.5, 2.5, 1.0, 0.4 }
local THIRD_EYE_LIGHT_ABV = 5
local THIRD_EYE_LIGHT_WEIGHT = 0.25
local THIRD_EYE_DESIRED_ABV = 5
local THIRD_EYE_FAR_HIGHER_WEIGHT = 0.48
local THIRD_EYE_INVERTED_HIGH_WEIGHT = 2
local THIRD_EYE_REVERSAL_CHANCE = 0.20
local gate_random = function()
    return math.random()
end

-- Check whether one specific Femme rule is currently active in this observation.
-- Works with both the blind and 3rdeye observation structures.
function Policy.is_rule_active(obs, rule_id)
    local rules = obs and obs.rules
    local active_ids = rules and rules.active_ids or {}
    for _, active_id in ipairs(active_ids) do
        if active_id == rule_id then
            return true
        end
    end
    return false
end

local function drunk_ratio(drinker)
    if type(drinker) ~= "table" then
        return nil
    end
    local alcohol = tonumber(drinker.alcohol)
    local max_alcohol = tonumber(drinker.max)
    if alcohol == nil or max_alcohol == nil or max_alcohol <= 0 then
        return nil
    end
    return alcohol / max_alcohol
end

local function base_gate_allows(blind_obs)
    local rulelist = (blind_obs.rules and blind_obs.rules.active_ids) or {}
    if #rulelist > 0 then
        return true
    end

    local turn_count = tonumber(blind_obs.turn) or 0
    local time_limit = tonumber(config.limit and config.limit.the_3rd_eye_time_limit) or 0
    if turn_count >= time_limit then
        return true
    end

    local goddess_status = drunk_ratio(blind_obs.goddess)
    local player_status = drunk_ratio(blind_obs.player)
    local ratio_limit = tonumber(config.limit and config.limit.the_3rd_eye_drunk_ratio_limit) or 0

    if goddess_status ~= nil and player_status ~= nil
        and goddess_status >= player_status then
        return true
    end
    if goddess_status ~= nil and goddess_status >= ratio_limit then
        return true
    end
    return false
end

local third_eye_gate = {
    last_turn = nil,
    last_round = nil,
    last_result = nil,
    streak = 0,
}

-- Useful for offline tests or a manual reset.
function Policy.reset_3rdeye_gate()
    third_eye_gate.last_turn = nil
    third_eye_gate.last_round = nil
    third_eye_gate.last_result = nil
    third_eye_gate.streak = 0
end

-- Decide whether the current turn may use the 3rd-eye observation.
-- The argument is the BLIND observation, so this gate cannot inspect hidden contents.
-- The bridge evaluates this gate once when the player enters the glass-selection
-- phase (after the card phase ends) and reuses the cached result at the later
-- Goddess commit.
--
-- Consecutive-turn restriction:
--   config.limit.the_3rd_eye_restrict = x
-- forbids a run of x consecutive enabled turns. The blocked turn resets the
-- streak, so the following turn can be enabled again. Values <= 0 disable it.
function Policy.allow_3rdeye(blind_obs)
    local turn = tonumber(blind_obs.turn) or 0
    local round = tonumber(blind_obs.round) or 0

    -- The commit hook should make one decision per turn, but cache a repeated
    -- call for the same turn so it cannot consume the streak twice.
    if third_eye_gate.last_turn == turn and third_eye_gate.last_round == round
        and third_eye_gate.last_result ~= nil then
        return third_eye_gate.last_result
    end

    -- A skipped turn (for example a forced single-glass turn) breaks the run.
    if third_eye_gate.last_turn ~= nil
        and turn ~= third_eye_gate.last_turn + 1 then
        third_eye_gate.streak = 0
    end

    local base_allowed = base_gate_allows(blind_obs)
    local restrict = tonumber(config.limit and config.limit.the_3rd_eye_restrict) or 0
    local allowed = false

    -- Hard consecutive-turn limit: once the current run is at the cap, this
    -- turn is off regardless of the base decision or the random reversal.
    local hard_blocked = restrict > 0
        and third_eye_gate.streak >= restrict - 1
    if hard_blocked then
        allowed = false
    else
        allowed = base_allowed
        local reversal_roll = gate_random()
        if type(reversal_roll) == "number"
            and reversal_roll < THIRD_EYE_REVERSAL_CHANCE then
            allowed = not allowed
        end
    end

    if restrict <= 0 then
        third_eye_gate.streak = 0
    elseif allowed then
        third_eye_gate.streak = third_eye_gate.streak + 1
    else
        third_eye_gate.streak = 0
    end

    third_eye_gate.last_turn = turn
    third_eye_gate.last_round = round
    third_eye_gate.last_result = allowed
    return allowed
end

local function number(value, fallback)
    local result = tonumber(value)
    if result == nil then
        return fallback
    end
    return result
end

local function rule_active(obs, rule_id)
    return Policy.is_rule_active(obs, rule_id)
end

local function drink_multiplier(obs)
    local double = rule_active(obs, "DA_FamSkillItem_0001")
    local triple = rule_active(obs, "DA_FamSkillItem_0002")
    if double and triple then
        return 5
    elseif double then
        return 2
    elseif triple then
        return 3
    end
    return 1
end

-- The game scales the live drink value before the glass is chosen for
-- Double/Triple. Be conservative and only apply the rule multiplier when the
-- option exposes a default ABV that differs from the live current ABV.
local function rule_scaled_abv(obs, option)
    local current = number(option.effective_abv, number(option.base_abv, 0))
    local multiplier = drink_multiplier(obs)
    if multiplier > 1 then
        local base = tonumber(option.base_abv)
        local default_abv = tonumber(option.default_abv)
        local already_scaled = false
        if base ~= nil and default_abv ~= nil and default_abv ~= 0 then
            already_scaled = math.abs((base / default_abv) - multiplier) < 0.05
        end
        if not already_scaled then
            return current * multiplier
        end
    end
    return current
end

local function inverted_rule_active(obs)
    return rule_active(obs, "DA_FamSkillItem_0013")
end

local function projected_alcohol(obs, option)
    local abv = rule_scaled_abv(obs, option)
    local current = number(obs.goddess and obs.goddess.alcohol, 0)
    if inverted_rule_active(obs) then
        return current - abv
    end
    return current + abv
end

local function busts_from(obs, option)
    local max_alcohol = number(obs.goddess and obs.goddess.max, 0)
    if max_alcohol <= 0 then
        return false
    end
    return projected_alcohol(obs, option) >= max_alcohol
end

local function weighted_pick(entries, rng)
    local total = 0
    for _, entry in ipairs(entries) do
        entry.weight = math.max(0, number(entry.weight, 0))
        total = total + entry.weight
    end
    if total <= 0 then
        return entries[1]
    end
    local roll = rng()
    if type(roll) ~= "number" then
        roll = 0
    end
    if roll < 0 then
        roll = 0
    elseif roll >= 1 then
        roll = 0.999999999
    end
    local target = roll * total
    local accumulated = 0
    local last_positive = entries[1]
    for _, entry in ipairs(entries) do
        if entry.weight > 0 then
            last_positive = entry
            accumulated = accumulated + entry.weight
            if target < accumulated then
                return entry
            end
        end
    end
    return last_positive
end

local function choose(entries, rng)
    if #entries == 0 then
        return nil
    end
    local picked = weighted_pick(entries, rng)
    return picked and picked.option and picked.option.index or nil
end

local function blind_count_weight(count, low_alcohol)
    local index = math.floor(math.max(0, count)) + 1
    local table = low_alcohol and BLIND_LOW_WEIGHTS or BLIND_HIGH_WEIGHTS
    if index <= #table then
        return table[index]
    end
    return table[#table]
end

-- Strategy state is kept externally so tests (and custom policies) can make
-- the weighted choice deterministic without changing the public policy API.
local strategy_random = function()
    return math.random()
end

function Policy.set_random(fn)
    strategy_random = type(fn) == "function" and fn or function() return math.random() end
end

function Policy.set_gate_random(fn)
    -- Injectable RNG for the 3rdeye reversal roll (separate from glass weights).
    gate_random = type(fn) == "function" and fn or function()
        return math.random()
    end
end

function Policy.choose_blind(obs)
    local options = obs and obs.options or {}
    if #options == 0 then
        return nil
    end
    local max_alcohol = number(obs and obs.goddess and obs.goddess.max, 0)
    local alcohol = number(obs and obs.goddess and obs.goddess.alcohol, 0)
    local low_limit = math.min(BLIND_LOW_ALCOHOL_CAP, max_alcohol * BLIND_LOW_ALCOHOL_RATIO)
    local entries = {}
    for _, option in ipairs(options) do
        local count = math.max(0, number(option.player_card_count, 0))
        local weight
        local low_alcohol = alcohol <= low_limit
        weight = blind_count_weight(count, low_alcohol)
        entries[#entries + 1] = { option = option, weight = weight }
    end
    return choose(entries, strategy_random)
end

function Policy.choose_with_3rdeye(obs)
    local options = obs and obs.options or {}
    if #options == 0 then
        return nil
    end
    local light_abv = THIRD_EYE_LIGHT_ABV
    local light_weight = THIRD_EYE_LIGHT_WEIGHT
    local desired_abv = THIRD_EYE_DESIRED_ABV
    local far_higher_weight = THIRD_EYE_FAR_HIGHER_WEIGHT
    local inverted = inverted_rule_active(obs)
    local inverted_high_weight = THIRD_EYE_INVERTED_HIGH_WEIGHT
    local safe_entries = {}
    for _, option in ipairs(options) do
        local abv = rule_scaled_abv(obs, option)
        local weight = 1
        local distance = math.abs(abv - desired_abv)
        if abv < light_abv then
            weight = light_weight
        elseif abv <= desired_abv then
            weight = 1 + 0.5 / (1 + distance)
        else
            -- Higher ABV is less attractive when the goal is survival, but
            -- stays possible as a low-probability outcome. Weight declines
            -- smoothly from the desired glass; small differences remain
            -- meaningfully more likely than extreme ones.
            weight = 1 / (1 + (abv - desired_abv) * far_higher_weight)
        end
        if inverted then
            if abv < light_abv then
                weight = light_weight
            else
                -- Under Demon's Decree the usual risk direction is inverted:
                -- a high ABV lowers the Goddess's alcohol, so prefer strong
                -- glasses while still keeping some randomness.
                weight = weight + abv * inverted_high_weight
            end
        end
        local entry = { option = option, weight = weight }
        if not busts_from(obs, option) then
            safe_entries[#safe_entries + 1] = entry
        end
    end
    -- Preserve the existing safety invariant: never choose a busting glass
    -- when at least one non-busting glass exists. If all glasses bust, choose
    -- the one with the lowest projected alcohol instead of gambling.
    if #safe_entries > 0 then
        return choose(safe_entries, strategy_random)
    end
    local best_option = nil
    local best_projected = nil
    for _, option in ipairs(options) do
        local projected = projected_alcohol(obs, option)
        if best_projected == nil or projected < best_projected
            or (projected == best_projected and option.index < best_option.index) then
            best_option = option
            best_projected = projected
        end
    end
    return best_option and best_option.index or nil
end

Policy._test = {
    rule_scaled_abv = rule_scaled_abv,
    projected_alcohol = projected_alcohol,
    busts_from = busts_from,
    drink_multiplier = drink_multiplier,
    blind_count_weight = blind_count_weight,
}

return Policy
