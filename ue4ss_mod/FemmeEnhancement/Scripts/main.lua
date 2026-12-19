-- FemmeEnhancement RE-UE4SS Lua 5.4 entrypoint
--
-- Standalone bridge for PUKEY GODDESS SHOT TRICK (UE 5.8).
-- It replaces only the Goddess's glass choice at the native commit point:
--
--   GA_Fam_SelectGlass_C:Select(Glass)
--
-- No Python service, MCP transport, LLM client or input relay is required. The
-- game's input-lock subsystem is used only for the brief selection-intro pause.
-- The two policy-facing data structures are built in observations.lua.

local script_dir
do
    local src = debug.getinfo(1, "S").source
    if type(src) == "string" and src:sub(1, 1) == "@" then
        local dir = src:sub(2):gsub("\\", "/"):match("^(.*)/[^/]+$")
        if dir and dir ~= "" then
            script_dir = dir
            local entry = dir .. "/?.lua"
            if not package.path:find(entry, 1, true) then
                package.path = entry .. ";" .. package.path
            end
        end
    end
end

local config = require("FemmeEnhancement.config.settings")
local U = require("FemmeEnhancement.ue_util")
local reader = require("FemmeEnhancement.game_reader")
local decision = require("FemmeEnhancement.decision")
local interactions = require("FemmeEnhancement.interactions")
local eye_marker = require("FemmeEnhancement.eye_marker")
local first_use = require("FemmeEnhancement.first_use")
local native_dialogue = require("FemmeEnhancement.native_dialogue")
local timers = require("FemmeEnhancement.timers")
local rule_bridge = require("FemmeEnhancement.rule_bridge")
local rule_framework = require("FemmeEnhancement.rule_framework")
local rule_control = require("FemmeEnhancement.rule_control")
local settings_menu = require("FemmeEnhancement.settings_menu")

local tracker = interactions.new()

local M = {
    interactions = tracker,
    table_multiset = nil,
    class_refs = {},
    hooks = {},
    installed = false,
    retry_count = 0,
    missing_multiset_warned = false,
    interactions_installed = false,
    interactions_pending = false,
    interactions_retry_count = 0,
    interactions_retry_scheduled = false,
    intro_turn = nil,
    intro_round = nil,
    intro_seen_session = false,
    intro_seen_write_warned = false,
    intro_native_text_warned = false,
    early_plan = nil,
}

local prefix = (config.logging and config.logging.prefix) or "[FemmeEnhancement]"

local function log(message)
    if config.logging == nil or config.logging.enabled ~= false then
        print(string.format("%s %s\n", prefix, tostring(message)))
    end
end

rule_bridge.set_logger(log)
rule_framework.set_logger(log)
rule_control.set_logger(log)
settings_menu.install(log)

-- Public Lua adapter surface for a future MCP mod. It intentionally exposes
-- only plain decision/registration functions, never live UE object handles.
_G.Femme_EnhancementRules = {
    api_version = 1,
    register_provider = rule_bridge.register_provider,
    clear_provider = rule_bridge.clear_provider,
    submit_override = rule_bridge.submit_override,
    clear_overrides = rule_bridge.clear_overrides,
    get_last_plan = rule_bridge.get_last_plan,
    get_rule_proposal_options = rule_control.get_rule_proposal_options,
    request_rule_proposal = rule_control.request_rule_proposal,
    register_rule = rule_framework.register_rule,
    get_rule_definition = rule_framework.get_rule_definition,
    register_field_override = rule_framework.register_field_override,
    register_effect = rule_framework.register_effect,
    uninstall_effect = rule_framework.uninstall_effect,
    on = rule_framework.on,
}

do
    local ok, err = pcall(require, "FemmeEnhancement.rule_extensions")
    if not ok then
        log("Failed to load rule_extensions.lua: " .. tostring(err))
    end
end

local function resolve_asset_path(relative_path)
    local rel = tostring(relative_path or ""):gsub("\\", "/")
    if rel:match("^%a:/") or rel:sub(1, 1) == "/" then
        return rel
    end
    if not script_dir then
        return rel
    end
    local root = script_dir:gsub("\\", "/"):match("^(.*)/[^/]+$")
    if not root then
        return rel
    end
    return root .. "/" .. rel:gsub("^%./", "")
end

-- 3rdeye icon state. The icon is created lazily on the first enabled turn.
local marker_cfg = (config.ui and config.ui.the_3rd_eye_marker) or {}
local marker_ui = nil
if marker_cfg.enabled ~= false then
    marker_ui = eye_marker.new({
        enabled = true,
        asset_path = resolve_asset_path(marker_cfg.asset or "assets/3rd_Eye.png"),
        z_order = marker_cfg.z_order or 995,
        anchor = marker_cfg.anchor or { X = 0.0, Y = 0.0 },
        align = marker_cfg.align or { X = 0.0, Y = 0.0 },
        pos = marker_cfg.pos or { X = 181.0, Y = 32.0 },
        size = marker_cfg.size or { X = 96.0, Y = 96.0 },
        log = log,
    })
end
M.eye_marker = marker_ui

local marker_state = {
    active = false,
    turn = nil,
    round = nil,
    watch_running = false,
    generation = 0,
}

local function hide_eye_marker()
    marker_state.active = false
    marker_state.turn = nil
    marker_state.round = nil
    marker_state.watch_running = false
    marker_state.generation = marker_state.generation + 1
    if marker_ui ~= nil then
        marker_ui:hide()
    end
end

local menu_probe = {
    subsystem = nil,
    last_scan = -10.0,
}

local function game_menu_is_open()
    local now = os.clock()
    if not U.is_valid(menu_probe.subsystem) or (now - menu_probe.last_scan) >= 1.0 then
        menu_probe.last_scan = now
        menu_probe.subsystem = U.find_first("BCS_UserSettingsSubsystem")
    end
    if U.is_valid(menu_probe.subsystem) then
        local ok, open = U.call(menu_probe.subsystem, "IsGameMenuOpen")
        if ok and open ~= nil then
            return open == true
        end
    end
    for _, class_name in ipairs({ "WB_GameMenu_C", "BCS_GameMenuWidget" }) do
        local widget = U.find_first(class_name)
        if U.is_valid(widget) then
            local ok_viewport, in_viewport = U.call(widget, "IsInViewport")
            if not ok_viewport or in_viewport ~= false then
                local ok_visible, visible = U.call(widget, "IsVisible")
                if not ok_visible or visible ~= false then
                    return true
                end
            end
        end
    end
    return false
end

local function start_eye_marker_watch()
    if marker_state.watch_running then
        return
    end
    if not timers.available() then
        return
    end
    marker_state.watch_running = true
    local generation = marker_state.generation
    local function watch_tick()
        if not marker_state.watch_running or marker_state.generation ~= generation then
            return
        end
        if marker_ui ~= nil and marker_ui.set_occluded ~= nil then
            marker_ui:set_occluded(game_menu_is_open())
        end
        local main_game = reader.find_main_game()
        if not U.is_valid(main_game) then
            hide_eye_marker()
            return
        end
        timers.after(100, watch_tick)
    end
    timers.after(100, watch_tick)
end

local function show_eye_marker(public)
    if marker_ui == nil then
        return false
    end
    if marker_ui.set_occluded ~= nil then
        marker_ui:set_occluded(game_menu_is_open())
    end
    if not marker_ui:show() then
        return false
    end
    marker_state.active = true
    marker_state.turn = tonumber(public and public.turn) or 0
    marker_state.round = tonumber(public and public.round) or 0
    start_eye_marker_watch()
    return true
end

local intro_state = {
    generation = 0,
    active = false,
    lock_handle = nil,
    lock_owner = nil,
    lock_reason = nil,
    lock_warned = false,
    text_shown = false,
}

local function release_intro_lock()
    local lock_sub = U.find_first("BCS_InputLockSubsystem")
    if U.is_valid(lock_sub) then
        local released = false
        if intro_state.lock_handle ~= nil then
            local ok, result = U.call(lock_sub, "ReleaseLock", intro_state.lock_handle)
            if ok and result ~= false then
                released = true
            end
        end
        if not released and U.is_valid(intro_state.lock_owner) and intro_state.lock_reason ~= nil then
            U.call(
                lock_sub,
                "ReleaseLocksByOwner",
                intro_state.lock_owner,
                U.make_fname(intro_state.lock_reason)
            )
        end
    end
    intro_state.lock_handle = nil
    intro_state.lock_owner = nil
    intro_state.lock_reason = nil
end

local function show_intro_text(text)
    if type(text) ~= "string" or text == "" then
        return false
    end
    if native_dialogue.show(text, 0.2) then
        intro_state.text_shown = true
        return true
    end
    intro_state.text_shown = false
    return false
end

local function finish_eye_intro()
    intro_state.active = false
    intro_state.generation = intro_state.generation + 1
    intro_state.text_shown = false
    release_intro_lock()
end

local function acquire_intro_lock(max_seconds)
    local lock_sub = U.find_first("BCS_InputLockSubsystem")
    local pc = U.get_player_controller()
    if not U.is_valid(lock_sub) or not U.is_valid(pc) then
        return false
    end
    local reason = "FemmeEnhancement_3rdEyeIntro"
    local ok, handle = U.call(
        lock_sub,
        "AcquireLock",
        pc,
        U.make_fname(reason),
        max_seconds
    )
    if not ok then
        return false
    end
    intro_state.lock_handle = handle
    intro_state.lock_owner = pc
    intro_state.lock_reason = reason
    return true
end

local function pick_eye_intro_line(public)
    local cfg = config.ui and config.ui.the_3rd_eye_intro
    local lines = cfg and cfg.lines
    if type(lines) ~= "table" or #lines == 0 then
        return nil
    end
    local turn = math.floor(tonumber(public and public.turn) or 0)
    local index = (turn % #lines) + 1
    return tostring(lines[index])
end

local function normalize_first_use_steps(cfg)
    local steps = {}
    local raw_steps = cfg and cfg.first_use_sequence
    if type(raw_steps) ~= "table" then
        return steps
    end
    for _, raw in ipairs(raw_steps) do
        if type(raw) == "string" then
            steps[#steps + 1] = { text = raw }
        elseif type(raw) == "table" and type(raw.text) == "string" then
            steps[#steps + 1] = raw
        end
    end
    return steps
end

local function first_use_hold_seconds(steps, default_hold)
    local total = 0
    for _, step in ipairs(steps) do
        total = total + math.max(0, tonumber(step.hold_seconds) or default_hold)
    end
    return total
end

local function intro_seen()
    return M.intro_seen_session == true or first_use.has_seen()
end

local function mark_intro_seen()
    M.intro_seen_session = true
    if not first_use.mark_seen() and not M.intro_seen_write_warned then
        M.intro_seen_write_warned = true
        log("Could not write the 3rdeye first-use marker; the intro may repeat after restart.")
    end
end

local function intro_config()
    return config.ui and config.ui.the_3rd_eye_intro
end

local function intro_pause_seconds(cfg)
    return math.max(0, tonumber(cfg and cfg.pause_seconds) or 0)
end

local function intro_text_available(cfg)
    return cfg ~= nil
        and cfg.enabled ~= false
        and intro_pause_seconds(cfg) > 0
        and native_dialogue.available()
        and timers.available()
end

local function first_use_intro_due()
    if intro_seen() then
        return false
    end
    local cfg = intro_config()
    if not intro_text_available(cfg) then
        return false
    end
    return #normalize_first_use_steps(cfg) > 0
end

local function normal_intro_text_available()
    local cfg = intro_config()
    if not intro_text_available(cfg) then
        return false
    end
    return type(cfg.lines) == "table" and #cfg.lines > 0
end

local NATIVE_TALK_POLL_MS = 100

local function native_talk_wait_seconds(cfg)
    local fallback = math.max(
        0,
        tonumber(cfg and cfg.native_talk_delay_seconds) or 4.0
    )
    local voice_timeout = math.max(
        1.0,
        tonumber(cfg and cfg.native_voice_timeout_seconds) or 15.0
    )
    return fallback, voice_timeout
end

local function wait_for_native_talk_voice(generation, begin_display)
    local cfg = intro_config()
    local fallback_seconds, voice_timeout_seconds = native_talk_wait_seconds(cfg)
    local elapsed_ms = 0
    local voice_ms = 0
    local voice_started = false
    local target_voice = nil

    local function finish(reason)
        if intro_state.generation ~= generation then
            return
        end
        if config.debug and config.debug.log_decisions then
            log(string.format("Native 3rdeye talk wait ended: %s.", tostring(reason)))
        end
        begin_display()
    end

    local function tick()
        if intro_state.generation ~= generation then
            return
        end
        local playing, voice = native_dialogue.voice_playing()
        if playing then
            if not voice_started then
                voice_started = true
                target_voice = voice
                if config.debug and config.debug.log_decisions then
                    log("Native 3rdeye talk voice started; waiting for it to finish.")
                end
            elseif target_voice ~= nil and voice ~= nil
                and not U.same_uobj(voice, target_voice) then
                finish("native talk voice was replaced")
                return
            end
        elseif voice_started then
            finish("native talk voice finished")
            return
        end

        elapsed_ms = elapsed_ms + NATIVE_TALK_POLL_MS
        if voice_started then
            voice_ms = voice_ms + NATIVE_TALK_POLL_MS
            if voice_ms >= math.floor(voice_timeout_seconds * 1000) then
                finish(string.format(
                    "native talk voice timed out after %.1fs",
                    voice_timeout_seconds
                ))
                return
            end
        elseif elapsed_ms >= math.floor(fallback_seconds * 1000) then
            finish(string.format(
                "no native talk voice detected after %.1fs",
                fallback_seconds
            ))
            return
        end
        timers.after(NATIVE_TALK_POLL_MS, tick)
    end

    tick()
end

local function acquire_intro_lock_or_warn(max_seconds)
    local locked = acquire_intro_lock(max_seconds)
    if not locked and not intro_state.lock_warned then
        intro_state.lock_warned = true
        log("Input lock unavailable; 3rdeye intro will show without pausing input.")
    elseif locked then
        intro_state.lock_warned = false
    end
    return locked
end

local function start_eye_intro(public)
    local cfg = intro_config()
    if marker_ui == nil or cfg == nil or cfg.enabled == false or not timers.available() then
        return
    end
    local pause_seconds = tonumber(cfg.pause_seconds) or 2.5
    if pause_seconds <= 0 then
        return
    end

    local first_steps = normalize_first_use_steps(cfg)
    if intro_seen() or #first_steps == 0 then
        return
    end

    finish_eye_intro()
    local generation = intro_state.generation
    local intro_seconds = first_use_hold_seconds(first_steps, pause_seconds)
    local wait_for_native_talk = cfg.wait_for_native_talk ~= false
    local native_talk_delay = 0
    local voice_timeout = 0
    if wait_for_native_talk then
        native_talk_delay, voice_timeout = native_talk_wait_seconds(cfg)
    end
    local wait_budget = native_talk_delay + voice_timeout
    acquire_intro_lock_or_warn(intro_seconds + wait_budget + 2.5)
    intro_state.active = true

    local function finish_sequence()
        if intro_state.generation ~= generation then
            return
        end
        -- The native dialogue can re-show the current text after the
        -- scripted sequence. Clear only the text so that replay is blank.
        native_dialogue.clear_text()
        mark_intro_seen()
        finish_eye_intro()
    end

    local display_started = false
    local function begin_display()
        if display_started then
            return
        end
        if intro_state.generation ~= generation then
            return
        end
        display_started = true
        -- The first-use introduction controls when the eye first appears.
        local function run_step(index)
            if intro_state.generation ~= generation then
                return
            end
            local step = first_steps[index]
            if step == nil then
                if not marker_state.active then
                    show_eye_marker(public)
                end
                finish_sequence()
                return
            end

            if not show_intro_text(tostring(step.text)) then
                if not M.intro_native_text_warned then
                    M.intro_native_text_warned = true
                    log("Native dialogue injection failed; 3rdeye intro text was skipped.")
                end
                show_eye_marker(public)
                finish_eye_intro()
                return
            end
            local hold_seconds = math.max(0, tonumber(step.hold_seconds) or pause_seconds)
            timers.after(math.floor(hold_seconds * 1000), function()
                if intro_state.generation ~= generation then
                    return
                end
                if step.show_eye_after == true then
                    show_eye_marker(public)
                end
                run_step(index + 1)
            end)
        end
        run_step(1)
    end

    if not wait_for_native_talk then
        begin_display()
        return
    end

    -- Wait for the game's own random talk voice to finish; the configured
    -- native_talk_delay_seconds remains only as the no-voice fallback.
    wait_for_native_talk_voice(generation, begin_display)
end

local function find_candidate(candidates, index)
    for _, candidate in ipairs(candidates) do
        if candidate.index == index then
            return candidate
        end
    end
    return nil
end

local function register_hook(key, target, pre_cb, post_cb)
    if M.hooks[key] then
        return true
    end
    if type(RegisterHook) ~= "function" then
        log("RegisterHook is unavailable (not running inside UE4SS?)")
        return false
    end
    local ok, err = pcall(function()
        if post_cb ~= nil then
            RegisterHook(target, pre_cb, post_cb)
        else
            RegisterHook(target, pre_cb)
        end
    end)
    if not ok then
        log(string.format("Failed to register hook %s: %s", target, tostring(err)))
        return false
    end
    M.hooks[key] = true
    return true
end

local function maybe_show_early_icon(main_game, stage)
    if not U.is_valid(main_game) or first_use_intro_due() then
        return false
    end
    local candidates = reader.read_candidates(main_game)
    local public = reader.read_public_context(main_game)
    local allowed, reason = decision.evaluate_the_3rd_eye({
        candidates = candidates,
        table_multiset = {},
        public = public,
    })
    if reason ~= nil then
        log(string.format(
            "3rdeye gate evaluation failed at %s: %s",
            tostring(stage),
            tostring(reason)
        ))
        return false
    end
    if not allowed then
        return false
    end
    local shown = show_eye_marker(public)
    if config.debug and config.debug.log_decisions then
        log(string.format(
            "Early 3rdeye icon %s at %s.",
            shown and "shown" or "failed",
            tostring(stage)
        ))
    end
    return shown
end

local function selection_has_started(plan)
    if plan == nil then
        return true
    end
    if M.intro_turn == plan.turn and M.intro_round == plan.round then
        return true
    end
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return true
    end
    local turn, round = reader.read_turn_key(main_game)
    if turn ~= plan.turn or round ~= plan.round then
        return true
    end
    local select_class = config.assets and config.assets.select_glass_player_class
    if select_class and reader.find_active_ability({ select_class }) ~= nil then
        return true
    end
    return false
end

local function capture_table_multiset()
    finish_eye_intro()
    M.intro_turn = nil
    M.intro_round = nil
    M.early_plan = nil
    tracker:reset()
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return false
    end
    local multiset = reader.read_initial_multiset(main_game)
    if #multiset == 0 then
        log("Shuffle hook fired but DrinkDeck was empty; multiset not captured.")
        return false
    end
    M.table_multiset = multiset
    M.missing_multiset_warned = false
    if config.debug and config.debug.log_decisions then
        log(string.format("Captured pre-shuffle multiset with %d drink(s).", #multiset))
    end

    if not first_use_intro_due() then
        local turn, round = reader.read_turn_key(main_game)
        local candidates = reader.read_candidates(main_game)
        if #candidates == 0 then
            if config.debug and config.debug.log_decisions then
                log("Early 3rdeye icon skipped: no candidate glasses at shuffle start.")
            end
            return true
        end
        for _, candidate in ipairs(candidates) do
            candidate.player_card_count = tracker:get(candidate.glass)
        end
        local public = reader.read_public_context(main_game)
        local allowed, reason = decision.evaluate_the_3rd_eye({
            candidates = candidates,
            table_multiset = multiset,
            public = public,
        })
        if reason ~= nil then
            log("3rdeye gate evaluation failed at shuffle start: " .. tostring(reason))
        end
        if allowed then
            local icon_shown = marker_ui ~= nil and show_eye_marker(public)
            M.early_plan = {
                turn = turn,
                round = round,
                allowed = true,
                icon_shown = icon_shown == true,
                text_eligible = icon_shown == true and normal_intro_text_available(),
                scheduled = false,
                canceled = false,
            }
            if config.debug and config.debug.log_decisions then
                log(string.format(
                    "3rdeye icon %s at shuffle start (turn=%s round=%s).",
                    icon_shown and "shown" or "failed",
                    tostring(turn),
                    tostring(round)
                ))
            end
        end
    end
    return true
end

local function handle_select(glass_param)
    finish_eye_intro()
    if glass_param == nil or glass_param.set == nil then
        log("Select hook received no writable glass parameter.")
        return
    end
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return
    end
    local current_turn, current_round = reader.read_turn_key(main_game)
    if marker_state.active
        and (current_turn ~= marker_state.turn or current_round ~= marker_state.round) then
        hide_eye_marker()
    end

    local candidates = reader.read_candidates(main_game)
    for _, candidate in ipairs(candidates) do
        candidate.player_card_count = tracker:get(candidate.glass)
    end
    if #candidates == 0 then
        return
    end

    -- Forced branch: one remaining glass, or an active effect that consumes all
    -- remaining glasses. Do not call policy; leave the native commit untouched.
    if #candidates == 1 then
        if config.debug and config.debug.log_forced_skips and config.debug.log_decisions then
            log("Forced choice: only one glass remains; leaving native commit unchanged.")
        end
        return
    end
    local forced_class = reader.find_active_ability(config.forced_all_ability_classes)
    if forced_class ~= nil then
        if config.debug and config.debug.log_forced_skips and config.debug.log_decisions then
            log(string.format(
                "Forced choice: %s requires all remaining glasses; leaving native commit unchanged.",
                tostring(forced_class)
            ))
        end
        return
    end

    local public = reader.read_public_context(main_game)
    local multiset = M.table_multiset
    if multiset == nil and not M.missing_multiset_warned then
        M.missing_multiset_warned = true
        log("Warning: no pre-shuffle multiset has been captured yet; blind policy will see an empty deal.")
    end

    local index, mode_or_reason = decision.choose({
        forced = false,
        candidates = candidates,
        table_multiset = multiset or {},
        public = public,
    })
    if index == nil then
        log("Policy produced no choice (" .. tostring(mode_or_reason) .. "); leaving native choice unchanged.")
        return
    end

    local chosen = find_candidate(candidates, index)
    if chosen == nil or not U.is_valid(chosen.glass) then
        log("Chosen glass is no longer present; leaving native choice unchanged.")
        return
    end

    local ok, err = pcall(function()
        glass_param:set(chosen.glass)
    end)
    if not ok then
        log("Failed to override the native glass parameter: " .. tostring(err))
        return
    end

    if config.debug and config.debug.log_decisions then
        log(string.format(
            "Selected %s (index %d) using %s policy.",
            tostring(chosen.position),
            chosen.index,
            tostring(mode_or_reason)
        ))
    end

end

local function schedule_early_normal_text()
    local plan = M.early_plan
    if plan == nil or plan.canceled or not plan.text_eligible or plan.scheduled then
        return
    end
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return
    end
    local turn, round = reader.read_turn_key(main_game)
    if turn ~= plan.turn or round ~= plan.round then
        return
    end
    if selection_has_started(plan) then
        return
    end

    plan.scheduled = true
    local cfg = intro_config()
    local fallback_delay = math.max(
        0,
        tonumber(cfg and cfg.non_intro_text_delay_seconds) or 4.0
    )
    local voice_timeout = math.max(
        1.0,
        tonumber(cfg and cfg.native_voice_timeout_seconds) or 15.0
    )
    if config.debug and config.debug.log_decisions then
        log(string.format(
            "Waiting for native 3rdeye card-phase talk voice (fallback %.1fs).",
            fallback_delay
        ))
    end
    local elapsed_ms = 0
    local voice_ms = 0
    local voice_started = false
    local target_voice = nil

    local function finish()
        if M.early_plan ~= plan or plan.canceled then
            return
        end
        local now_main_game = reader.find_main_game()
        if not U.is_valid(now_main_game) then
            return
        end
        local now_turn, now_round = reader.read_turn_key(now_main_game)
        if now_turn ~= plan.turn or now_round ~= plan.round then
            return
        end
        if selection_has_started(plan) then
            plan.canceled = true
            if M.early_plan == plan then
                M.early_plan = nil
            end
            if config.debug and config.debug.log_decisions then
                log("Canceled non-intro 3rdeye text: player already entered selection.")
            end
            return
        end
        local public = reader.read_public_context(now_main_game)
        local line = pick_eye_intro_line(public)
        if line == nil or line == "" then
            return
        end
        if not marker_state.active then
            show_eye_marker(public)
        end
        if config.debug and config.debug.log_decisions then
            log("Showing non-intro 3rdeye text after native talk voice.")
        end
        show_intro_text(line)
    end

    local function tick()
        if M.early_plan ~= plan or plan.canceled then
            return
        end
        local now_main_game = reader.find_main_game()
        if not U.is_valid(now_main_game) then
            return
        end
        local now_turn, now_round = reader.read_turn_key(now_main_game)
        if now_turn ~= plan.turn or now_round ~= plan.round then
            return
        end
        if selection_has_started(plan) then
            plan.canceled = true
            if M.early_plan == plan then
                M.early_plan = nil
            end
            if config.debug and config.debug.log_decisions then
                log("Canceled non-intro 3rdeye text: player already entered selection.")
            end
            return
        end

        local playing, voice = native_dialogue.voice_playing()
        if playing then
            if not voice_started then
                voice_started = true
                target_voice = voice
                if config.debug and config.debug.log_decisions then
                    log("Native 3rdeye card-phase talk voice started.")
                end
            elseif target_voice ~= nil and voice ~= nil
                and not U.same_uobj(voice, target_voice) then
                finish()
                return
            end
        elseif voice_started then
            finish()
            return
        end

        elapsed_ms = elapsed_ms + NATIVE_TALK_POLL_MS
        if voice_started then
            voice_ms = voice_ms + NATIVE_TALK_POLL_MS
            if voice_ms >= math.floor(voice_timeout * 1000) then
                finish()
                return
            end
        elseif elapsed_ms >= math.floor(fallback_delay * 1000) then
            finish()
            return
        end
        timers.after(NATIVE_TALK_POLL_MS, tick)
    end

    tick()
end

-- Called when the player finishes the trick-card phase (e.g. presses 对决)
-- and the native game enters GA_MainGameState_SelectGlassPlayer.
local function handle_player_select_start()
    local main_game = reader.find_main_game()
    if not U.is_valid(main_game) then
        return
    end
    local turn, round = reader.read_turn_key(main_game)
    if M.intro_turn == turn and M.intro_round == round then
        return
    end
    M.intro_turn = turn
    M.intro_round = round

    -- The player has clicked 对决. Any pending normal text for this round was
    -- meant for the card phase, so cancel it instead of overwriting the
    -- game's own selection dialogue.
    if M.early_plan ~= nil then
        M.early_plan.canceled = true
        M.early_plan = nil
        if config.debug and config.debug.log_decisions then
            log("Canceled pending non-intro 3rdeye text at selection start.")
        end
    end

    if not first_use_intro_due() then
        -- Normal (non-intro) icon/text handling happens at shuffle start/end.
        -- Do not show text here and do not acquire the input lock.
        finish_eye_intro()
        return
    end

    local candidates = reader.read_candidates(main_game)
    if #candidates == 0 then
        return
    end
    for _, candidate in ipairs(candidates) do
        candidate.player_card_count = tracker:get(candidate.glass)
    end

    -- Close any previous-turn presentation before evaluating the new turn.
    finish_eye_intro()
    hide_eye_marker()

    local public = reader.read_public_context(main_game)
    local allowed, reason = decision.evaluate_the_3rd_eye({
        candidates = candidates,
        table_multiset = M.table_multiset or {},
        public = public,
    })
    if reason ~= nil then
        log("3rdeye gate evaluation failed at selection start: " .. tostring(reason))
        return
    end
    if not allowed then
        return
    end

    if marker_ui == nil or not marker_ui:mount() then
        return
    end
    start_eye_intro(public)
end

local function schedule_install_retry()
    if M.installed or M.retry_count >= 30 then
        return
    end
    M.retry_count = M.retry_count + 1
    if not timers.available() then
        return
    end
    timers.after(1000, function()
        if not M.installed then
            M.install()
        end
    end)
end

local function schedule_interactions_retry()
    if M.interactions_installed or M.interactions_retry_count >= 30
        or M.interactions_retry_scheduled then
        return
    end
    if not timers.available() then
        return
    end
    M.interactions_retry_scheduled = true
    M.interactions_retry_count = M.interactions_retry_count + 1
    timers.after(1000, function()
        M.interactions_retry_scheduled = false
        if not M.interactions_installed then
            M.install_interactions()
        end
    end)
end

function M.install_interactions()
    if M.interactions_installed then
        return true
    end
    local cfg = config.interactions or {}

    local open_fn = cfg.glass_open_to_player_fn
    if open_fn and open_fn ~= "" then
        local ok_open = register_hook(
            "FemmeEnhancement:GlassOpenToPlayer",
            open_fn,
            function() end,
            function(ctx)
                local ok, err = pcall(function()
                    local glass = ctx and ctx:get() or nil
                    tracker:on_glass_opened(glass)
                end)
                if not ok then
                    log("OpenToPlayer hook failed: " .. tostring(err))
                end
            end
        )
        if not ok_open then
            M.interactions_pending = true
            schedule_interactions_retry()
            return false
        end
    end

    local check_path = cfg.check_ability_class
    local check_class = check_path and U.load_class(check_path) or nil
    if not U.is_valid(check_class) then
        M.interactions_pending = true
        schedule_interactions_retry()
        return false
    end
    M.class_refs[check_path] = check_class

    local ok_begin = register_hook(
        "FemmeEnhancement:CheckGlassActivate",
        check_path .. ":K2_ActivateAbility",
        function()
            local ok, err = pcall(tracker.begin_check, tracker)
            if not ok then
                log("Check activation hook failed: " .. tostring(err))
            end
        end
    )
    local ok_end = register_hook(
        "FemmeEnhancement:CheckGlassEnd",
        check_path .. ":K2_OnEndAbility",
        function()
            local ok, err = pcall(tracker.end_check, tracker)
            if not ok then
                log("Check end hook failed: " .. tostring(err))
            end
        end
    )
    if not (ok_begin and ok_end) then
        M.interactions_pending = true
        schedule_interactions_retry()
        return false
    end

    for i, entry in ipairs(cfg.modification_hooks or {}) do
        local class_path = entry.class_path
        local function_name = entry.function_name or "OnSelected"
        local class = class_path and U.load_class(class_path) or nil
        if not U.is_valid(class) then
            M.interactions_pending = true
            schedule_interactions_retry()
            return false
        end
        M.class_refs[class_path] = class

        local ok_modify = register_hook(
            "FemmeEnhancement:ModifyGlass" .. tostring(i),
            class_path .. ":" .. function_name,
            function(_, glass_param)
                local ok, err = pcall(function()
                    local glass = U.unwrap_param(glass_param)
                    tracker:increment(glass)
                end)
                if not ok then
                    log("Glass modification hook failed: " .. tostring(err))
                end
            end
        )
        if not ok_modify then
            M.interactions_pending = true
            schedule_interactions_retry()
            return false
        end
    end

    M.interactions_installed = true
    M.interactions_pending = false
    M.interactions_retry_count = 0
    log("Player card-interaction tracking hooks installed.")
    return true
end

function M.install()
    if M.installed then
        rule_control.install(log)
        if not M.interactions_installed then
            M.install_interactions()
        end
        return true
    end

    local select_path = config.assets and config.assets.select_glass_class
    local shuffle_path = config.assets and config.assets.shuffle_drinks_class
    local trick_path = config.assets and config.assets.select_trick_card_class
    local rules_path = config.assets and config.assets.suggest_change_rules_class
    local play_path = config.assets and config.assets.play_drink_to_board_class
    local player_select_path = config.assets and config.assets.select_glass_player_class
    local select_class = select_path and U.load_class(select_path) or nil
    local shuffle_class = shuffle_path and U.load_class(shuffle_path) or nil
    local trick_class = trick_path and U.load_class(trick_path) or nil
    local rules_class = rules_path and U.load_class(rules_path) or nil
    local play_class = play_path and U.load_class(play_path) or nil
    local player_select_class = player_select_path and U.load_class(player_select_path) or nil

    if not U.is_valid(select_class) or not U.is_valid(shuffle_class)
        or not U.is_valid(trick_class) or not U.is_valid(rules_class)
        or not U.is_valid(play_class)
        or not U.is_valid(player_select_class) then
        log("Waiting for the MainGame Blueprint classes to become available...")
        schedule_install_retry()
        return false
    end

    M.class_refs[select_path] = select_class
    M.class_refs[shuffle_path] = shuffle_class
    M.class_refs[trick_path] = trick_class
    M.class_refs[rules_path] = rules_class
    M.class_refs[play_path] = play_class
    M.class_refs[player_select_path] = player_select_class

    local ok_select = register_hook(
        "FemmeEnhancement:SelectGlass",
        select_path .. ":Select",
        function(_, glass_param)
            local ok, err = pcall(handle_select, glass_param)
            if not ok then
                log("Select hook failed: " .. tostring(err))
            end
        end,
        function()
            -- The Goddess has made her pick; the round's 3rd-eye indicator
            -- is no longer needed.
            if config.debug and config.debug.log_decisions then
                log("3rdeye icon hidden after Goddess selection.")
            end
            hide_eye_marker()
        end
    )

    local ok_shuffle = register_hook("FemmeEnhancement:ShuffleDrinksOnBoard", shuffle_path .. ":K2_ActivateAbility", function()
        local ok, err = pcall(capture_table_multiset)
        if not ok then
            log("Shuffle hook failed: " .. tostring(err))
        end
    end)

    local ok_trick_start = register_hook("FemmeEnhancement:SelectTrickCard", trick_path .. ":K2_ActivateAbility", function()
        local ok, err = pcall(schedule_early_normal_text)
        if not ok then
            log("Trick-card start hook failed: " .. tostring(err))
        end
    end)

    local ok_suggest_rules = register_hook(
        "FemmeEnhancement:SuggestChangeRules",
        rules_path .. ":Suggest Rule",
        function()
            local ok, err = pcall(function()
                maybe_show_early_icon(
                    reader.find_main_game(),
                    "rule selection"
                )
            end)
            if not ok then
                log("Rule-selection hook failed: " .. tostring(err))
            end
        end
    )

    local ok_play_deal = register_hook(
        "FemmeEnhancement:PlayDrinkToBoard",
        play_path .. ":K2_ActivateAbility",
        function()
            rule_control.on_new_deal()
            M.table_multiset = nil
            tracker:reset()
            finish_eye_intro()
            M.early_plan = nil
            M.intro_turn = nil
            M.intro_round = nil
            maybe_show_early_icon(
                reader.find_main_game(),
                "drink-set selection"
            )
        end
    )

    local ok_player_select = register_hook(
        "FemmeEnhancement:SelectGlassPlayer",
        player_select_path .. ":K2_ActivateAbility",
        function()
            local ok, err = pcall(handle_player_select_start)
            if not ok then
                log("Player glass-selection start hook failed: " .. tostring(err))
            end
        end
    )

    if not (ok_select and ok_shuffle and ok_trick_start and ok_suggest_rules
        and ok_play_deal and ok_player_select) then
        schedule_install_retry()
        return false
    end

    -- Starting a new story save should replay the one-time 3rdeye introduction.
    local ok_new_game = register_hook(
        "FemmeEnhancement:NewGameIntroReset",
        "/Script/Bacchus.BCS_PlayerProgressSubsystem:ResetProgressForNewGame",
        function()
            first_use.clear()
            rule_control.on_new_game()
            M.intro_seen_session = false
            M.intro_seen_write_warned = false
            M.early_plan = nil
            finish_eye_intro()
            hide_eye_marker()
        end
    )
    if not ok_new_game then
        log("Warning: ResetProgressForNewGame hook unavailable; first-use intro marker reset on New Game may not work.")
    end

    M.installed = true
    M.retry_count = 0
    log("Hooks installed (glass commit + pre-shuffle multiset capture + selection intro).")
    M.install_interactions()
    rule_control.install(log)
    return true
end

local function start()
    if type(NotifyOnNewObject) == "function" then
        local ok, err = pcall(function()
            NotifyOnNewObject("/Script/Bacchus.BCS_MainGameDirector", function()
                M.install()
            end)
        end)
        if not ok then
            log("NotifyOnNewObject registration failed: " .. tostring(err))
        end
    end

    -- Also handle mod reload while already inside a MainGame map.
    if U.find_first("BCS_MainGameDirector") ~= nil then
        M.install()
    end
end

if not (_G.FEMMEENHANCEMENT_NO_AUTOSTART or _G.FEMME_ENHANCEMENT_NO_AUTOSTART) then
    start()
end

settings_menu.set_eye_first_use_reset_handler(function()
    M.intro_seen_session = false
    M.intro_seen_write_warned = false
    M.intro_native_text_warned = false
    M.intro_turn = nil
    M.intro_round = nil
    M.early_plan = nil
    finish_eye_intro()
    hide_eye_marker()
end)

M._test = M._test or {}
M._test.native_talk_wait_seconds = native_talk_wait_seconds
M._test.wait_for_native_talk_voice = wait_for_native_talk_voice
M._test.schedule_early_normal_text = schedule_early_normal_text
M._test.intro_state = intro_state

return M
