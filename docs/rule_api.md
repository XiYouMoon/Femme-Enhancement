# FemmeEnhancement 规则 API

本文件描述 `_G.Femme_EnhancementRules`、规则选择事件和梵诡机制扩展接口。接口位于同进程 UE4SS Lua 环境；本模组不实现 Python 服务、文件/HTTP 传输或异步等待。

## 全局入口

```lua
local Rules = _G.Femme_EnhancementRules
Rules.api_version            -- 1
Rules.register_provider(provider)
Rules.clear_provider()
Rules.submit_override(event, decision)
Rules.clear_overrides([event])
Rules.get_last_plan()
Rules.get_rule_proposal_options()
Rules.request_rule_proposal(options)

Rules.register_rule(spec)
Rules.get_rule_definition(rule_id)
Rules.register_field_override(rule_id, fields)
Rules.register_effect(spec)
Rules.uninstall_effect(effect_id)
Rules.on(event, handler)
```

所有公开表使用普通字符串、数字、布尔和 table；规则候选和选择事件不会暴露 UObject 句柄。请在游戏线程调用 `get_rule_proposal_options()` 等读取游戏状态的方法。

## 强制提案与选择事件

### 事件 `rule_proposal.force`

在原生槽位检查的 pre-hook 中发出：`/Script/Bacchus.BCS_MainGameSubsystem:IsFamRuleGaugeFull` 或
`GetFamRuleGauge` 被 `SuggestChangeRules` 的 Blueprint 函数体调用时。`K2_ActivateAbility` 是 Blueprint
函数，UE4SS 只能在其函数体之后回调，因此不在那里做强制判断。决定为强制时会先补满 `FamRuleGauge`，
再让原生函数体读到满槽并进入提案。

```lua
context = {
    turn = 12,
    round = 3,
    goddess = { alcohol = 18, max = 30, busted = false },
    player = { alcohol = 12, max = 30, hand_count = 3, hand_limit = 6 },
    goddess_ratio = 0.6,
    player_ratio = 0.4,
    coins = 120,
    hand_count = 3,
    hand_limit = 6,
    force_threshold = 0.6,
    gauge = 2,
    gauge_max = 3,
    active_rule_ids = { "DA_FamSkillItem_0009" },
    candidates = { { id = "DA_FamSkillItem_0008", weight = 1.0, ... }, ... },
    force_program = true,
    ...
}
default = { force = true }
```

覆盖值可以是布尔值，或 `{ force = boolean }`。`false` 表示明确取消强制。程序默认由 `RulePolicy.should_force_proposal(ctx)` 给出：梵当前 `alcohol / max_alcohol` 大于等于 `config.limit.Rule_regardless_of_turn` 时强制，并以 20% 概率反转该结果；测试可用 `RulePolicy.set_random(fn)` 注入随机源。`config.rules.force_enabled = false` 时该程序默认恒为 false，且强制 Hook 不再提交强制决策。

### 事件 `rule_pair.select`

在 `/Script/Bacchus.BCS_MainGameSubsystem:SelectRandomFamSkillItem` 的 post-hook 中发出。正常提案、强制提案和玩家改签重抽都使用同一个事件。

```lua
context = {
    turn = 12,
    round = 3,
    player = { alcohol = 12, max = 30, hand_count = 3, hand_limit = 6 },
    goddess_ratio = 0.6,
    player_ratio = 0.4,
    coins = 120,
    hand_count = 3,
    hand_limit = 6,
    active_rule_ids = { ... },
    is_player_reroll = false,
    selection_cause = "standard", -- "standard" 或 "player_reroll"
    previous_main_rule_id = nil,
    previous_partner_rule_id = nil,
    candidates = {
        {
            id = "DA_FamSkillItem_0008",
            name = "殊死一搏",
            description = "",
            source = "native",
            native = true,
            weight = 1.0,
            partner_probability = 0.0,
        },
    },
    partner_probabilities = { ["DA_FamSkillItem_0008"] = 0.0 },
    partner_probability = 0.0, -- 由程序默认主规则对应的概率
    ...
}
default = {
    main_rule_id = "DA_FamSkillItem_0008",
    partner_rule_id = nil,
}
```

覆盖规则：

- `main_rule_id` 省略时沿用 `default.main_rule_id`；提供时必须是当前 `context.candidates` 中的 ID。
- `partner_rule_id` 省略时沿用默认副规则；设为 `false` 或 `""` 明确不出现副规则；提供 ID 时必须存在且不能等于主规则。
- 只改主规则且旧的默认副规则与新主规则冲突时，副规则会被移除。
- 无效 ID、副规则等于主规则或格式错误会拒绝该覆盖并回退程序默认。

程序默认由 `RulePolicy.select_rule_pair` 产生。玩家改签时，`context.is_player_reroll` 为 `true`，并建议使用标准方案和 `config/weight.lua`（运行时映射为 `config.rules.reroll`）中的独立权重/副规则概率。改签标记由原生 `BCS_MainGameSubsystem:PayFamRuleChangeCost` 的 pre-hook 设置，保证早于 `Change()` 选择新规则；`SuggestChangeRules_C:Change` 是 Blueprint 函数，只能作为 post-hook 在 `PayFamRuleChangeCost` 不可用时回退，此时标记可能晚于本次选择。

规则候选的 `weight` 在 `prepare_candidates` 阶段计算：`RulePolicy.base_rule_weight(rule, ctx) * RulePolicy.modifier_for(rule, ctx)`。基础权重来自 `config/weight.lua`，不会被动态修正改写。`modifiers` 中的阈值、增减倍率和 `groups` 规则分组可以调整当前醉酒比例、玩家硬币及手牌数量对各项规则的影响；初次发放和玩家改签都经过同一修正逻辑。

`config.rules.selection_enabled = false` 时规则选择保持原生，不产生选择覆盖，并且回溯等自定义规则不会进入候选；强制提案仍由 `config.rules.force_enabled` 单独控制。该选择开关不会卸载或还原终杯宣告的原生规则效果修改。

## Provider 与覆盖

```lua
Rules.register_provider({
    decide = function(event, context, default)
        if event == "rule_proposal.force" then
            return { force = false } -- 或 nil 使用 program 默认
        end
        if event == "rule_pair.select" then
            return {
                main_rule_id = "DA_FamSkillItem_0008",
                partner_rule_id = false,
            }
        end
        return nil
    end,
})
```

`provider` 可以是带 `decide` 字段的 table，也可以是函数。`decide` 以非 method 形式调用：`decide(event, context, default)`；返回 `nil` 使用程序默认。优先级为：

1. `submit_override` 预置的一次性覆盖；
2. provider 返回值；
3. 程序默认。

若存在一次性覆盖但无效，则直接回退程序默认，不再询问 provider。provider 抛错或返回无效结果时回退程序默认。每次决策都会写入 `get_last_plan()`：

```lua
{
    event = "rule_pair.select",
    context = { ... },
    default = { ... },
    applied = { ... },
    source = "program" | "provider" | "override",
    sequence = 4,
}
```

`decide` 在游戏线程同步调用，适配器不应在其中阻塞等待模型；异步模型的使用方式见下文的暂留/prethink 说明。

`request_rule_proposal` 是强制规则模块的便捷入口：

```lua
Rules.request_rule_proposal({
    force = true,                    -- 省略时默认 true
    main_rule_id = "DA_FamSkillItem_0008",
    partner_rule_id = false,         -- 省略时仅设置强制
})
```

它把强制和选择分别放入一次性覆盖队列。覆盖是 one-shot 的；若强制阶段没有发生，选择覆盖会保留到下一次选规则，因此适配方需要管理自己提交的覆盖或调用 `clear_overrides`。

`get_rule_proposal_options()` 返回当前上下文：候选规则、权重、每个候选的副规则概率、当前 `force_program`，以及改签上下文（如当前存在改签标记）。它是只读选项，不掷出或缓存主/副规则的随机默认；精确的程序默认会作为 `default` 参数传给同步 provider。

## 与其他规则的协作

本模组不负责外部通信或异步决策。其他处理器可以在 `rule_proposal_options` 事件中读取选项，
再用 `submit_override("rule_pair.select", ...)` 或同步 provider 提交选择；需要强制下一轮规则时，
提交 `"rule_proposal.force"` 覆盖或调用 `request_rule_proposal`。强制和选择 Hook 不会阻塞等待
外部处理器；提交的覆盖需要由调用方管理或在适当时调用 `clear_overrides`。

## 梵诡机制框架

框架提供以下注册/扩展能力：

```lua
Rules.register_rule({
    id = "MY_CUSTOM_RULE",
    name = "自定义规则",
    description = "可选描述",
    enabled = true,
    weight = 2.0,                       -- 未配置 config.rules.weights 时使用
    required_fam_alcohol_percent = 0,
    allowed = function(ctx, spec) return true end,
    asset = nativeOrCustomAsset,        -- 或 asset_path / asset_factory(spec, env)
    asset_factory = function(spec, env) end,
})

Rules.register_field_override("DA_FamSkillItem_0008", {
    RequiredFamAlcoholPercent = 25,
    RequiredUnlockedSpecialDrinkCount = 1,
})

Rules.register_effect({
    id = "MY_EFFECT",
    install = function(env) end,
    uninstall = function(env) end,
    on_rule_selected = function(payload, env) end,
    on_rule_applied = function(payload, env) end,
    on_rule_removed = function(payload, env) end,
})
```

- 自定义规则必须提供 `asset`、`asset_path` 或 `asset_factory`；否则记录警告且不会进入候选池。自定义规则 ID 不能与原生规则 ID 冲突。
- 自定义规则也会应用字段覆盖，并按资产的 `bIsEnabled`、`RequiredFamAlcoholPercent`、`IsAppearConditionMet(UnlockedDrinks)` 过滤；`allowed(ctx, spec)` 可追加条件。`asset_factory(spec, env)` 的第一个参数是规则定义，`env` 提供读取工具。
- 字段覆盖会在构建候选池前直接赋给规则 DataAsset 字段；字段名或赋值失败只记录日志。具体可用字段需按实机 DataAsset 反射核对。
- 效果插件安装时得到：

```lua
env = {
    config = config,
    U = require("FemmeEnhancement.ue_util"),
    reader = require("FemmeEnhancement.game_reader"),
    log = function(message) end,
    register_hook = function(target, pre_cb, post_cb) return true end,
    get_active_rule_ids = function() return { ... } end,
    get_rule_asset = function(rule_id) return nil end,
}
```

`Rules.uninstall_effect(effect_id)` 会调用插件的 `uninstall(env)` 并停止其后续生命周期回调（如果插件已安装）。`Rules.on(event, handler)` 可注册不绑定具体效果插件的独立生命周期监听器。

规则生命周期事件目前包括：

- `rule_selected`：加权选择覆盖成功写入后触发，带 `main_rule_id`、`partner_rule_id`、`cause`、`source`。
- `rule_applied` / `rule_removed`：从 `CurrentFamSkills` 差量检测，带 `added`/`removed` 和 `active_rule_ids`。

`rule_extensions.lua` 当前包含自定义规则「回溯」：

- ID：`DA_FamSkillItem_9001`；
- 权重：写在 `config/weight.lua` 的 `weights["DA_FamSkillItem_9001"]` 中，`rule_extensions.lua` 从该表读取；
- 改签费用：运行时规则不在关卡规则表中，原生费用查询会落到 20；`weight.lua` 的 `change_costs` 把回溯的目标费用设为 100，并由费用 Hook 执行；
- 效果：规则实际应用时，将梵和玩家的当前醉酒度均设为原来的二分之一；
- 资产：运行时通过 `asset_factory` 创建 `UBCS_FamSkillItemDataAsset`，`ItemName` 设为「回溯」；`SkillDataMap` 复制自原生规则 0005，并改写 `SkillName` 与各 rank 的 `SkillDescriptionMain`，同时清空原生 `SkillEffects`、视频和脚本引用；图标/展示图复用原生规则 0005 的素材作为占位。

删除 `rule_extensions.lua` 中的注册即可移除该规则。

`rule_effects/last_call.lua` 通过同一 `register_effect` 接口注册规则效果
`FemmeEnhancement.RuleEffect.LastCall`，替换原版终杯宣告（`DA_FamSkillItem_0014`）：

- `on_rule_selected` 记录本回合选择过终杯宣告，`on_rule_applied` 在接受后启用当回合效果；
- 接受回合第一次 `PlayDrinkToBoard` 时，读取一次当前手牌并把其中所有酒诡的醉酒度需求
  永久改为 `0`（仅限本次游戏进程，回合结束/规则移除/卸载均不恢复）；后续进入手牌的
  酒诡不受影响；
- 这些已清零的手牌通过 `GetEffectiveTrickRank` post-hook 按玩家已解锁的最高等级触发，
  规则结束后仍保留该等级覆盖；
- 与脑雾（`DA_FamSkillItem_0009`）同时生效时，由脑雾原生的 `TrickUseRestriction`
  `RequiredAlcoholAddition` 使有效需求为 `20`；
- 当回合结束后、对局未结束时，把低于上限的梵醉酒度设为 `floor(当前值 / 2)`；
- 运行时改写原生规则资产中的终杯宣告效果与描述；卸载时恢复规则资产与描述；不修改
  `CanUseTrick` 或需求计算 Hook。不要在其 Hook 生效时同时启用其他会改写规则/酒诡资产字段的模组。
