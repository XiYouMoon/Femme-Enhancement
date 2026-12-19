-- Extensible Femme-rule framework.
--
-- First-version scope: registration, rule DataAsset field overrides, effect
-- plugin installation, and rule lifecycle event dispatch. No concrete rule
-- behavior changes or custom cards are registered by default.

local F = {}

local custom_rules = {}
local custom_rules_by_id = {}
local field_overrides = {}
local effects = {}
local effects_by_id = {}
local handlers = {}
local install_env = nil
local logger = nil

local function log(message)
    if type(logger) == "function" then
        pcall(logger, message)
    end
end

function F.set_logger(fn)
    logger = fn
end

function F.reset()
    custom_rules = {}
    custom_rules_by_id = {}
    field_overrides = {}
    effects = {}
    effects_by_id = {}
    handlers = {}
    install_env = nil
end

function F.register_rule(spec)
    if type(spec) ~= "table" or type(spec.id) ~= "string"
        or spec.id == "" then
        log("rule framework: rule spec needs a non-empty string id")
        return false
    end
    if custom_rules_by_id[spec.id] ~= nil then
        log("rule framework: duplicate rule id " .. spec.id)
        return false
    end
    custom_rules_by_id[spec.id] = spec
    custom_rules[#custom_rules + 1] = spec
    return true
end

function F.get_custom_rules()
    local out = {}
    for index, spec in ipairs(custom_rules) do
        out[index] = spec
    end
    return out
end

function F.get_rule_definition(rule_id)
    return custom_rules_by_id[rule_id]
end

function F.register_field_override(rule_id, fields)
    if type(rule_id) ~= "string" or rule_id == ""
        or type(fields) ~= "table" then
        log("rule framework: field override requires rule_id and a field table")
        return false
    end
    local current = field_overrides[rule_id] or {}
    for field, value in pairs(fields) do
        current[field] = value
    end
    field_overrides[rule_id] = current
    return true
end

function F.get_field_overrides(rule_id)
    local current = field_overrides[rule_id]
    local out = {}
    if current ~= nil then
        for fields, value in pairs(current) do
            out[fields] = value
        end
    end
    return out
end

function F.apply_field_overrides(asset, rule_id)
    if asset == nil then
        return 0, "missing rule asset"
    end
    local fields = field_overrides[rule_id]
    if fields == nil then
        return 0
    end
    local applied = 0
    for field, value in pairs(fields) do
        local ok = pcall(function()
            asset[field] = value
        end)
        if ok then
            applied = applied + 1
        else
            log(string.format(
                "rule framework: failed to override %s.%s",
                tostring(rule_id),
                tostring(field)
            ))
        end
    end
    return applied
end

function F.register_effect(spec)
    if type(spec) ~= "table" or type(spec.id) ~= "string"
        or spec.id == "" then
        log("rule framework: effect spec needs a non-empty string id")
        return false
    end
    if effects_by_id[spec.id] ~= nil then
        log("rule framework: duplicate effect id " .. spec.id)
        return false
    end
    if spec.install ~= nil and type(spec.install) ~= "function" then
        log("rule framework: effect install must be a function")
        return false
    end
    effects_by_id[spec.id] = spec
    effects[#effects + 1] = spec
    if install_env ~= nil and not spec._installed then
        F._install_effect(spec)
    end
    return true
end

function F.on(event, handler)
    if type(event) ~= "string" or type(handler) ~= "function" then
        return false
    end
    handlers[event] = handlers[event] or {}
    handlers[event][#handlers[event] + 1] = handler
    return true
end

function F._install_effect(spec)
    if spec == nil or spec._installed then
        return true
    end
    spec._install_attempted = true
    if install_env == nil then
        return false
    end
    spec._env = install_env
    if spec.install ~= nil then
        local ok, err = pcall(spec.install, install_env)
        if not ok then
            log(string.format(
                "rule framework: effect %s install failed: %s",
                tostring(spec.id),
                tostring(err)
            ))
            return false
        end
    end
    spec._installed = true
    return true
end

function F.install_effects(env)
    install_env = env or install_env
    if install_env == nil then
        return false
    end
    for _, spec in ipairs(effects) do
        F._install_effect(spec)
    end
    return true
end

function F.uninstall_effect(effect_id)
    local spec = effects_by_id[effect_id]
    if spec == nil then
        return false
    end
    if spec._installed and type(spec.uninstall) == "function" then
        local ok, err = pcall(spec.uninstall, spec._env)
        if not ok then
            log(string.format(
                "rule framework: effect %s uninstall failed: %s",
                tostring(spec.id),
                tostring(err)
            ))
            return false
        end
    end
    spec._installed = false
    return true
end

-- Events currently used by rule_control:
--   rule_selected {main_rule_id, partner_rule_id, cause, source}
--   rule_applied  {added = {...}, active_rule_ids = {...}}
--   rule_removed  {removed = {...}, active_rule_ids = {...}}
function F.emit(event, payload)
    if type(event) ~= "string" then
        return
    end
    for _, spec in ipairs(effects) do
        if spec._installed then
            local callback = spec["on_" .. event]
            if type(callback) == "function" then
                local ok, err = pcall(callback, payload, spec._env)
                if not ok then
                    log(string.format(
                        "rule framework: effect %s callback %s failed: %s",
                        tostring(spec.id),
                        tostring(event),
                        tostring(err)
                    ))
                end
            end
        end
    end
    for _, handler in ipairs(handlers[event] or {}) do
        local ok, err = pcall(handler, payload)
        if not ok then
            log(string.format(
                "rule framework: %s handler failed: %s",
                tostring(event),
                tostring(err)
            ))
        end
    end
end

return F
