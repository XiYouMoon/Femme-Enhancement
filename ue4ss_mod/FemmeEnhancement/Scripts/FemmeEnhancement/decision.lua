-- Pure representation of the decision tree:
--
--   1. forced (only one legal plan)       -> no policy call
--   2. this turn allows 3rdeye            -> 3rdeye observation -> choose_with_3rdeye
--   3. otherwise                          -> blind observation -> choose_blind
--
-- This module has no UE dependencies and is covered by tests/test_decision.lua.

local observations = require("FemmeEnhancement.observations")

local D = {}

local function option_exists(obs, index)
    if type(index) ~= "number" then
        return false
    end
    for _, option in ipairs(obs.options or {}) do
        if option.index == index then
            return true
        end
    end
    return false
end

-- Evaluate only the 3rdeye gate for this turn. The bridge calls this when the
-- player enters the glass-selection phase so the UI can react immediately;
-- the later decision.choose() call reuses the same per-turn cached result.
function D.evaluate_the_3rd_eye(ctx, policy_module)
    if ctx == nil then
        return false, "missing_context"
    end
    if policy_module == nil then
    policy_module = require("FemmeEnhancement.config.policy")
    end
    local blind_obs = observations.build_blind(
        ctx.candidates,
        ctx.table_multiset,
        ctx.public
    )
    local ok_gate, gate_result = pcall(policy_module.allow_3rdeye, blind_obs)
    if not ok_gate then
        return false, "allow_3rdeye_error: " .. tostring(gate_result)
    end
    return gate_result == true, nil
end

-- ctx = {
--   forced = boolean,
--   candidates = <game_reader candidate records>,
--   table_multiset = <pre-shuffle drink multiset>,
--   public = <game_reader public context>,
-- }
--
-- Returns (index, mode, observation) on success.
-- Returns (nil, reason) when the bridge should leave the native choice untouched.
function D.choose(ctx, policy_module)
    if ctx == nil then
        return nil, "missing_context"
    end
    if ctx.forced == true then
        return nil, "forced"
    end
    if #(ctx.candidates or {}) == 0 then
        return nil, "no_candidates"
    end

    if policy_module == nil then
    policy_module = require("FemmeEnhancement.config.policy")
    end

    -- Build the blind view first. The 3rdeye gate only sees this view, so the gate
    -- itself cannot inspect hidden contents.
    local blind_obs = observations.build_blind(
        ctx.candidates,
        ctx.table_multiset,
        ctx.public
    )

    local ok_gate, gate_result = pcall(policy_module.allow_3rdeye, blind_obs)
    if not ok_gate then
        return nil, "allow_3rdeye_error: " .. tostring(gate_result)
    end

    local use_3rdeye = gate_result == true
    local mode = use_3rdeye and "3rdeye" or "blind"
    local obs
    if use_3rdeye then
        obs = observations.build_3rdeye(ctx.candidates, ctx.table_multiset, ctx.public)
    else
        obs = blind_obs
    end

    local chooser = use_3rdeye and policy_module.choose_with_3rdeye or policy_module.choose_blind
    if type(chooser) ~= "function" then
        return nil, "policy_missing_chooser"
    end

    local ok_choice, index = pcall(chooser, obs)
    if not ok_choice then
        return nil, "policy_error: " .. tostring(index)
    end
    if not option_exists(obs, index) then
        return nil, "invalid_choice"
    end

    return index, mode, obs
end

return D
