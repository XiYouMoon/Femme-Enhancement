-- Player-facing settings.
--
-- Only values that players are expected to tune live here: gameplay limits and
-- rule feature switches. Rule weights live in config/weight.lua; class paths,
-- logging/debug switches, UI layout, 3rd-eye dialogue and other presentation
-- content are in FemmeEnhancement/config/defaults.lua.

local config = require("FemmeEnhancement.config.defaults")

-- Options to change the mod even harder or easier.

config.limit = {
    the_3rd_eye_drunk_ratio_limit = 0.3,
    -- From this turn onward, 3rdeye is forced on (unless the consecutive-turn
    -- restriction blocks it for that turn).
    the_3rd_eye_time_limit = 12,

    -- A run of this many consecutive 3rdeye-enabled turns is forbidden.
    -- Example: 2 allows at most 1 enabled turn in a row; 3 allows at most 2.
    -- <= 0 disables this restriction.
    the_3rd_eye_restrict = 4,

    -- When the Goddess's current alcohol / max_alcohol ratio is greater than
    -- or equal to this value, the rule system forces a rule proposal even when
    -- the normal rule gauge is not full.
    Rule_regardless_of_turn = 0.4,
}

-- Femme rule feature switches. Weights and probabilities live in weight.lua.
-- The force hook still asks RulePolicy.should_force_proposal unless enabled is
-- false. Set selection_enabled to false to leave native rule selection unchanged;
-- set force_enabled to false to disable proposal forcing independently.
config.rules.enabled = true
config.rules.selection_enabled = true
config.rules.force_enabled = true

return config
