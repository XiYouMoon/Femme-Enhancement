-- Mod Settings Menu integration.
--
-- The menu host runs in its own Lua state. This module registers a page with
-- its client library and mirrors the page values into the same config table
-- every FemmeEnhancement module reads. Most values are read when a turn,
-- proposal, 3rdeye evaluation or dialogue wait starts, so they apply on the
-- next such event. The eye marker is created once when main.lua loads, so its
-- switch is explicitly marked as restart-only.

local config = require("FemmeEnhancement.config.settings")
local first_use = require("FemmeEnhancement.first_use")

local M = {}
local reset_eye_first_use_handler = nil

local STRINGS = {
    en = {
        title = "FemmeEnhancement",
        ["section.3rdeye"] = "3rdeye",
        ["section.dialogue"] = "3rdeye dialogue",
        ["section.rules"] = "Rule selection",
        ["section.force"] = "Rule proposal forcing",
        ["section.reroll"] = "Player reroll",
        ["section.notes"] = "Notes",

        ["limit.ratio"] = "Drunk ratio threshold",
        ["limit.time"] = "3rdeye force-on turn",
        ["limit.restrict"] = "Consecutive-turn limit",
        ["text.enabled"] = "Enable 3rdeye dialogue",
        ["text.wait"] = "Wait for native talk voice",
        ["text.pause"] = "Intro line hold (s)",
        ["text.native_delay"] = "No-voice fallback wait (s)",
        ["text.voice_timeout"] = "Voice wait timeout (s)",
        ["text.non_intro_delay"] = "Normal-line fallback wait (s)",
        ["text.marker"] = "3rdeye eye icon (restart required)",
        ["reset_intro"] = "Reset 3rdeye first-use intro",
        ["reset_intro.button"] = "Reset",
        ["rule.selection"] = "Enable custom rule selection",
        ["rule.force"] = "Use custom rule proposal forcing",
        ["force.threshold"] = "Force proposal threshold",
        ["rule.partner"] = "Partner rule probability",
        ["rule.reroll_partner"] = "Reroll partner probability",
        ["help.ratio"] = "3rdeye becomes available when the Goddess is at or above this alcohol ratio.",
        ["help.time"] = "From this turn onward, 3rdeye is forced on (subject to the consecutive-turn restriction).",
        ["help.restrict"] = "Maximum consecutive enabled turns; 0 disables the limit.",
        ["help.text.enabled"] = "Show the native 3rdeye dialogue. The eye icon is controlled separately.",
        ["help.text.wait"] = "Wait for the game's random talk voice to finish before 3rdeye dialogue starts.",
        ["help.text.pause"] = "How long each first-use intro line stays on screen.",
        ["help.text.native_delay"] = "Start after this many seconds if no game voice is detected.",
        ["help.text.voice_timeout"] = "Upper bound for waiting on a reported-playing game voice.",
        ["help.text.non_intro_delay"] = "Delay used only when no card-phase voice is detected.",
        ["help.text.marker"] = "Turns the passive 3rdeye eye icon on or off. Changes apply after restarting the game.",
        ["help.reset_intro"] = "Makes the one-time 3rdeye introduction play again the next time 3rdeye is available. The current reward or eye marker is not changed immediately.",
        ["help.rule.selection"] = "When off, custom rules such as Backtrack are excluded and FemmeEnhancement leaves native rule selection unchanged.",
        ["help.rule.force"] = "When off, FemmeEnhancement never forces a rule proposal; the native gauge still decides when rule proposals happen.",
        ["help.force"] = "Force a rule proposal when the Goddess's alcohol ratio is at or above this value. A value of 1 disables this ratio-based forcing.",
        ["help.partner"] = "Chance that a partner rule is selected after a normal main rule.",
        ["help.reroll"] = "Chance that a partner rule is selected after a player reroll.",
        ["restart_required"] = "Restart the game to apply.",
        ["applied_live"] = "Saved; takes effect on the next turn or decision.",
        ["reset_intro.done"] = "3rdeye first-use intro reset.",
        ["notes.title"] = "Timing",
        ["notes.text"] = "Most changes apply at the next turn, rule selection, 3rdeye evaluation or dialogue wait. A change marked (restart required) is applied on the next game start. Rule weights are fixed as part of the mod and are not editable here. Disabling custom rule selection does not revert the Last Call replacement effect. Hook paths, logging and eye-icon layout remain in the config files.",
    },
    ["zh-cn"] = {
        title = "FemmeEnhancement",
        ["section.3rdeye"] = "3rdeye",
        ["section.dialogue"] = "3rdeye 台词",
        ["section.rules"] = "规则选择",
        ["section.force"] = "规则强制提案",
        ["section.reroll"] = "玩家改签",
        ["section.notes"] = "说明",

        ["limit.ratio"] = "醉酒比例阈值",
        ["limit.time"] = "3rdeye 强制开启回合",
        ["limit.restrict"] = "连续开启限制",
        ["text.enabled"] = "启用 3rdeye 台词",
        ["text.wait"] = "等待原生台词语音结束",
        ["text.pause"] = "介绍每句停留（秒）",
        ["text.native_delay"] = "无语音时回退（秒）",
        ["text.voice_timeout"] = "语音等待上限（秒）",
        ["text.non_intro_delay"] = "普通对白无语音回退（秒）",
        ["text.marker"] = "3rdeye 眼睛图标（需重启）",
        ["reset_intro"] = "重置 3rdeye 初见介绍",
        ["reset_intro.button"] = "重置",
        ["rule.selection"] = "启用自定义规则选择",
        ["rule.force"] = "启用规则强制提案",
        ["force.threshold"] = "强制提案阈值",
        ["rule.partner"] = "副规则出现概率",
        ["rule.reroll_partner"] = "改签副规则概率",
        ["help.ratio"] = "梵的醉酒比例达到该值时允许使用 3rdeye。",
        ["help.time"] = "从该回合开始强制执行 3rdeye（仍受连续开启限制影响）。",
        ["help.restrict"] = "连续开启的最大回合数；0 表示关闭限制。",
        ["help.text.enabled"] = "显示 3rdeye 台词；眼睛图标由单独开关控制。",
        ["help.text.wait"] = "等待游戏随机台词语音结束后再开始 3rdeye 台词。",
        ["help.text.pause"] = "首次介绍中每句台词停留的秒数。",
        ["help.text.native_delay"] = "没有检测到游戏语音时，等待这么久后继续。",
        ["help.text.voice_timeout"] = "检测到语音后等待其结束的最长时间。",
        ["help.text.non_intro_delay"] = "普通对白在出牌阶段没有检测到语音时的回退等待。",
        ["help.text.marker"] = "控制被动眼睛图标；修改后需要重启游戏才生效。",
        ["help.reset_intro"] = "下一次满足 3rdeye 条件时重新播放首次介绍；不会立即改变当前奖励或眼睛图标。",
        ["help.rule.selection"] = "关闭后，回溯等自定义规则不会进入候选，规则选择保持游戏原生行为。",
        ["help.rule.force"] = "关闭后，本模组不再强制进入规则提案；是否提案完全由原生的规则进度槽决定。",
        ["help.force"] = "梵的醉酒比例达到该值时强制进入规则提案；设为 1 可关闭按比例强制。",
        ["help.partner"] = "标准规则选择中，主规则确定后出现副规则的概率。",
        ["help.reroll"] = "玩家改签重抽时，主规则确定后出现副规则的概率。",
        ["restart_required"] = "需要重启游戏后生效。",
        ["applied_live"] = "已保存，将在下一回合或下一次决策生效。",
        ["reset_intro.done"] = "已重置 3rdeye 初见介绍。",
        ["notes.title"] = "生效时间",
        ["notes.text"] = "除标注“需重启”的项目外，本页设置在下一回合、下一次规则选择、下一次 3rdeye 判定或下一次台词等待开始时生效。规则权重属于模组难度的一部分，固定在内置配置中，不在本页修改。关闭自定义规则选择不会还原终杯宣告的规则效果修改。Hook 路径、日志开关和眼睛图标布局仍请在配置文件中修改。",
    },
}

local ROW_IDS = {}

local function number(value, fallback)
    local n = tonumber(value)
    if n == nil then
        return fallback
    end
    return n
end

local function probability(value, fallback)
    local n = number(value, fallback)
    if n < 0 then
        return 0
    end
    if n > 1 then
        return 1
    end
    return n
end

local function seconds(value, fallback)
    local n = number(value, fallback)
    if n < 0 then
        return 0
    end
    return n
end

local function limits()
    return config.limit or {}
end

local function intro()
    return (config.ui and config.ui.the_3rd_eye_intro) or {}
end

local function marker()
    return (config.ui and config.ui.the_3rd_eye_marker) or {}
end

local function rules()
    return config.rules or {}
end

local function reroll()
    return (config.rules and config.rules.reroll) or {}
end

local function add_row(rows, row)
    if row.id ~= nil then
        ROW_IDS[#ROW_IDS + 1] = row.id
    end
    rows[#rows + 1] = row
end

local function toast(page, text, tone, seconds)
    if type(page.flash) == "function" then
        page:flash(text, seconds or 5)
    end
end

local function build_rows()
    local rows = {}
    local limit = limits()
    local dialogue = intro()
    local rule_cfg = rules()
    local reroll_cfg = reroll()
    local fallback_partner = number(rule_cfg.partner_probability, 0)
    local fallback_reroll_partner = number(reroll_cfg.partner_probability, 0)

    add_row(rows, { type = "header", label = "section.3rdeye" })
    add_row(rows, {
        id = "eye_ratio", type = "slider", label = "limit.ratio", help = "help.ratio",
        min = 0, max = 1, step = 0.05,
        default = number(limit.the_3rd_eye_drunk_ratio_limit, 0.5),
    })
    add_row(rows, {
        id = "eye_time", type = "slider", label = "limit.time", help = "help.time",
        min = 0, max = 100, step = 1,
        default = number(limit.the_3rd_eye_time_limit, 20),
    })
    add_row(rows, {
        id = "eye_restrict", type = "slider", label = "limit.restrict", help = "help.restrict",
        min = 0, max = 10, step = 1,
        default = number(limit.the_3rd_eye_restrict, 4),
    })

    add_row(rows, { type = "header", label = "section.dialogue" })
    add_row(rows, {
        id = "eye_text_enabled", type = "switch", label = "text.enabled", help = "help.text.enabled",
        default = dialogue.enabled ~= false,
    })
    add_row(rows, {
        id = "eye_text_wait", type = "switch", label = "text.wait", help = "help.text.wait",
        default = dialogue.wait_for_native_talk ~= false,
    })
    add_row(rows, {
        id = "eye_text_pause", type = "slider", label = "text.pause", help = "help.text.pause",
        min = 0, max = 10, step = 0.5,
        default = number(dialogue.pause_seconds, 3),
    })
    add_row(rows, {
        id = "eye_text_native_delay", type = "slider", label = "text.native_delay", help = "help.text.native_delay",
        min = 0, max = 20, step = 0.5,
        default = number(dialogue.native_talk_delay_seconds, 4),
    })
    add_row(rows, {
        id = "eye_text_voice_timeout", type = "slider", label = "text.voice_timeout", help = "help.text.voice_timeout",
        min = 1, max = 30, step = 1,
        default = number(dialogue.native_voice_timeout_seconds, 15),
    })
    add_row(rows, {
        id = "eye_text_non_intro_delay", type = "slider", label = "text.non_intro_delay", help = "help.text.non_intro_delay",
        min = 0, max = 20, step = 0.5,
        default = number(dialogue.non_intro_text_delay_seconds, 4),
    })
    add_row(rows, {
        id = "eye_marker_enabled", type = "switch", label = "text.marker", help = "help.text.marker",
        default = marker().enabled ~= false,
    })
    add_row(rows, {
        id = "reset_eye_first_use", type = "button",
        label = "reset_intro", button = "reset_intro.button",
        help = "help.reset_intro",
    })

    add_row(rows, { type = "header", label = "section.rules" })
    add_row(rows, {
        id = "rule_selection_enabled", type = "switch", label = "rule.selection", help = "help.rule.selection",
        default = rule_cfg.selection_enabled ~= false,
    })
    add_row(rows, {
        id = "rule_partner_probability", type = "slider", label = "rule.partner", help = "help.partner",
        min = 0, max = 1, step = 0.05,
        default = fallback_partner,
    })
    add_row(rows, { type = "header", label = "section.force" })
    add_row(rows, {
        id = "rule_force_enabled", type = "switch", label = "rule.force", help = "help.rule.force",
        default = rule_cfg.force_enabled ~= false,
    })
    add_row(rows, {
        id = "rule_force_threshold", type = "slider", label = "force.threshold", help = "help.force",
        min = 0, max = 1, step = 0.05,
        default = number(limit.Rule_regardless_of_turn, 0.6),
    })
    add_row(rows, { type = "header", label = "section.reroll" })
    add_row(rows, {
        id = "rule_reroll_partner_probability", type = "slider",
        label = "rule.reroll_partner", help = "help.reroll",
        min = 0, max = 1, step = 0.05,
        default = fallback_reroll_partner,
    })
    add_row(rows, { type = "header", label = "section.notes" })
    add_row(rows, {
        id = "timing_note", type = "info", label = "notes.title", text = "notes.text",
    })
    return rows
end

function M.apply(id, value)
    if type(id) ~= "string" then
        return false
    end
    if id == "eye_ratio" then
        config.limit = config.limit or {}
        config.limit.the_3rd_eye_drunk_ratio_limit = probability(value, 0.5)
    elseif id == "eye_time" then
        config.limit = config.limit or {}
        config.limit.the_3rd_eye_time_limit = math.floor(number(value, 20))
    elseif id == "eye_restrict" then
        config.limit = config.limit or {}
        config.limit.the_3rd_eye_restrict = math.floor(number(value, 4))
    elseif id == "eye_text_enabled" then
        config.ui = config.ui or {}
        config.ui.the_3rd_eye_intro = config.ui.the_3rd_eye_intro or {}
        config.ui.the_3rd_eye_intro.enabled = value == true
    elseif id == "eye_text_wait" then
        config.ui = config.ui or {}
        config.ui.the_3rd_eye_intro = config.ui.the_3rd_eye_intro or {}
        config.ui.the_3rd_eye_intro.wait_for_native_talk = value == true
    elseif id == "eye_text_pause" then
        config.ui = config.ui or {}
        config.ui.the_3rd_eye_intro = config.ui.the_3rd_eye_intro or {}
        config.ui.the_3rd_eye_intro.pause_seconds = seconds(value, 3)
    elseif id == "eye_text_native_delay" then
        config.ui = config.ui or {}
        config.ui.the_3rd_eye_intro = config.ui.the_3rd_eye_intro or {}
        config.ui.the_3rd_eye_intro.native_talk_delay_seconds = seconds(value, 4)
    elseif id == "eye_text_voice_timeout" then
        config.ui = config.ui or {}
        config.ui.the_3rd_eye_intro = config.ui.the_3rd_eye_intro or {}
        config.ui.the_3rd_eye_intro.native_voice_timeout_seconds = seconds(value, 15)
    elseif id == "eye_text_non_intro_delay" then
        config.ui = config.ui or {}
        config.ui.the_3rd_eye_intro = config.ui.the_3rd_eye_intro or {}
        config.ui.the_3rd_eye_intro.non_intro_text_delay_seconds = seconds(value, 4)
    elseif id == "eye_marker_enabled" then
        config.ui = config.ui or {}
        config.ui.the_3rd_eye_marker = config.ui.the_3rd_eye_marker or {}
        config.ui.the_3rd_eye_marker.enabled = value == true
    elseif id == "rule_selection_enabled" then
        config.rules = config.rules or {}
        config.rules.selection_enabled = value == true
    elseif id == "rule_force_enabled" then
        config.rules = config.rules or {}
        config.rules.force_enabled = value == true
    elseif id == "rule_force_threshold" then
        config.limit = config.limit or {}
        config.limit.Rule_regardless_of_turn = probability(value, 0.6)
    elseif id == "rule_partner_probability" then
        config.rules = config.rules or {}
        config.rules.partner_probability = probability(
            value,
            number(config.rules.partner_probability, 0)
        )
    elseif id == "rule_reroll_partner_probability" then
        config.rules = config.rules or {}
        config.rules.reroll = config.rules.reroll or {}
        config.rules.reroll.partner_probability = probability(
            value,
            number(config.rules.reroll.partner_probability, 0)
        )
    else
        return false
    end
    return true
end

local function install_with_log(log)
    local ok, MSM = pcall(require, "ModSettingsMenu")
    if not ok or type(MSM) ~= "table" or type(MSM.register) ~= "function" then
        return false
    end
    local rows = build_rows()
    local spec = {
        mod = "femme-enhancement",
        title = "title",
        version = "0.1.1",
        api = 1,
        accent = "#7c5cff",
        strings = STRINGS,
        rows = rows,
    }
    local ok_register, page, why = pcall(MSM.register, spec)
    if not ok_register or page == nil then
        if type(log) == "function" then
            log("Settings menu registration skipped: " .. tostring(why or page))
        end
        return false
    end
    M.page = page
    if type(page.onChange) == "function" then
        page:onChange(function(id, value)
            local applied = M.apply(id, value)
            if not applied then
                return
            end
            if id == "eye_marker_enabled" then
                if type(page.setStatus) == "function" then
                    page:setStatus(id, "restart_required", "warn")
                end
                toast(page, "restart_required", "warn", 6)
            else
                toast(page, "applied_live", "ok", 3)
            end
        end)
    end
    if type(page.onButton) == "function" then
        page:onButton(function(id)
            if id ~= "reset_eye_first_use" then
                return
            end
            first_use.clear()
            if type(reset_eye_first_use_handler) == "function" then
                reset_eye_first_use_handler()
            end
            toast(page, "reset_intro.done", "ok", 4)
        end)
    end

    -- Apply saved menu values before main.lua creates startup-dependent
    -- objects (notably the 3rdeye eye marker). page:get reads the menu's saved
    -- file; a missing value returns the row default.
    for _, id in ipairs(ROW_IDS) do
        if type(page.get) == "function" then
            local value = page:get(id)
            if value ~= nil then
                M.apply(id, value)
            end
        end
    end
    M.installed = true
    if type(log) == "function" then
        log("ModSettingsMenu page registered.")
    end
    return true
end

function M.set_eye_first_use_reset_handler(handler)
    reset_eye_first_use_handler = type(handler) == "function" and handler or nil
    return reset_eye_first_use_handler ~= nil
end

function M.install(log)
    if M.installed then
        return true
    end
    local ok, result = pcall(install_with_log, log)
    if not ok then
        if type(log) == "function" then
            log("Settings menu integration failed: " .. tostring(result))
        end
        return false
    end
    return result
end

M._test = {
    apply = M.apply,
    rows = build_rows,
    row_ids = function()
        return ROW_IDS
    end,
    strings = STRINGS,
}

return M
