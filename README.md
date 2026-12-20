# FemmeEnhancement

【非官方粉丝衍生作品】

本模组为粉丝制作的非官方衍生作品，与 WHO YOU / Alliance Arts Inc. 无任何关联，
未获得官方认可，亦不代表任何官方内容。本模组需要正版《PUKEY GODDESS SHOT TRICK》
方可运行。游戏中的饮酒内容均为虚构，请勿在现实中模仿；未满 20 岁或当地法定饮酒年龄者禁止饮酒。

## 模组介绍

不觉得原版的梵·醺儿对亲爱的你太过温柔了吗？不仅会往酒里掺水，甚至还会多给你几条命……拜托，她可是爱你爱到想让你死掉的酒魔啊。所以，本模组着重于优化她的逻辑，她将会采用更有威胁性的行动——想要用地狱之酒把你灌到升天，不动真格恐怕是没有机会呐。

本模组不会对你的能力有任何削弱。因此，原本的 combo 在这里也能起到足够的杀伤效果，但是，毫无疑问地，坐在你对面的她会尽力反制你的行动。

本模组对原版游戏的重要改动或显著不同点：

- 会修改梵使用梵诡卡的频率与规则选择逻辑；
- 会修改某些原版梵诡的效果；
- 新增了一张梵诡卡（如有新梵诡卡的灵感欢迎contact我！）

请注意，本模组为醺儿提供的加强并不会以很“作弊”的形式出现。不存在梵醺儿要喝醉了突然凭空掏出来一张卡给自己减半醉酒度这种桥段，至少她的加强不会比你的卡更超模。我认为表面上的公平对玩家的体验很重要，就像恶魔轮盘里大哥也不会给自己多发几个道具一样。

大概率不能兼容其他对玩法有改变的模组；如有 bug 请立刻告诉我。

## 下载与前置

发布包已包含：

- `FemmeEnhancement` 本体及随包的 `ModSettingsMenu`、`shared\ModSettingsMenu`、`shared\UEHelpers`；
- 部署脚本 `scripts\deploy_mod.ps1` 与开发文档。

请先自行下载并安装 **RE-UE4SS**（本模组和发布包均不包含加载器本体或任何原版游戏资源）：

- 推荐使用支持当前游戏（UE 5.8）的 [RE-UE4SS experimental-latest](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/experimental-latest)；
- 已验证的构建为 `UE4SS_v4.0.0-37-ge88ee20e.zip`，可从 [experimental2 发布页](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/experimental2) 获取；
- 通用的 [RE-UE4SS Releases](https://github.com/UE4SS-RE/RE-UE4SS/releases) 页面也可查看其他版本。

将下载的 RE-UE4SS 压缩包解压到游戏可执行文件所在目录附近（安装后的 `Binaries\Win64` 下应能看到
`dwmapi.dll` 和 `ue4ss\` 目录），然后启动一次游戏确认日志生成。若不知道如何安装和配置 RE-UE4SS，
请先按该项目自己的 README 完成安装。

随包附带的 ModSettingsMenu 已在设置页中提供游戏内配置菜单；不安装它时，本模组仍可使用。如果
ModSettingsMenu 的修改菜单无法打开，请确认 `mods.txt` 中已启用 `ModSettingsMenu : 1`。

## 本模组带来了什么

### 3rd Eye：来自另一个地狱的小玩意...

本模组添加的新机制——**3rd Eye**(贴图素材来源：东方夜雀食堂)，或者可以叫不完善的预知眼\(bushi\)。它触发时，梵·醺儿将能够透视所有的酒杯！

- 也就是说，桌上的三杯酒，她一眼就能看穿哪杯是浸透了恶魔的祝福的工业级酒精！
- 自然，为了不在亲爱的你面前出丑，她显然不太想直接把那一杯 PaB 牌特调乌龙茶一口闷掉……
- 她会更倾向于选择更低酒精度的酒，以期在自己醉倒前把你先行灌醉。
- 不过，尽管她确实很想赢过你，但是果然美酒不可辜负！区区 1 度的“酒”，果然只配称作白开水吧？她实际上会更倾向于选择酒精度至少为 5 的酒。

当然，再喜欢也不能先把自己灌倒，她会首先排除喝完自己就要歇菜的酒。

3rd Eye 的启用遵循一定的条件，和回合数、你与梵的醉酒度均有关联；每次判定还可能以 20% 概率意外反转结果，但连续开启的硬性上限始终有效，不会被随机性突破。你可以在游戏内设置菜单调整它的触发条件和连续开启限制。

即使没有使用3rd Eye，她也并非只是在盲猜：你对每杯酒使用酒诡的次数会被她用于进行决策。

### 更会挑梵诡卡的醺儿

梵会更频繁、更有针对性地使用梵诡卡。规则的选择不仅按基础权重随机，也会根据当前局势发生变动；梵诡强制触发判定同样有 20% 概率反转结果，但原生规则槽满时的正常提案不受影响。以及，出于游戏体验优化的目的，我刻意调低了会永久降低醉酒度上限的梵诡“梵的祝福”的出现率。

### 规则与影响

- **终杯宣告**：原版效果太过滚木了，于是它成为了第一张被改造的实验规则，具体效果请自行体验......我希望它是相对平衡的，大概吧
- **回溯**：本模组新增的梵诡卡，生效时将梵和玩家的当前醉酒度立刻减半。设置中可以关闭该梵诡的生成。
- 欢迎联系我以提供新梵诡与已有梵诡修改的灵感！

## 安装

需要先为游戏安装 **RE-UE4SS**，以及可选的 **ModSettingsMenu**（不安装也能运行，但游戏内设置页将不可用）。

在 `Femme_Enhancement` 文件夹（也就是本 README 所在目录）运行：

```powershell
.\scripts\deploy_mod.ps1
```

如果你当前在游戏根目录，则使用：

```powershell
.\Femme_Enhancement\scripts\deploy_mod.ps1
```

也可以显式指定游戏根目录：

```powershell
.\scripts\deploy_mod.ps1 -GameRoot "D:\Steam\steamapps\common\PUKEY_GODDESS_SHOT_TRICK"
```

脚本会把模组复制到：

```text
<游戏目录>\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss\Mods\FemmeEnhancement
```

同时安装随包提供的 ModSettingsMenu 和共享依赖，并在 `ue4ss\Mods\mods.txt` 中启用 `FemmeEnhancement` 与 `ModSettingsMenu`。部署前请退出游戏。

如果 PowerShell 阻止未签名脚本，可以运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy_mod.ps1
```

**安装前请备份存档。** 实际存档位于：

```text
%USERPROFILE%\AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\
```

## 卸载与停用

在 `Femme_Enhancement` 文件夹运行：

```powershell
.\scripts\deploy_mod.ps1 -Disable
```

如果你当前在游戏根目录，则使用 `.\Femme_Enhancement\scripts\deploy_mod.ps1 -Disable`。

这会移除模组的启用标记，并在 `mods.txt` 中把 `FemmeEnhancement` 设为关闭。若要彻底卸载，请关闭游戏后删除：

```text
<游戏目录>\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss\Mods\FemmeEnhancement
```

如果不再需要随包安装的设置菜单，也可以一并删除 `ModSettingsMenu`、`shared\ModSettingsMenu` 和 `shared\UEHelpers`（若其他模组仍在用这些共享目录，请保留它们）。建议卸载后重启游戏，让游戏重新加载原始规则资产。

## 兼容性

本模组对玩法有实质改动，很可能与其他改变梵行为、规则或选杯流程的模组冲突。请勿同时启用多个接管梵选杯或梵诡规则的模组。安装或更新后若出现异常，请先查看：

```text
<游戏目录>\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss\UE4SS.log
```

并搜索 `[FemmeEnhancement]` 日志，可能的话请交给AI尝试分析，可以在github或N网（或b站？）提交你的issue，我应该都会看的

## 后续更新内容

会尝试适配一些我感觉有意思的mod，然后争取能接入MCP吧，但无论如何请允许我先活过期末...
下一个被改效果的原版梵诡是：梵的祝福————我chovy你祝福给我祝福好了啊，降我上限是几个意思————大致效果应该是增强手牌效力然后回合内酒精度增加值翻倍。
下一张加入的新梵诡是————嗯...我也不知道。

---

如果你对实现细节、配置参数或改签费用处理感兴趣，请阅读 [scripts/DEVELOPMENT.md](scripts/DEVELOPMENT.md)；开发者规则 API 见 [docs/rule_api.md](docs/rule_api.md)。

FemmeEnhancement by 西柚月(github@XiYouMoon N网@199289uwu bilibili@-西柚月-)
