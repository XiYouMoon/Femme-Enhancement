-- Reads only the game state needed by FemmeEnhancement's glass-selection policy.
--
-- Two separate information sets are produced:
--   * read_public_context()  : state visible to both sides (no glass contents)
--   * read_candidates()      : glass objects plus true current contents
--   * read_initial_multiset(): the pre-shuffle dealt drink multiset
--
-- observations.lua decides which of these fields are exposed to the policy.

local U = require("FemmeEnhancement.ue_util")

local R = {}

local function first_result(ok, value)
    if ok then
        return value
    end
    return nil
end

local function position_from_handler(handler, glass)
    local ok, display_index = U.call(handler, "GetDisplayIndex", glass)
    if ok and type(display_index) == "number" then
        if display_index > 0 then
            return "left", 0
        elseif display_index == 0 then
            return "center", 1
        else
            return "right", 2
        end
    end
    return nil, nil
end

local function is_available_glass(glass)
    if not U.is_valid(glass) then
        return false
    end
    -- A glass without a drink asset is a spent/removed actor.
    if not U.is_valid(U.get(glass, "DrinkData", nil)) then
        return false
    end
    local ok_selected, selected = U.call(glass, "IsSelectedByDrinker")
    if ok_selected and selected == true then
        return false
    end
    if U.is_valid(U.get(glass, "SelectedBy", nil)) then
        return false
    end
    local ok_hidden, hidden = U.call(glass, "IsHidden")
    if ok_hidden and hidden == true then
        return false
    end
    if U.get(glass, "bActorHiddenInGame", false) == true then
        return false
    end
    return true
end

local function current_glass_info(glass)
    local drink_data = U.get(glass, "DrinkData", nil)
    local base_abv = U.read_drink_base_abv(drink_data)

    local multiplier = 1.0
    local effect = U.get(glass, "EffectToDrink", nil)
    if effect ~= nil then
        local ok, value = pcall(function() return effect.Multiplier end)
        if ok and type(value) == "number" and value > 0 then
            multiplier = value
        end
    end

    local info = {
        drink_id = U.asset_id(drink_data, "DA_Drink", U.get(drink_data, "DrinkID", nil)),
        base_abv = base_abv,
        default_abv = tonumber(U.get(drink_data, "DefaultAlcohol", nil)),
        multiplier = multiplier,
        effective_abv = math.floor((base_abv * multiplier) + 0.5),
        is_special = U.get(drink_data, "bIsSpecial", false) == true,
        tp = tonumber(U.get(drink_data, "TP", 0)) or 0,
        player_sees = U.get(glass, "bIsOpenedToPlayer", false) == true,
    }
    return info
end

function R.find_main_game()
    return U.find_first("BCS_MainGameSubsystem")
end

-- Lightweight turn identity used by the UI visibility watcher.
function R.read_turn_key(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end
    if not U.is_valid(mg) then
        return nil, nil
    end
    local turn = math.floor(tonumber(U.get(mg, "CurrentTurn", 0)) or 0)
    local round = 0
    local ok, value = U.call(mg, "GetCurrentRoundNumber")
    if ok and type(value) == "number" then
        round = math.floor(value)
    end
    return turn, round
end

local function read_drinker(drinker)
    local status = U.get(drinker, "DrinkerStatus", nil)
    if not U.is_valid(status) then
        return { alcohol = 0, max = 0, busted = false }
    end

    local alcohol = tonumber(U.get(status, "AlcoholCurrent", 0)) or 0
    local max_alcohol = tonumber(U.get(status, "AlcoholMax", 0)) or 0
    local busted = U.get(status, "bBusted", nil)
    if busted == nil then
        local ok, value = U.call(status, "IsBusted")
        if ok then
            busted = value
        end
    end
    return {
        alcohol = math.floor(alcohol),
        max = math.floor(max_alcohol),
        busted = busted == true,
    }
end

local function read_active_rule_ids(main_game)
    local assets = {}
    local seen = {}

    local ok, result = U.call(main_game, "GetCurrentFamSkills")
    local raw = {}
    if ok and result ~= nil then
        raw = U.tarray(result)
    else
        raw = U.tarray(U.get(main_game, "CurrentFamSkills", nil))
    end
    local single = U.get(main_game, "CurrentFamSkill", nil)
    if U.is_valid(single) then
        raw[#raw + 1] = single
    end

    for _, asset in ipairs(raw) do
        if U.is_valid(asset) then
            local id = U.asset_id(asset, "DA_FamSkillItem", U.get(asset, "SkillItemID", nil))
            if not seen[id] then
                seen[id] = true
                assets[#assets + 1] = id
            end
        end
    end
    table.sort(assets)
    return assets
end

function R.read_active_rule_ids(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end
    if not U.is_valid(mg) then
        return {}
    end
    return read_active_rule_ids(mg)
end

-- Public state shared by both information modes. No glass contents live here.
function R.read_public_context(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end

    local progress = U.find_first("BCS_PlayerProgressSubsystem")
    local player = read_drinker(U.get(mg, "Player", nil))
    local goddess = read_drinker(U.get(mg, "Bartender", nil))

    local hand_count = 0
    local hand_limit = 0
    if U.is_valid(progress) then
        local ok_hand, hand_items = U.call(progress, "GetCurrentSkillItems")
        if ok_hand and hand_items ~= nil then
            hand_count = #U.tarray(hand_items)
        else
            hand_count = #U.tarray(U.get(progress, "CurrentSkillItems", nil))
        end
        local ok_limit, limit_value = U.call(progress, "GetHandLimit")
        if ok_limit and type(limit_value) == "number" then
            hand_limit = math.floor(limit_value)
        else
            local ok_base, base_limit = U.call(progress, "GetBaseHandLimit")
            if ok_base and type(base_limit) == "number" then
                hand_limit = math.floor(base_limit)
            elseif type(U.get(progress, "BaseHandLimit", nil)) == "number" then
                hand_limit = math.floor(U.get(progress, "BaseHandLimit", 0))
            end
        end
    end
    player.hand_count = hand_count
    player.hand_limit = hand_limit

    local coins = 0
    if U.is_valid(progress) then
        local ok_coin, coin_value = U.call(progress, "GetCoin")
        if not (ok_coin and type(coin_value) == "number") then
            coin_value = U.get(progress, "CurrentCoins", 0)
        end
        coins = math.floor(tonumber(coin_value) or 0)
    end

    local gauge_value = 0
    local ok_gauge, gauge_result = U.call(mg, "GetFamRuleGauge")
    if ok_gauge and type(gauge_result) == "number" then
        gauge_value = math.floor(gauge_result)
    else
        gauge_value = math.floor(tonumber(U.get(mg, "FamRuleGauge", 0)) or 0)
    end

    local gauge_max = 3
    local ok_gauge_max, gauge_max_result = U.call(mg, "GetFamRuleGaugeMax")
    if ok_gauge_max and type(gauge_max_result) == "number" then
        gauge_max = math.floor(gauge_max_result)
    end

    local round_number = 0
    local ok_round, round_result = U.call(mg, "GetCurrentRoundNumber")
    if ok_round and type(round_result) == "number" then
        round_number = math.floor(round_result)
    end

    local turn_number = math.floor(tonumber(U.get(mg, "CurrentTurn", 0)) or 0)

    local lives = 0
    local max_lives = 0
    if U.is_valid(progress) then
        local ok_lp, lp = U.call(progress, "GetLP")
        if ok_lp and type(lp) == "number" then
            lives = math.floor(lp)
        else
            lives = math.floor(tonumber(U.get(progress, "CurrentLP", 0)) or 0)
        end
        max_lives = math.floor(tonumber(U.get(progress, "CurrentMaxLP", 0)) or 0)
    end

    return {
        goddess = goddess,
        player = player,
        rules = {
            active_ids = read_active_rule_ids(mg),
            gauge = gauge_value,
            gauge_max = gauge_max,
        },
        coins = coins,
        hand_count = hand_count,
        hand_limit = hand_limit,
        lives = lives,
        max_lives = max_lives,
        round = round_number,
        turn = turn_number,
    }
end

-- The pre-shuffle dealt multiset. Order is deliberately not preserved: the policy
-- learns which drinks are present, not which glass position contains which drink.
function R.read_initial_multiset(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end
    if not U.is_valid(mg) then
        return {}
    end

    local deck = U.tarray(U.get(mg, "DrinkDeck", nil))
    local drinks = {}
    for _, drink in ipairs(deck) do
        if U.is_valid(drink) then
            drinks[#drinks + 1] = {
                drink_id = U.asset_id(drink, "DA_Drink", U.get(drink, "DrinkID", nil)),
                base_abv = U.read_drink_base_abv(drink),
                is_special = U.get(drink, "bIsSpecial", false) == true,
                tp = tonumber(U.get(drink, "TP", 0)) or 0,
            }
        end
    end

    table.sort(drinks, function(a, b)
        if a.drink_id ~= b.drink_id then
            return a.drink_id < b.drink_id
        end
        return a.base_abv < b.base_abv
    end)
    return drinks
end

-- Returns the selectable glasses in canonical tray order.
--
-- A candidate keeps a reference to the live UObject for the commit hook, plus the
-- true current contents for the 3rd-eye observation builder. build_blind()
-- copies only the whitelisted non-content fields.
function R.read_candidates(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end
    if not U.is_valid(mg) then
        return {}
    end

    local handler = U.get(mg, "GlassPlacementHandler", nil)
    if not U.is_valid(handler) then
        return {}
    end

    local entries = {}
    local function has_entry(glass)
        for _, entry in ipairs(entries) do
            if U.same_uobj(entry.glass, glass) then
                return true
            end
        end
        return false
    end
    local function add_entry(glass, position, rank)
        if not U.is_valid(glass) or has_entry(glass) then
            return
        end
        entries[#entries + 1] = {
            glass = glass,
            position = position,
            rank = rank or (10 + #entries),
        }
    end

    local ok_left, glass_left = U.call(handler, "GetGlassLeft")
    local ok_center, glass_center = U.call(handler, "GetGlassCenter")
    local ok_right, glass_right = U.call(handler, "GetGlassRight")
    add_entry(first_result(ok_left, glass_left), "left", 0)
    add_entry(first_result(ok_center, glass_center), "center", 1)
    add_entry(first_result(ok_right, glass_right), "right", 2)

    -- Slots are authoritative. Only add board entries when canonical slots are missing
    -- (e.g. a glass was removed and the remaining slots are a subset of the tray).
    local board = U.tarray(U.get(handler, "GlassesOnBoard", nil))
    for _, glass in ipairs(board) do
        if #entries >= 3 then
            break
        end
        if U.is_valid(glass) and not has_entry(glass) then
            local position, rank = position_from_handler(handler, glass)
            add_entry(glass, position, rank)
        end
    end

    table.sort(entries, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        return tostring(a.position or "") < tostring(b.position or "")
    end)

    local candidates = {}
    local index = 0
    for _, entry in ipairs(entries) do
        if is_available_glass(entry.glass) then
            local candidate = current_glass_info(entry.glass)
            candidate.index = index
            candidate.position = entry.position or ("slot_" .. tostring(index + 1))
            candidate.glass = entry.glass
            candidates[#candidates + 1] = candidate
            index = index + 1
        end
    end
    return candidates
end

local function ability_is_active(ability)
    local active = U.get(ability, "bIsActive", nil)
    if active ~= nil then
        return active == true
    end
    local ok, value = U.call(ability, "IsActive")
    return ok and value == true
end

-- Returns the class name of an active forced-multi-glass effect, or nil.
function R.find_active_ability(class_names)
    for _, class_name in ipairs(class_names or {}) do
        local objects = U.find_all(class_name)
        if #objects == 0 then
            local one = U.find_first(class_name)
            if one ~= nil then
                objects = { one }
            end
        end
        for _, ability in ipairs(objects) do
            if ability_is_active(ability) then
                return class_name
            end
        end
    end
    return nil
end

-- Femme rule helpers -------------------------------------------------------

local DEFAULT_FAM_RULE_PATH = "/Game/Bacchus/Gameplay/MainGame/SkillItem/FamSkill/DA_FamSkillItem_%04d.DA_FamSkillItem_%04d"

function R.rule_id(asset)
    if not U.is_valid(asset) then
        return nil
    end
    return U.asset_id(asset, "DA_FamSkillItem", U.get(asset, "SkillItemID", nil))
end

function R.read_rule_gauge(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end
    local value = 0
    local ok_value, result = U.call(mg, "GetFamRuleGauge")
    if ok_value and type(result) == "number" then
        value = result
    else
        value = tonumber(U.get(mg, "FamRuleGauge", 0)) or 0
    end
    local max_value = 3
    local ok_max, result_max = U.call(mg, "GetFamRuleGaugeMax")
    if ok_max and type(result_max) == "number" then
        max_value = result_max
    end
    return math.floor(value), math.floor(max_value)
end

function R.read_unlocked_drinks()
    local progress = U.find_first("BCS_PlayerProgressSubsystem")
    if not U.is_valid(progress) then
        return nil
    end
    return U.get(progress, "UnlockedDrinks", nil)
end

function R.read_rule_assets(main_game, options)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end
    if not U.is_valid(mg) then
        return {}
    end
    options = options or {}
    local out = {}
    local seen = {}
    local function add_asset(asset)
        if not U.is_valid(asset) then
            return
        end
        local id = R.rule_id(asset)
        if type(id) == "string" and id ~= "" and id ~= "unknown" and not seen[id] then
            seen[id] = true
            out[#out + 1] = { id = id, asset = asset }
        end
    end

    local rule_data = U.get(mg, "MainGameRule", nil)
    if U.is_valid(rule_data) then
        local soft_list = U.tarray(U.get(rule_data, "FamSkillItemDataAssets", nil))
        for _, soft in ipairs(soft_list) do
            add_asset(U.resolve_soft_asset(soft, "SkillItemID"))
        end
    end

    if #out == 0 then
        local template = options.path_template or DEFAULT_FAM_RULE_PATH
        local count = tonumber(options.fallback_count) or 19
        for i = 1, count do
            local path = string.format(template, i, i)
            local asset = U.static_find(path)
            if not U.is_valid(asset) then
                asset = U.load_class(path)
            end
            add_asset(asset)
        end
    end

    return out
end

function R.rule_metadata(asset)
    if not U.is_valid(asset) then
        return {}
    end
    local name = U.to_text(U.get(asset, "ItemName", nil), "")
    local description = U.to_text(U.get(asset, "ItemDescription", nil), "")
    if description == nil or description == "" then
        description = U.to_text(U.get(asset, "Description", nil), "")
    end
    if description == nil or description == "" then
        description = U.to_text(U.get(asset, "Desc", nil), "")
    end
    return {
        id = R.rule_id(asset),
        name = name or "",
        description = description or "",
        enabled = U.get(asset, "bIsEnabled", true) ~= false,
        required_fam_alcohol_percent = tonumber(U.get(asset, "RequiredFamAlcoholPercent", 0)) or 0,
    }
end

function R.rule_condition_met(asset, unlocked_drinks)
    if not U.is_valid(asset) or unlocked_drinks == nil then
        return true
    end
    local ok, met = U.call(asset, "IsAppearConditionMet", unlocked_drinks)
    if ok and met == false then
        return false
    end
    return true
end

function R.read_pending_rule_ids(main_game)
    local mg = main_game
    if not U.is_valid(mg) then
        mg = R.find_main_game()
    end
    if not U.is_valid(mg) then
        return nil
    end
    local main_asset = U.get(mg, "LastSuggestedFamSkill", nil)
    local partner_asset = U.get(mg, "LastSuggestedFamSkillPartner", nil)
    if not U.is_valid(main_asset) then
        main_asset = U.get(mg, "PendingNextFamSkill", nil)
        partner_asset = U.get(mg, "PendingNextFamSkillPartner", nil)
    end
    if not U.is_valid(main_asset) then
        return nil
    end
    return {
        main_id = R.rule_id(main_asset),
        partner_id = U.is_valid(partner_asset) and R.rule_id(partner_asset) or nil,
    }
end

return R
