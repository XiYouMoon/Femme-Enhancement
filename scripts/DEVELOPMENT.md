# FemmeEnhancement 开发与实现说明

本文件面向开发者与需要自行调整策略的玩家。玩家安装和玩法概述见仓库根目录的 [README.md](../README.md)。

## 文件与模块

| 路径 | 作用 |
| :--- | :--- |
| `ue4ss_mod/FemmeEnhancement/Scripts/main.lua` | 模组入口、Hook 注册、提交点覆写与 Lua 规则接口暴露 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/game_reader.lua` | 读取公共状态、候选酒杯、本桌酒组和梵诡规则元数据 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/observations.lua` | 构造 `blind` / `3rdeye` 两种隔离观察结构 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/decision.lua` | 不依赖 UE 的选杯决策树 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/interactions.lua` | 每杯酒的玩家用卡观测/修改计数 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/settings_menu.lua` | 注册 ModSettingsMenu 设置页 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/rule_control.lua` | 规则 Hook、强制提案、改签标记和规则生命周期 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/rule_bridge.lua` | 规则 provider、一次性覆盖和最近决策快照 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/rule_framework.lua` | 规则注册、字段覆盖、效果插件和生命周期事件 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/rule_extensions.lua` | 自定义规则入口，当前包含「回溯」 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/rule_effects/` | 规则效果插件，当前包含终杯宣告改写 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/config/settings.lua` | 玩家常调的 3rdeye 限制与规则功能开关 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/config/defaults.lua` | 类路径、Hook 目标、日志、图标布局和对白文本 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/config/policy.lua` | 3rdeye 判定与两种选杯策略 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/config/rule_policy.lua` | 规则强制判定、权重修正与规则选择入口 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/config/weight.lua` | 基础权重、副规则概率、动态权重修正和规则改签费用 |
| `ue4ss_mod/FemmeEnhancement/Scripts/FemmeEnhancement/ue_util.lua` | UE 反射对象安全访问 |
| `scripts/deploy_mod.ps1` | 复制模组、同步可选 ModSettingsMenu 并更新 `mods.txt` |
| `tests/*.lua` | 不依赖游戏的 Lua 离线测试 |
| `docs/rule_api.md` | 同进程 Lua 规则扩展 API 说明 |

模块使用 `FemmeEnhancement.*` 命名空间。规则权重与选杯策略都集中在
`Scripts/FemmeEnhancement/config/`；修改策略不需要改动观察和决策的基础代码。

## 选杯与 3rdeye

`Policy.allow_3rdeye(blind_obs)` 只接收不包含酒内容的盲选观察，决定本回合是否允许透视。
基础条件包括：有生效规则、回合数达到 `config.limit.the_3rd_eye_time_limit`、女神醉酒比例
不低于玩家，或不低于 `the_3rd_eye_drunk_ratio_limit`。时间阈值表示“从该回合开始强制允许”，
不是“到该回合才可以考虑启用”。基础条件成立后仍受 `the_3rd_eye_restrict` 的连续开启限制。
每次实际判定还会以 20% 概率反转基础结果；被反转的开启同样计入连续开启次数，而达到连续上限的
回合无论随机结果如何都保持关闭，硬限制不会被随机性绕过。
同一回合的重复评估按 `(round, turn)` 缓存；跳过或未评估的回合会打断连续计数。
测试可通过 `Policy.set_gate_random(fn)` 替换反转用随机源，它和选杯权重使用的
`Policy.set_random(fn)` 相互独立。

`Policy.choose_blind(obs)` 的低醉酒区间为：

```lua
alcohol <= min(40, max_alcohol * 0.30)
```

盲选只用 `player_card_count` 作为酒精度代理。低醉酒区间中操作次数越多权重越高，但 0 次与
1 次刻意接近；高于低醉酒区间时反向偏好操作次数少的杯子，0 次与 1 次接近、2 次起下降。
权重表位于 `policy.lua` 顶部的 `BLIND_LOW_WEIGHTS` / `BLIND_HIGH_WEIGHTS`。

`Policy.choose_with_3rdeye(obs)` 先根据当前醉酒度、活跃规则倍率和恶魔谕令方向计算预计醉酒结果，
排除会超过上限的杯子；只要存在安全杯就只在安全杯中进行加权随机。权重以 5 度附近为中心，
低于 5 度明显降权，高于 5 度平滑降低；若全部杯子都会超限，则回退到预计醉酒度最低的杯子。
活跃双倍 / 三倍 / 两签同时存在分别按 2 / 3 / 5 倍计算，并避免对已由游戏实时生效的
`effective_abv` 重复乘算。恶魔谕令生效时方向反转，并提高高酒精度杯的权重。

观察由 `observations.lua` 的白名单构造：盲选只含 `index`、`position`、`player_sees`、
`player_card_count` 及公共状态；3rdeye 才额外提供 `drink_id`、`base_abv`、`default_abv`、
`multiplier`、`effective_abv`、`is_special` 和 `tp`。

`player_card_count` 每轮按玻璃对象累计，新的一轮发酒时清零。查验揭开的杯子各计一次，
直接修改目标杯的酒诡卡计一次；不记录酒的内容和具体卡牌。

## 梵诡规则建议与选择

正常、强制和玩家改签后的规则选择都走 `RulePolicy.select_rule_pair`。候选由原生规则元数据与
过滤条件生成；`RulePolicy.base_rule_weight` 读取基础权重，`RulePolicy.modifier_for` 按当前局势
计算动态修正，二者相乘得到候选权重。基础表不会被运行时改写。初次发放使用标准权重表，
改签使用 `weight.lua` 的 `reroll` 权重表；两套基础表都叠加同一套动态修正。

动态修正由 `weight.lua` 的 `modifiers` 配置，包括高/低醉酒比例、硬币阈值、高/低醉酒相关规则组、
双方低醉酒时的倍率规则组，以及手牌很多时的干扰规则组。玩家手牌数量来自
`UBCS_PlayerProgressSubsystem` 的当前手牌数组与上限；只读取数量，不读取手牌内容。

`rule_control.lua` 以原生 `SelectRandomFamSkillItem` 作为统一选择提交点，并通过
`PayFamRuleChangeCost`（不可用时回退 `Change`）标记 `is_player_reroll`。强制提案在原生
`IsFamRuleGaugeFull` / `GetFamRuleGauge` 的 pre-hook 中补满规则槽，避免 Blueprint 阶段过晚。
强制提案的局势阈值判定每次以 20% 概率反转；被反转的“不强制”结果不会阻止原生规则槽在自然满槽时
触发提案，而“强制”结果则仍走原生规则提案流程。
测试可通过 `RulePolicy.set_random(fn)` 替换规则触发反转的随机源。

## 规则改签费用

原生规则的改签费用来自关卡数据中的 `FBCS_WeightedFamSkillItem.ChangeCost`，而不是规则资产上的
字段。运行时创建的「回溯」(`DA_FamSkillItem_9001`) 不在关卡规则表中，因此游戏找不到它的费用项，
回退到原生低档费用 20。`weight.lua` 的 `change_costs` 将这类运行时规则的显示/实扣费用目标设为
100；`rule_control.lua` 在 `GetFamRuleChangeCost` 与 `GetCoinChangeFamRuleCost` 的 post-hook
中，仅对配置内规则按“原值相对 20 的倍率”调整为 100，保留原生免费改签（0），并让其他原生规则
继续使用原生费用。`change_cost_native_fallback` 是识别该回退值的基准。

## ModSettingsMenu 与配置

`settings_menu.lua` 会注册 `femme-enhancement` 页面，按 Ctrl+F10 可打开配置菜单。菜单开关包括
3rdeye 比例/强制开启回合/连续回合限制、3rdeye 台词与等待、规则选择开关、规则强制提案开关、
标准与改签副规则概率。菜单修改会写回配置文件；3rdeye 眼睛图标开关标为需要重启。菜单不会
暴露规则基础权重、动态修正或改签费用，这些仍是模组难度的一部分。

## 回溯规则

`rule_extensions.lua` 通过 `_G.Femme_EnhancementRules` 注册 `DA_FamSkillItem_9001`「回溯」，
效果为在规则生效时把梵与玩家当前醉酒度都减半（向下取整）。它在运行时构造规则资产，复制模板的
`SkillDataMap` 并清空原生效果、视频和脚本引用；图标与展示图使用原生模板素材。设置
`selection_enabled = false` 时停止生成该自定义规则候选，但不会卸载终杯宣告的原生规则资产改写。

## 终杯宣告效果

`rule_effects/last_call.lua` 把原生 `DA_FamSkillItem_0014` 的终杯宣告替换为：

- 接受当回合开始时，将当时手中酒诡的醉酒度需求永久改为 0（仅本次游戏进程）；
- 这些酒诡始终按玩家已解锁的最高等级触发；
- 同回合有脑雾时由原生限制器把需求变为 20；
- 当回合结束且对局未结束时，若梵未达醉酒上限，则把她的当前醉酒度设为 `floor(current / 2)`。

原版效果与描述在卸载时恢复；手牌酒诡的永久需求变化在重启游戏后从原始资产重新加载。

## 扩展接口

`_G.Femme_EnhancementRules` 提供规则注册、字段覆盖、效果插件、provider、一次性覆盖与最近决策
快照接口；事件数据只使用普通 Lua 表，不暴露 UE 对象句柄。完整事件、字段和调用示例见
[`docs/rule_api.md`](../docs/rule_api.md)。

## 离线测试与部署

观察、决策、规则选择和 Hook 编排可用 Lua 5.4 兼容运行时离线测试：

```powershell
lua tests/test_decision.lua
lua tests/test_rules.lua
lua tests/test_rule_control.lua
lua tests/test_last_call.lua
lua tests/test_settings_menu.lua
```

部署脚本会同时复制可选 ModSettingsMenu 与共享依赖，并把两者写入 `mods.txt`。Hook、原生对白、
首次介绍标记、图标注入和规则效果仍应以实际游戏日志 `[FemmeEnhancement]` 为准；离线测试通过
不等于所有原生界面路径都已实机验证。
