-- Non-player-facing defaults and presentation content.
--
-- Class paths, hook targets, logging, debug output, forced-choice detection,
-- interaction targets, the 3rd-eye UI layout and dialogue text live here.
-- Player-facing tuning values are in settings.lua; all rule weights and
-- probabilities live in config/weight.lua.

local config = {}

config.logging = {
    enabled = true,
    prefix = "[FemmeEnhancement]",
}

config.debug = {
    log_decisions = true,
    log_forced_skips = true,
}

config.assets = {
    -- Single commit point used by the native Goddess glass-selection ability.
    select_glass_class = "/Game/Bacchus/Gameplay/Character/Fam/Ability/GA_Fam_SelectGlass.GA_Fam_SelectGlass_C",

    -- Shuffle runs after the player confirms the deal and before the Goddess picks.
    -- The deal's DrinkDeck is captured here, before positions are randomized.
    shuffle_drinks_class = "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_ShuffleDrinksOnBoard.GA_MainGameState_ShuffleDrinksOnBoard_C",

    -- The card phase begins after the shuffle animation/state completes.
    select_trick_card_class = "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_SelectTrickCard.GA_MainGameState_SelectTrickCard_C",

    -- Rule proposal/selection phase; can occur before the drink deal.
    suggest_change_rules_class = "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_SuggestChangeRules.GA_MainGameState_SuggestChangeRules_C",

    -- New deal; used only to discard a stale captured multiset.
    play_drink_to_board_class = "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_PlayDrinkToBoard.GA_MainGameState_PlayDrinkToBoard_C",

    -- Fires as the player finishes the trick-card phase and starts picking a glass.
    select_glass_player_class = "/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_SelectGlassPlayer.GA_MainGameState_SelectGlassPlayer_C",

    -- Native C++ rule picker and rule lifecycle functions.
    select_random_fam_rule_fn = "/Script/Bacchus.BCS_MainGameSubsystem:SelectRandomFamSkillItem",
    pay_fam_rule_change_cost_fn = "/Script/Bacchus.BCS_MainGameSubsystem:PayFamRuleChangeCost",
    fam_rule_change_cost_fn = "/Script/Bacchus.BCS_MainGameSubsystem:GetFamRuleChangeCost",
    coin_change_fam_rule_cost_fn = "/Script/Bacchus.BCS_MainGameSubsystem:GetCoinChangeFamRuleCost",
    apply_fam_skill_combo_fn = "/Script/Bacchus.BCS_MainGameSubsystem:ApplyFamSkillCombo",
    apply_fam_skill_fn = "/Script/Bacchus.BCS_MainGameSubsystem:ApplyFamSkill",

    -- Fallback pool for rule DataAssets when MainGameRule soft references
    -- cannot be resolved.
    fam_rule_path_template = "/Game/Bacchus/Gameplay/MainGame/SkillItem/FamSkill/DA_FamSkillItem_%04d.DA_FamSkillItem_%04d",
    fam_rule_fallback_count = 19,
}

-- A currently active ability from this list means the Goddess has no real choice:
-- all remaining glasses must be consumed. The one-remaining-glass case is handled
-- without this list. Add other forced-multi-glass effects here if needed.
config.forced_all_ability_classes = {
    "GA_SkillEffect_SelectGlassTwice_Fam_C",
}

-- Per-glass "player used a card on this glass" counters.
-- Counts reset whenever a new deal starts.
config.interactions = {
    check_ability_class = "/Game/Bacchus/Gameplay/MainGame/SkillItem/Skill/Ability/GA_SkillEffect_SelectGlass_CheckGlassAlcohol.GA_SkillEffect_SelectGlass_CheckGlassAlcohol_C",
    glass_open_to_player_fn = "/Script/Bacchus.BCS_Glass:OpenToPlayer",

    -- Cards that directly mutate a targeted glass. Each commit increments the
    -- targeted glass once. Destroying a glass with RemoveGlass is intentionally
    -- not counted: a removed glass is no longer selectable.
    modification_hooks = {
        {
            class_path = "/Game/Bacchus/Gameplay/MainGame/SkillItem/Skill/Ability/GA_SkillEffect_SelectGlass_MultiplyAlcohol.GA_SkillEffect_SelectGlass_MultiplyAlcohol_C",
            function_name = "OnSelectedGlass",
        },
        {
            class_path = "/Game/Bacchus/Gameplay/MainGame/SkillItem/Skill/Ability/GA_SkillEffect_SelectGlass_ChangeDrinkByCoinflip.GA_SkillEffect_SelectGlass_ChangeDrinkByCoinflip_C",
            function_name = "OnSelected",
        },
    },
}

-- Rule-selection weights and probabilities live in config/weight.lua.
-- Rule on/off switches live in settings.lua.
config.rules = require("FemmeEnhancement.config.weight")

config.ui = {
    -- Passive eye icon shown when the current turn's decision uses 3rdeye.
    the_3rd_eye_marker = {
        enabled = true,
        asset = "assets/3rd_Eye.png",
        z_order = 995,
        anchor = { X = 0.0, Y = 0.0 },
        -- Keep the marker's top-left at the previous 3rd-eye anchor while the
        -- image grows from the old small marker to 96x96, so it stays aligned
        -- with the top-left HUD element.
        align = { X = 0.0, Y = 0.0 },
        pos = { X = 181.0, Y = 32.0 },
        size = { X = 96.0, Y = 96.0 },
    },

    -- Native in-game dialogue for the 3rd eye. The first-use sequence starts
    -- when the player enters glass selection (click 对决); later texts are
    -- scheduled to appear during the card phase after the drink shuffle.
    the_3rd_eye_intro = {
        enabled = true,
        pause_seconds = 3,

        -- First-use intro: after 对决 the game shows its own random talk. Wait
        -- for its dialogue voice to finish before injecting the first-use
        -- sequence. native_talk_delay_seconds is the fallback wait when no
        -- voice is seen; native_voice_timeout_seconds bounds a voice that
        -- never reports finished.
        wait_for_native_talk = true,
        native_talk_delay_seconds = 4.0,
        native_voice_timeout_seconds = 15.0,
        -- Second and later texts: wait for the card-phase talk voice to
        -- finish, with non_intro_text_delay_seconds as the no-voice fallback,
        -- unless the player has already clicked 对决.
        non_intro_text_delay_seconds = 4.0,
        -- First-ever 3rd-eye use in this save. Each entry supports:
        --   text                required
        --   hold_seconds        optional (defaults to pause_seconds)
        --   show_eye_after      true = fade the eye in when this line ends
        first_use_sequence = {
            {
                text = "以下是对本模组添加的新机制：3rd Eye，或预知眼的首次介绍。",
            },
            {
                text = "都做到这个份上了，那也该拆开一层包装纸了！（这似乎是某个来自镜世界的回音...并不是醺儿在说话，嗯。）",
            },
            {
                text = "当当当当~！隆重介绍————3rd Eye！",
                show_eye_after = true,
            },
            {
                text = "(当界面左上角显示眼睛图标时，梵·醺儿将能够得知所有酒的信息)",
            },
            {
                text = "这只眼睛来源于...掌控着另一个地狱的粉发恶魔，嗯...或者说妖怪？",
            },
            {
                text = "那边一家主营卖酒的食堂的粉发老板娘也在用呢~",
            },
            {
                text = "据说，它能够看穿任何东西的想法。亲爱的，你现在在想些什么呢？",
            },
            {
                text = "绝对不准想着那些妖怪哦。毕竟亲爱的已经有我了嘛。",
            },
            {
                text = "虽然这只是仿造品，但是效果也不错。",
            },
            {
                text = "已经，足够用来让亲爱的醉死过去了哦~",
            },
            {
                text = "附：组合键ctrl+F10可唤起本模组配置菜单。",
            },
        },

        -- Normal lines used after the first-use introduction has completed.
        lines = {
            "亲爱的, 你的小心思，我全部都知道哦~",
            "......呀~！亲爱的你打算往那杯里下猛料呢~",
            "哼哼，亲爱的，让我看看......",
            "真有意思......",
            "亲爱的，你真坏......真的这么想看我吐出来的样子吗?"
        },
    },
}

return config
