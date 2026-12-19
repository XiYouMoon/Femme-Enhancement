-- Builds the two policy-facing observation structures.
--
-- Information boundary:
--   BLIND observation knows:
--     - the pre-shuffle dealt drink multiset (no position mapping),
--     - for each option: index, screen position, and player_sees only,
--     - public drinker/rule state.
--   It never receives drink_id/base_abv/effective_abv for any glass, including
--   glasses that are visible to the player.
--
--   3RDEYE observation additionally receives every option's true current contents.
--
-- Policy code only ever sees these plain Lua tables, never live Unreal glass objects.

local U = require("FemmeEnhancement.ue_util")

local O = {}

local function copy_public(obs, public)
    public = public or {}
    obs.goddess = U.deep_copy(public.goddess or {})
    obs.player = U.deep_copy(public.player or {})
    obs.rules = U.deep_copy(public.rules or {})
    obs.coins = public.coins or 0
    obs.lives = public.lives or 0
    obs.max_lives = public.max_lives or 0
    obs.round = public.round or 0
    obs.turn = public.turn or 0
end

-- Strictly content-free option projection. Keep this whitelist small.
local function blind_option(candidate)
    return {
        index = candidate.index,
        position = candidate.position,
        player_sees = candidate.player_sees == true,
        player_card_count = tonumber(candidate.player_card_count) or 0,
    }
end

local function the_3rd_eye_option(candidate)
    return {
        index = candidate.index,
        position = candidate.position,
        player_sees = candidate.player_sees == true,
        player_card_count = tonumber(candidate.player_card_count) or 0,
        drink_id = candidate.drink_id,
        base_abv = candidate.base_abv,
        multiplier = candidate.multiplier,
        effective_abv = candidate.effective_abv,
        is_special = candidate.is_special == true,
        tp = candidate.tp,
        default_abv = candidate.default_abv,
    }
end

function O.build_blind(candidates, table_multiset, public)
    local options = {}
    for i, candidate in ipairs(candidates or {}) do
        options[i] = blind_option(candidate)
    end

    local obs = {
        mode = "blind",
        options = options,
        table_multiset = U.deep_copy(table_multiset or {}),
    }
    copy_public(obs, public)
    return obs
end

function O.build_3rdeye(candidates, table_multiset, public)
    local options = {}
    for i, candidate in ipairs(candidates or {}) do
        options[i] = the_3rd_eye_option(candidate)
    end

    local obs = {
        mode = "3rdeye",
        options = options,
        table_multiset = U.deep_copy(table_multiset or {}),
    }
    copy_public(obs, public)
    return obs
end

return O
