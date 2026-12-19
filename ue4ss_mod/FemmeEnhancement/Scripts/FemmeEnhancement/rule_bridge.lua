-- Lightweight decision bridge for rule force/selection decisions.
--
-- The program supplies a default. A registered provider (or a one-shot queued
-- override) may replace it. The bridge is intentionally pure Lua so it can be
-- tested offline and reused by an MCP adapter in the same UE4SS Lua state.

local M = {}

local provider = nil
local pending = {}
local last_plan = nil
local sequence = 0
local logger = nil

local function log(message)
    if type(logger) == "function" then
        pcall(logger, message)
    end
end

local function deep_copy(value, seen)
    if type(value) ~= "table" then
        return value
    end
    seen = seen or {}
    if seen[value] then
        return seen[value]
    end
    local copy = {}
    seen[value] = copy
    for key, item in pairs(value) do
        copy[deep_copy(key, seen)] = deep_copy(item, seen)
    end
    return copy
end

local function decide_function(candidate)
    if type(candidate) == "function" then
        return candidate
    end
    if type(candidate) == "table" and type(candidate.decide) == "function" then
        return candidate.decide
    end
    return nil
end

function M.set_logger(fn)
    logger = fn
end

function M.register_provider(candidate)
    if decide_function(candidate) == nil then
        log("rule bridge: provider must be a function or have a decide method")
        return false
    end
    provider = candidate
    return true
end

function M.clear_provider()
    provider = nil
end

-- Queue a one-shot override for the next matching decision event.
function M.submit_override(event, decision)
    if type(event) ~= "string" or decision == nil then
        return false
    end
    pending[event] = pending[event] or {}
    pending[event][#pending[event] + 1] = decision
    return true
end

function M.clear_overrides(event)
    if event ~= nil then
        pending[event] = nil
    else
        pending = {}
    end
end

function M.get_last_plan()
    return deep_copy(last_plan)
end

function M.reset()
    provider = nil
    pending = {}
    last_plan = nil
    sequence = 0
end

local function normalized(candidate, event, context, default, normalize)
    if normalize == nil then
        if type(candidate) == "table" then
            return deep_copy(candidate), nil
        end
        return nil, "override is not a table"
    end
    local ok, result, err = pcall(normalize, candidate, deep_copy(context), deep_copy(default))
    if not ok then
        return nil, "decision normalizer failed"
    end
    if result == nil then
        return nil, err or "override rejected"
    end
    return result, nil
end

-- Resolve one decision.
--
-- Priority: one-shot pending override -> provider -> program default.
-- The normalizer must return a table/boolean-style decision table or nil plus
-- an error string. Provider/normalizer failures fall back to the program
-- default. A provided-but-invalid queued override also falls back to the
-- program default rather than asking the provider.
function M.resolve(event, context, default, normalize)
    sequence = sequence + 1
    local default_copy = deep_copy(default)
    local context_copy = deep_copy(context)
    local applied = deep_copy(default)
    local source = "program"

    local queue = pending[event]
    local handled_pending = false
    if type(queue) == "table" and #queue > 0 then
        handled_pending = true
        local candidate = table.remove(queue, 1)
        local result, err = normalized(candidate, event, context_copy, default_copy, normalize)
        if result ~= nil then
            applied = result
            source = "override"
        else
            log(string.format("rule bridge: invalid queued override for %s: %s", event, tostring(err)))
        end
    end

    if not handled_pending and decide_function(provider) ~= nil then
        local decide = decide_function(provider)
        local ok, candidate = pcall(decide, event, deep_copy(context_copy), deep_copy(default_copy))
        if not ok then
            log(string.format("rule bridge: provider failed for %s: %s", event, tostring(candidate)))
        elseif candidate ~= nil then
            local result, err = normalized(candidate, event, context_copy, default_copy, normalize)
            if result ~= nil then
                applied = result
                source = "provider"
            else
                log(string.format("rule bridge: invalid provider decision for %s: %s", event, tostring(err)))
            end
        end
    end

    last_plan = {
        event = event,
        context = context_copy,
        default = default_copy,
        applied = deep_copy(applied),
        source = source,
        sequence = sequence,
    }
    return deep_copy(applied), source, deep_copy(last_plan)
end

return M
