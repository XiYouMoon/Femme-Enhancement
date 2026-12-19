-- Timer helpers for UE4SS v4.
--
-- LoopInGameThreadWithDelay creates a repeating timer and keeps firing until
-- CancelDelayedAction(handle) is called. The callback's return value is not a
-- reliable stop signal. One-shot work must use ExecuteInGameThreadWithDelay.
-- Treating LoopInGameThreadWithDelay like the old LoopAsync caused delayed
-- intro starts to repeat every delay interval.

local M = {}

local function to_ms(delay_ms)
    local value = tonumber(delay_ms) or 0
    if value < 0 then
        value = 0
    end
    local rounded = math.floor(value + 0.5)
    return math.tointeger(rounded) or 0
end

function M.available()
    return type(ExecuteInGameThreadWithDelay) == "function"
        or type(LoopInGameThreadWithDelay) == "function"
end

function M.after(delay_ms, callback)
    local ms = to_ms(delay_ms)
    if type(ExecuteInGameThreadWithDelay) == "function" then
        local ok, handle = pcall(ExecuteInGameThreadWithDelay, ms, callback)
        if ok then
            return handle
        end
    end

    -- Legacy fallback. The guard makes the callback run only once even though
    -- LoopInGameThreadWithDelay itself may keep invoking it.
    if type(LoopInGameThreadWithDelay) == "function" then
        local fired = false
        return LoopInGameThreadWithDelay(ms, function()
            if fired then
                return
            end
            fired = true
            callback()
        end)
    end

    callback()
    return nil
end

return M
