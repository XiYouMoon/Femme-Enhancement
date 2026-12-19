-- Central rule weight/probability configuration.
--
-- This file is the single source of truth for rule selection weights.
-- Settings for 3rdeye limits and rule feature switches are in settings.lua;
-- class paths, logging, UI layout and dialogue text are in defaults.lua.
--
-- Rule weights are intentionally not exposed through ModSettingsMenu.
-- Glass-selection strategy tuning (interaction and preferred-ABV weights) is
-- in config/policy.lua.

local weight = {
    -- Weight used for any rule without an explicit entry below.
    default_weight = 15.0,

    weights = {
        -- DA_FamSkillItem_0001 = 双倍
        -- DA_FamSkillItem_0002 = 三倍
        -- DA_FamSkillItem_0003 = 酒后水
        -- DA_FamSkillItem_0004 = 地狱生命之水
        -- DA_FamSkillItem_0005 = 炼狱七宗罪（未启用）————不知道具体内容
        -- DA_FamSkillItem_0006 = 阿斯塔龙舌兰
        -- DA_FamSkillItem_0007 = 混沌诡计
        -- DA_FamSkillItem_0008 = 殊死一搏
        -- DA_FamSkillItem_0009 = 脑雾
        -- DA_FamSkillItem_0010 = 未启用（缺少本地化名称）————不存在这个规则
        -- DA_FamSkillItem_0011 = 末日决战
        -- DA_FamSkillItem_0012 = 限制
        -- DA_FamSkillItem_0013 = 恶魔谕令
        -- DA_FamSkillItem_0014 = 终杯宣告————本mod对该梵诡效果进行了修改，原版这玩意的存在感实在太滚木了
        -- DA_FamSkillItem_0015 = 宿醉
        -- DA_FamSkillItem_0016 = 障眼洗牌（未启用）————不知道具体内容
        -- DA_FamSkillItem_0017 = 梵的祝福
        -- DA_FamSkillItem_0018 = 禁止
        -- DA_FamSkillItem_0019 = 诡计税
        -- DA_FamSkillItem_9001 = 回溯————本mod尝试加入的新梵诡，效果简单粗暴：双方醉酒度立即减半。欢迎contact我提供新灵感喵
        --
        -- Example:
        -- ["DA_FamSkillItem_0008"] = 2.0,
        ["DA_FamSkillItem_0006"] = 30.0,
        ["DA_FamSkillItem_0007"] = 30.0,
        ["DA_FamSkillItem_0009"] = 30.0,
        ["DA_FamSkillItem_0013"] = 30.0,
        ["DA_FamSkillItem_0017"] = 1.0,  -- 嗯...作者非常非常非常痛恨会对玩家属性造成永久损伤的情况，毫无疑问地，提升这玩意的出现率有助于提升难度...但这样很赤石
        ["DA_FamSkillItem_0019"] = 30.0,
        ["DA_FamSkillItem_0014"] = 10.0, -- 终杯宣告
        ["DA_FamSkillItem_9001"] = 10.0, -- 回溯
    },

    -- Chance that a partner rule appears after a normal main rule.
    partner_probability = 0.7,

    -- Player-paid rule reroll branch. It is independent from the standard
    -- weights above; tune it to make rerolls gentler.
    reroll = {
        default_weight = 20.0,
        weights = {
            -- Rule names are the same as in the standard weights table above.
            -- ["DA_FamSkillItem_0004"] = 0.25,
            -- Backtrack uses its standard weight unless an entry is added here.
            -- 你都花钱重roll了就不折磨你了
        },
        -- Chance that a partner rule appears after a player reroll.
        partner_probability = 0.4,
    },

    -- Dynamic context modifiers. These are multiplied onto the base weights
    -- above at selection time; the base tables are never mutated.
    -- high/low alcohol ratios compare current alcohol to max alcohol.
    modifiers = {
        high_alcohol_ratio = 0.80,
        low_alcohol_ratio = 0.20,
        high_coin_threshold = 200,
        high_hand_ratio = 0.75,
        high_hand_min = 4,
        boost = 1.5,
        reduce = 2 / 3,
        -- Rule IDs are grouped by the context that favors or disfavors them.
        groups = {
            high_goddess_boost = { "DA_FamSkillItem_0003", "DA_FamSkillItem_9001" },
            high_goddess_reduce = { "DA_FamSkillItem_0004", "DA_FamSkillItem_0008" },
            high_player_boost = { "DA_FamSkillItem_0004", "DA_FamSkillItem_0008" },
            high_player_reduce = { "DA_FamSkillItem_0003", "DA_FamSkillItem_9001" },
            coins_high_boost = { "DA_FamSkillItem_0019" },
            both_low_boost = { "DA_FamSkillItem_0001", "DA_FamSkillItem_0002" },
            hand_high_boost = {
                "DA_FamSkillItem_0007",
                "DA_FamSkillItem_0012",
                "DA_FamSkillItem_0018",
                "DA_FamSkillItem_0009",
                "DA_FamSkillItem_0019",
            },
        },
    },

    -- Runtime-created rules are not present in the level's FamSkillItems
    -- table, so native rule-change cost lookup falls back to its low default
    -- (20). These targets are applied as a post-hook on GetFamRuleChangeCost
    -- and GetCoinChangeFamRuleCost; zero-cost free changes are preserved.
    change_costs = {
        ["DA_FamSkillItem_9001"] = 100,
    },
    change_cost_native_fallback = 20,
}

return weight
