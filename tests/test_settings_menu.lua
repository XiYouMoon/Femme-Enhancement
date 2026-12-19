-- Offline tests for the optional ModSettingsMenu page integration.
-- Run independently: lua tests/test_settings_menu.lua

local source = debug.getinfo(1, "S").source
local test_path = source:sub(1, 1) == "@" and source:sub(2) or source
local test_dir = test_path:match("^(.*)[/\\][^/\\]+$") or "."
package.path = test_dir .. "/../ue4ss_mod/FemmeEnhancement/Scripts/?.lua;" .. package.path

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error(string.format(
            "%s: expected %s, got %s",
            message or "assertion",
            tostring(expected),
            tostring(actual)
        ), 2)
    end
end

local function assert_true(value, message)
    if not value then
        error(message or "assertion failed", 2)
    end
end

local config = require("FemmeEnhancement.config.settings")
local old = {
    ratio = config.limit.the_3rd_eye_drunk_ratio_limit,
    time = config.limit.the_3rd_eye_time_limit,
    restrict = config.limit.the_3rd_eye_restrict,
    pause = config.ui.the_3rd_eye_intro.pause_seconds,
    marker = config.ui.the_3rd_eye_marker.enabled,
    rule_enabled = config.rules.selection_enabled,
    rule_force_enabled = config.rules.force_enabled,
    partner = config.rules.partner_probability,
    weight_0001 = config.rules.weights["DA_FamSkillItem_0001"],
    weight_0014 = config.rules.weights["DA_FamSkillItem_0014"],
}

local fake_page = nil
local registrations = 0
local intro_cleared = false
package.loaded["FemmeEnhancement.first_use"] = {
    clear = function()
        intro_cleared = true
    end,
}
local saved_values = {
    ["eye_text_pause"] = 7,
    ["eye_marker_enabled"] = false,
    ["rule_partner_probability"] = 0.25,
}
local fake_msm = {
    register = function(spec)
        registrations = registrations + 1
        fake_page = {
            spec = spec,
            values = saved_values,
            statuses = {},
        }
        function fake_page:get(id)
            return self.values[id]
        end
        function fake_page:onChange(callback)
            self.change_callback = callback
        end
        function fake_page:setStatus(id, text, tone)
            self.statuses[id] = { text = text, tone = tone }
        end
        function fake_page:onButton(callback)
            self.button_callback = callback
        end
        function fake_page:flash(text, seconds)
            self.last_flash = { text = text, seconds = seconds }
        end
        return fake_page
    end,
}
package.loaded["ModSettingsMenu"] = fake_msm
package.loaded["FemmeEnhancement.settings_menu"] = nil

local settings_menu = require("FemmeEnhancement.settings_menu")
assert_equal(settings_menu.install(function() end), true, "settings menu install")
assert_equal(registrations, 1, "one page registration")
assert_true(fake_page.spec ~= nil, "page spec was sent")
assert_true(type(fake_page.change_callback) == "function", "change callback registered")

local rows_by_id = {}
for _, row in ipairs(fake_page.spec.rows) do
    if row.id ~= nil then
        rows_by_id[row.id] = row
    end
end
assert_true(rows_by_id["eye_ratio"] ~= nil, "3rdeye ratio row")
assert_true(rows_by_id["eye_text_voice_timeout"] ~= nil, "voice timeout row")
assert_true(rows_by_id["eye_marker_enabled"] ~= nil, "eye marker row")
assert_true(rows_by_id["reset_eye_first_use"] ~= nil, "reset 3rdeye intro button")
assert_true(rows_by_id["rule_force_threshold"] ~= nil, "rule force threshold row")
assert_true(rows_by_id["rule_force_enabled"] ~= nil, "rule force switch row")
assert_equal(rows_by_id["weight_0014"], nil, "rule weights are not in the menu")
assert_equal(rows_by_id["reroll_weight_0014"], nil, "reroll weights are not in the menu")
assert_equal(#fake_page.spec.rows < 40, true, "rule weight rows removed from page")

-- Saved menu values are applied as soon as the page registers.
assert_equal(config.ui.the_3rd_eye_intro.pause_seconds, 7, "saved intro pause applied")
assert_equal(config.ui.the_3rd_eye_marker.enabled, false, "saved marker switch applied")
assert_equal(config.rules.partner_probability, 0.25, "saved partner probability applied")

-- Runtime changes from the menu update the shared config table directly.
fake_page.change_callback("eye_text_voice_timeout", 22)
assert_equal(config.ui.the_3rd_eye_intro.native_voice_timeout_seconds, 22, "voice timeout updates live")
fake_page.change_callback("rule_selection_enabled", false)
assert_equal(config.rules.selection_enabled, false, "rule selection switch updates live")
fake_page.change_callback("rule_force_enabled", false)
assert_equal(config.rules.force_enabled, false, "rule force switch updates live")
fake_page.change_callback("rule_force_threshold", 0.75)
assert_equal(config.limit.Rule_regardless_of_turn, 0.75, "rule force threshold updates live")
fake_page.change_callback("eye_marker_enabled", true)
assert_equal(config.ui.the_3rd_eye_marker.enabled, true, "marker switch updates config")
assert_equal(fake_page.statuses["eye_marker_enabled"].text, "restart_required", "marker switch shows restart indicator")

local reset_handler_called = false
settings_menu.set_eye_first_use_reset_handler(function()
    reset_handler_called = true
end)
fake_page.button_callback("reset_eye_first_use")
assert_equal(intro_cleared, true, "reset button clears the first-use marker")
assert_equal(reset_handler_called, true, "reset button calls the session reset handler")
assert_equal(fake_page.last_flash.text, "reset_intro.done", "reset button shows feedback")

assert_equal(settings_menu.install(function() end), true, "second install is idempotent")
assert_equal(registrations, 1, "second install does not register twice")

-- The optional dependency must not break startup when it is absent.
package.loaded["ModSettingsMenu"] = nil
package.loaded["FemmeEnhancement.settings_menu"] = nil
local without_menu = require("FemmeEnhancement.settings_menu")
assert_equal(without_menu.install(function() end), false, "missing menu is optional")

config.limit.the_3rd_eye_drunk_ratio_limit = old.ratio
config.limit.the_3rd_eye_time_limit = old.time
config.limit.the_3rd_eye_restrict = old.restrict
config.ui.the_3rd_eye_intro.pause_seconds = old.pause
config.ui.the_3rd_eye_marker.enabled = old.marker
config.rules.selection_enabled = old.rule_enabled
config.rules.force_enabled = old.rule_force_enabled
config.rules.partner_probability = old.partner
config.rules.weights["DA_FamSkillItem_0001"] = old.weight_0001
config.rules.weights["DA_FamSkillItem_0014"] = old.weight_0014

print("ok - settings menu page, saved values, live changes, and restart marker")
print("passed 1 test")
