# FemmeEnhancement (Unofficial Fan Mod)

【非官方粉丝衍生作品】

本模组为粉丝制作的非官方衍生作品，与 WHO YOU / Alliance Arts Inc. 无任何关联，
未获得官方认可，亦不代表任何官方内容。本模组需要正版《PUKEY GODDESS SHOT TRICK》
方可运行。游戏中的饮酒内容均为虚构，请勿在现实中模仿；未满 20 岁或当地法定饮酒年龄者禁止饮酒。

## 这是什么

不觉得原版的梵·醺儿对亲爱的你太过温柔了吗？本模组让这位爱你爱到想让你死掉的酒魔更会利用规则和酒杯，而不是单纯地把数字调得更大。她有新的透视能力 **3rd Eye**，会根据局势挑更具威胁的梵诡卡，也会在合适的时候避开真正危险的酒。你的卡牌与战术仍然有效，只是她会更努力地反制你。

主要改动：

- **3rd Eye：**满足条件时，梵能看穿所有酒杯，优先避开会让自己醉倒的酒，并更偏好 5 度左右的酒；每次判定有 20% 概率反转结果，但连续开启的硬性上限不会因此被绕过。没有 3rd Eye 时，她也会根据每杯酒被你操作过的次数来猜测哪杯更危险。
- **更聪明的梵诡选择：**无论是正常发放还是玩家付费改签，都会根据双方醉酒程度、硬币数量、手牌数量来调整规则权重；初版与改签仍各自保留独立的基础权重。梵诡强制触发判定同样有 20% 概率反转，但原生规则槽满时的正常提案不受影响。
- **终杯宣告改写：**手中酒诡不再需要醉酒度，并按最高已解锁等级触发；与脑雾同场时需求为 20；若本回合梵未达到醉酒上限，则其醉酒度减半。
- **新规则「回溯」：**生效时将梵与玩家的当前醉酒度都减半；把它改签掉需要 100 硬币。
- **可选的游戏内设置：**使用随包的 ModSettingsMenu 可调整 3rd Eye 条件、台词和规则开关。

本模组不会给玩家削弱能力，也不以明显“作弊”的方式加强女神；但会改变玩法平衡，不一定与其他改动玩法、规则或选杯流程的模组兼容。

## 前置与安装

- RE-UE4SS（需先为游戏安装）：请从 [RE-UE4SS Releases](https://github.com/UE4SS-RE/RE-UE4SS/releases) 或 [experimental-latest](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/experimental-latest) 下载适配 UE 5.8 的版本（当前实测为 `UE4SS_v4.0.0-37-ge88ee20e.zip`），按项目 README 安装；本发布包不包含加载器本体。
- 可选：ModSettingsMenu（不安装时仍可按配置文件默认值运行）

将本目录复制到游戏目录下的：

```text
PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss\Mods\FemmeEnhancement
```

然后确认 `ue4ss\Mods\mods.txt` 中有：

```ini
FemmeEnhancement : 1
```

如果使用随包的 `ModSettingsMenu`，还需把 `ModSettingsMenu`、`shared\ModSettingsMenu` 和
`shared\UEHelpers` 复制到 `ue4ss\Mods\` 对应位置，并启用 `ModSettingsMenu : 1`。源码仓库的
部署脚本会自动完成这些步骤。

安装前请备份存档，通常位于：

```text
%USERPROFILE%\AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\
```

## 配置与卸载

玩家常调配置位于 `Scripts\FemmeEnhancement\config\settings.lua`；规则基础权重、局势修正与改签
费用位于 `config\weight.lua`。如果安装了 ModSettingsMenu，可在游戏内打开配置页调整 3rd Eye
条件、连续开启限制、台词等待、规则选择和强制提案开关；配置页中的“强制开启回合”表示从该回合
起强制开启 3rd Eye，而不是到该回合才第一次考虑启用。

卸载时关闭游戏，删除 `ue4ss\Mods\FemmeEnhancement`，并从 `mods.txt` 移除 `FemmeEnhancement : 1`。
若不再需要设置页，也可移除对应的 ModSettingsMenu 与共享目录。

## 注意

本模组会改变对局行为，使用前请备份存档；出现异常时查看 `ue4ss\UE4SS.log` 中的
`[FemmeEnhancement]` 日志。开发说明和规则 API 见源码仓库中的
`scripts/DEVELOPMENT.md` 与 `docs/rule_api.md`。
