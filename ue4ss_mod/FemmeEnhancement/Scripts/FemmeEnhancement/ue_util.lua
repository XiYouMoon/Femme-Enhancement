-- Small UE reflection helpers shared by the FemmeEnhancement bridge.
-- All functions tolerate missing symbols and invalid UObjects.

local U = {}

local function is_scalar(value)
    local t = type(value)
    return t == "nil" or t == "boolean" or t == "number" or t == "string" or t == "function"
end

function U.is_valid(obj)
    if obj == nil or is_scalar(obj) then
        return false
    end
    local ok, valid = pcall(function()
        return obj.IsValid ~= nil and obj:IsValid() == true
    end)
    return ok and valid == true
end

function U.same_uobj(a, b)
    if not U.is_valid(a) or not U.is_valid(b) then
        return false
    end
    local ok_a, addr_a = pcall(function() return a:GetAddress() end)
    local ok_b, addr_b = pcall(function() return b:GetAddress() end)
    if ok_a and ok_b and addr_a ~= nil and addr_b ~= nil then
        return addr_a == addr_b
    end
    return a == b
end

-- Read one reflected property. Returns default if the object, property or access fails.
function U.get(obj, key, default)
    if not U.is_valid(obj) then
        return default
    end
    local ok, value = pcall(function() return obj[key] end)
    if not ok or value == nil then
        return default
    end
    return value
end

-- Call a reflected UFunction and return (ok, result).
function U.call(obj, method, ...)
    if not U.is_valid(obj) then
        return false, nil
    end
    local args = table.pack(...)
    return pcall(function()
        local fn = obj[method]
        if fn == nil then
            error("missing method: " .. tostring(method))
        end
        return fn(obj, table.unpack(args, 1, args.n))
    end)
end

function U.unwrap_param(value)
    if value == nil then
        return nil
    end
    local ok, inner = pcall(function()
        if value.get then
            return value:get()
        end
        return value
    end)
    if ok and inner ~= nil then
        return inner
    end
    return value
end

-- Copy a TArray into a plain Lua array. UE4SS may wrap elements in RemoteUnrealParam.
function U.tarray(value)
    local out = {}
    if value == nil then
        return out
    end
    local ok = pcall(function()
        if value.ForEach then
            value:ForEach(function(_, elem)
                local item = U.unwrap_param(elem)
                if item ~= nil then
                    out[#out + 1] = item
                end
            end)
        else
            for i = 1, #value do
                local item = U.unwrap_param(value[i])
                if item ~= nil then
                    out[#out + 1] = item
                end
            end
        end
    end)
    if not ok then
        return {}
    end
    return out
end

-- Stable key for one live UObject within the current glass/deal tracker.
function U.object_key(obj)
    if not U.is_valid(obj) then
        return nil
    end
    local ok, address = pcall(function() return obj:GetAddress() end)
    if ok and address ~= nil then
        return tostring(address)
    end
    return tostring(obj)
end

function U.find_first(class_name)
    if type(FindFirstOf) ~= "function" then
        return nil
    end
    local ok, obj = pcall(FindFirstOf, class_name)
    if ok and U.is_valid(obj) then
        return obj
    end
    return nil
end

function U.find_all(class_name)
    if type(FindAllOf) ~= "function" then
        return {}
    end
    local ok, list = pcall(FindAllOf, class_name)
    if not ok or type(list) ~= "table" then
        return {}
    end
    local out = {}
    for _, obj in ipairs(list) do
        if U.is_valid(obj) then
            out[#out + 1] = obj
        end
    end
    return out
end

function U.static_find(path)
    if type(path) ~= "string" or path == "" or type(StaticFindObject) ~= "function" then
        return nil
    end
    local ok, obj = pcall(StaticFindObject, path)
    if ok and U.is_valid(obj) then
        return obj
    end
    return nil
end

function U.load_class(path)
    local obj = U.static_find(path)
    if U.is_valid(obj) then
        return obj
    end
    if type(LoadAsset) == "function" then
        local ok, loaded = pcall(LoadAsset, path)
        if ok and U.is_valid(loaded) then
            return loaded
        end
    end
    return nil
end

function U.make_fname(text)
    local str = tostring(text or "")
    if FName ~= nil then
        local ok, value = pcall(FName, str)
        if ok and value ~= nil then
            return value
        end
    end
    return str
end

function U.make_ftext(text)
    local value = tostring(text or "")
    if FText ~= nil then
        local ok, ft = pcall(FText, value)
        if ok and ft ~= nil then
            return ft
        end
    end
    local ok_h, helpers = pcall(require, "UEHelpers")
    if ok_h and helpers and type(helpers.GetKismetTextLibrary) == "function" then
        local ok_lib, library = pcall(helpers.GetKismetTextLibrary)
        if ok_lib and U.is_valid(library) then
            local ok_conv, ft = U.call(library, "Conv_StringToText", value)
            if ok_conv and ft ~= nil then
                return ft
            end
        end
    end
    return value
end

-- Convert an FText/string-like reflected value to a plain Lua string. The
-- fallback keeps display metadata optional instead of failing rule reads.
function U.to_text(value, default)
    if value == nil then
        return default
    end
    if type(value) == "string" then
        return value
    end
    local ok, str = pcall(function()
        if value.ToString then
            return value:ToString()
        end
        return tostring(value)
    end)
    if ok and type(str) == "string" then
        return str
    end
    return default
end

-- Resolve a TSoftObjectPtr or a direct UObject reference. A TSoftObjectPtr can
-- pass IsValid() without being the asset itself, so check the expected
-- property before accepting an already-dereferenced value.
function U.resolve_soft_asset(soft_ptr, expected_prop)
    if soft_ptr == nil then
        return nil
    end
    local already = U.unwrap_param(soft_ptr)
    if U.is_valid(already)
        and (expected_prop == nil or U.get(already, expected_prop, nil) ~= nil) then
        return already
    end
    local ok, obj = pcall(function()
        if soft_ptr.Get then
            local got = U.unwrap_param(soft_ptr:Get())
            if U.is_valid(got) then
                return got
            end
        end
        if soft_ptr.ToSoftObjectPath then
            local path_obj = soft_ptr:ToSoftObjectPath()
            local path = nil
            if path_obj ~= nil then
                path = path_obj:ToString()
            end
            if type(path) == "string" and path ~= "" then
                local found = U.static_find(path)
                if U.is_valid(found) then
                    return found
                end
                if type(LoadAsset) == "function" then
                    local ok_load, loaded = pcall(LoadAsset, path)
                    if ok_load and U.is_valid(loaded) then
                        return loaded
                    end
                end
            end
        end
        return nil
    end)
    if ok and U.is_valid(obj)
        and (expected_prop == nil or U.get(obj, expected_prop, nil) ~= nil) then
        return obj
    end
    return nil
end

function U.get_player_controller()
    local ok_h, helpers = pcall(require, "UEHelpers")
    if ok_h and helpers and type(helpers.GetPlayerController) == "function" then
        local ok_pc, pc = pcall(helpers.GetPlayerController)
        if ok_pc and U.is_valid(pc) then
            return pc
        end
    end
    return U.find_first("BP_PlayerController_MainGame_C") or U.find_first("PlayerController")
end

function U.asset_id(asset, prefix, numeric_id)
    local id = tonumber(numeric_id)
    if id ~= nil then
        return string.format("%s_%04d", prefix or "DA_Asset", id)
    end
    if U.is_valid(asset) then
        local ok, name = pcall(function()
            return asset:GetFName():ToString()
        end)
        if ok and type(name) == "string" and name ~= "" and name ~= "None" then
            return name
        end
    end
    return prefix or "unknown"
end

-- Live-verified order used by the existing bridge: Alcohol/DefaultAlcohol/FinalAlcohol/ResultAlcohol.
function U.read_drink_base_abv(drink_data)
    if not U.is_valid(drink_data) then
        return 0
    end
    for _, key in ipairs({ "Alcohol", "DefaultAlcohol", "FinalAlcohol", "ResultAlcohol" }) do
        local value = tonumber(U.get(drink_data, key, nil))
        if value ~= nil then
            return value
        end
    end
    return 0
end

function U.deep_copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[U.deep_copy(k)] = U.deep_copy(v)
    end
    return out
end

return U
