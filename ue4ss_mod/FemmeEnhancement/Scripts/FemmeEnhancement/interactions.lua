-- Per-glass count of player card observations/modifications in the current deal.
--
-- One combined counter is maintained per glass:
--   * Check: each glass opened by one Check activation gets +1 exactly once,
--     including extra glasses opened by the same Check.
--   * Target-glass modifier cards: the targeted glass gets +1 per commit.
--
-- The tracker is reset by main.lua when a new deal starts.

local U = require("FemmeEnhancement.ue_util")

local T = {}
T.__index = T

function T.new()
    return setmetatable({
        counts = {},
        check_depth = 0,
        check_seen = {},
    }, T)
end

function T:reset()
    self.counts = {}
    self.check_depth = 0
    self.check_seen = {}
end

function T:get(glass)
    local key = U.object_key(glass)
    if key == nil then
        return 0
    end
    return self.counts[key] or 0
end

function T:increment(glass)
    local key = U.object_key(glass)
    if key == nil then
        return
    end
    self.counts[key] = (self.counts[key] or 0) + 1
end

-- Called when the Check target sub-ability activates.
function T:begin_check()
    if self.check_depth == 0 then
        self.check_seen = {}
    end
    self.check_depth = self.check_depth + 1
end

-- Called when the Check target sub-ability ends or is cancelled.
function T:end_check()
    if self.check_depth > 0 then
        self.check_depth = self.check_depth - 1
    end
    if self.check_depth == 0 then
        self.check_seen = {}
    end
end

-- Called after ABCS_Glass:OpenToPlayer. During an active Check, each distinct
-- glass opened by that Check contributes exactly one observation count.
function T:on_glass_opened(glass)
    if self.check_depth <= 0 then
        return
    end
    local key = U.object_key(glass)
    if key == nil or self.check_seen[key] then
        return
    end
    self.check_seen[key] = true
    self.counts[key] = (self.counts[key] or 0) + 1
end

return T
