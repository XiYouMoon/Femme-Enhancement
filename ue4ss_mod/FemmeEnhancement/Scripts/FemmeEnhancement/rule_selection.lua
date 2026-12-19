-- Pure weighted selection helpers for Femme rules.
--
-- This module has no UE dependencies so it can be tested offline. Candidate
-- records are plain Lua tables with an `id` field; the caller supplies weights
-- and optionally an RNG returning values in [0, 1).

local M = {}

local function positive_weight(value)
    local number = tonumber(value)
    if number == nil or number ~= number or number <= 0 then
        return 0
    end
    return number
end

local function random_value(rng)
    if type(rng) == "function" then
        local value = rng()
        if type(value) == "number" and value >= 0 then
            return value
        end
        return 0
    end
    return math.random()
end

local function weight_of(candidate, weight_getter)
    if type(candidate) ~= "table" then
        return 0
    end
    if type(weight_getter) == "function" then
        return positive_weight(weight_getter(candidate))
    end
    return positive_weight(candidate.weight)
end

-- Pick one candidate using positive weights. Returns nil when no candidate has
-- a positive weight.
function M.weighted_pick(candidates, weight_getter, rng)
    local total = 0
    local weights = {}
    for index, candidate in ipairs(candidates or {}) do
        local weight = weight_of(candidate, weight_getter)
        weights[index] = weight
        if weight > 0 then
            total = total + weight
        end
    end
    if total <= 0 then
        return nil
    end

    local target = random_value(rng) * total
    local accumulated = 0
    local last_positive = nil
    for index, candidate in ipairs(candidates or {}) do
        local weight = weights[index] or 0
        if weight > 0 then
            last_positive = candidate
            accumulated = accumulated + weight
            if target < accumulated then
                return candidate
            end
        end
    end
    -- Guard against an RNG that returns exactly 1.0.
    return last_positive
end

function M.should_include_partner(probability, rng)
    local chance = tonumber(probability)
    if chance == nil or chance <= 0 then
        return false
    end
    if chance >= 1 then
        return true
    end
    return random_value(rng) < chance
end

-- Select a main rule and (with the supplied probability) a partner rule.
-- `partner_probability` may be a number or function(main_id) -> number.
function M.select_pair(candidates, options)
    options = options or {}
    local rng = options.rng
    local weight_getter = options.weight_getter
    local main = M.weighted_pick(candidates, weight_getter, rng)
    if main == nil then
        return nil
    end

    local probability = options.partner_probability
    if type(probability) == "function" then
        probability = probability(main.id)
    end
    if not M.should_include_partner(probability, rng) then
        return { main = main, partner = nil }
    end

    local remaining = {}
    for _, candidate in ipairs(candidates or {}) do
        if candidate.id ~= main.id then
            remaining[#remaining + 1] = candidate
        end
    end
    local partner = M.weighted_pick(
        remaining,
        options.partner_weight_getter or weight_getter,
        rng
    )
    return { main = main, partner = partner }
end

-- Validate/merge a provider or model selection against the candidate IDs.
--
-- Selection tables use:
--   main_rule_id    -> string (optional; omitted means the default main)
--   partner_rule_id -> string, false, or "" (false/"" explicitly clears the
--                      partner; omitted means the default partner)
-- Omitted fields keep the program default. A non-empty invalid ID, a partner
-- equal to the main rule, or a malformed table fails validation.
function M.normalize_selection(decision, candidates, default_pair)
    if type(decision) ~= "table" then
        return nil, "selection decision must be a table"
    end

    local allowed = {}
    for _, candidate in ipairs(candidates or {}) do
        if type(candidate) == "table" and type(candidate.id) == "string" then
            allowed[candidate.id] = true
        end
    end

    local main_id = decision.main_rule_id
    if main_id == nil then
        main_id = default_pair and default_pair.main_rule_id
    end
    if type(main_id) ~= "string" or main_id == "" or not allowed[main_id] then
        return nil, "invalid or missing main rule"
    end

    local has_partner_field = decision.partner_rule_id ~= nil
    local partner_id
    if has_partner_field then
        if decision.partner_rule_id == false or decision.partner_rule_id == "" then
            partner_id = nil
        elseif type(decision.partner_rule_id) == "string" then
            if not allowed[decision.partner_rule_id] then
                return nil, "invalid partner rule"
            end
            partner_id = decision.partner_rule_id
        else
            return nil, "invalid partner rule value"
        end
    else
        partner_id = default_pair and default_pair.partner_rule_id
        if partner_id ~= nil then
            if type(partner_id) ~= "string" or not allowed[partner_id] then
                return nil, "invalid default partner rule"
            end
            -- A main-only override may collide with the old default partner.
            -- In that case drop the old partner rather than reject the main
            -- override; an explicitly selected conflicting partner still fails.
            if partner_id == main_id then
                partner_id = nil
            end
        end
    end

    if partner_id == main_id then
        return nil, "partner rule equals main rule"
    end

    return {
        main_rule_id = main_id,
        partner_rule_id = partner_id,
    }
end

return M
