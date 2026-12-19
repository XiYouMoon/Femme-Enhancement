-- Small JSON encode and decode for Mod Settings Menu (Lua 5.4, no libraries).
-- encode: tables with only keys 1..n are arrays, other tables are objects. An empty table is {}
-- unless it was made with json.array(). json.null encodes null. NaN and infinities become null.
-- decode: null becomes nil inside objects (the key is left out) and json.null inside arrays,
-- so array positions stay intact.
local json = {}

json.null = setmetatable({}, { __name = "json.null", __tostring = function() return "null" end })
local array_mt = { __name = "json.array" }

function json.array(t)
  return setmetatable(t or {}, array_mt)
end

local escapes = {
  ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
  ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function escape_string(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return escapes[c] or string.format("\\u%04x", c:byte())
  end) .. '"'
end

local function is_array(t)
  if getmetatable(t) == array_mt then return true end
  local n = 0
  for k in pairs(t) do
    if math.type(k) ~= "integer" or k < 1 then return false end
    n = n + 1
  end
  if n == 0 then return false end
  for i = 1, n do
    if t[i] == nil then return false end
  end
  return true
end

local encode_value

local function encode_table(t, depth, seen)
  if depth > 64 then error("json: nesting too deep") end
  if seen[t] then error("json: cycle in table") end
  seen[t] = true
  local out = {}
  if is_array(t) then
    for i = 1, #t do out[i] = encode_value(t[i], depth + 1, seen) end
    seen[t] = nil
    return "[" .. table.concat(out, ",") .. "]"
  end
  local keys = {}
  for k in pairs(t) do
    local tk = type(k)
    if tk == "string" or tk == "number" then keys[#keys + 1] = k end
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do
    out[#out + 1] = escape_string(tostring(k)) .. ":" .. encode_value(t[k], depth + 1, seen)
  end
  seen[t] = nil
  return "{" .. table.concat(out, ",") .. "}"
end

encode_value = function(v, depth, seen)
  local tv = type(v)
  if v == nil or v == json.null then
    return "null"
  elseif tv == "boolean" then
    return v and "true" or "false"
  elseif tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    if math.type(v) == "integer" then return string.format("%d", v) end
    if v == math.floor(v) and math.abs(v) < 2^53 then return string.format("%d", math.floor(v)) end
    return string.format("%.14g", v)
  elseif tv == "string" then
    return escape_string(v)
  elseif tv == "table" then
    return encode_table(v, depth, seen)
  end
  return escape_string(tostring(v))
end

function json.encode(v)
  return encode_value(v, 0, {})
end

-- Decoder ------------------------------------------------------------------

local function decode_error(str, pos, msg)
  error(string.format("json: %s at position %d", msg, pos), 0)
end

local function skip_ws(str, pos)
  local _, e = str:find("^[ \t\r\n]*", pos)
  return e + 1
end

local function utf8_char(cp)
  return utf8.char(cp)
end

local decode_value

local function decode_string(str, pos)
  -- pos points at the opening quote
  local parts = {}
  local i = pos + 1
  while true do
    local c = str:sub(i, i)
    if c == "" then decode_error(str, i, "unterminated string") end
    if c == '"' then
      return table.concat(parts), i + 1
    elseif c == "\\" then
      local e = str:sub(i + 1, i + 1)
      local map = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }
      if map[e] then
        parts[#parts + 1] = map[e]
        i = i + 2
      elseif e == "u" then
        local hex = str:sub(i + 2, i + 5)
        if not hex:match("^%x%x%x%x$") then decode_error(str, i, "bad \\u escape") end
        local cp = tonumber(hex, 16)
        i = i + 6
        if cp >= 0xD800 and cp <= 0xDBFF then
          local lo = str:match("^\\u(%x%x%x%x)", i)
          if lo then
            local lcp = tonumber(lo, 16)
            if lcp >= 0xDC00 and lcp <= 0xDFFF then
              cp = 0x10000 + ((cp - 0xD800) << 10) + (lcp - 0xDC00)
              i = i + 6
            end
          end
        end
        parts[#parts + 1] = utf8_char(cp)
      else
        decode_error(str, i, "bad escape")
      end
    else
      local s, e = str:find('^[^"\\]+', i)
      if s and c:byte() >= 0x20 then
        local chunk = str:sub(s, e)
        if chunk:find("[%z\1-\31]") then decode_error(str, i, "control character in string") end
        parts[#parts + 1] = chunk
        i = e + 1
      else
        decode_error(str, i, "control character in string")
      end
    end
  end
end

local function decode_number(str, pos)
  local s, e = str:find("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
  if not s then decode_error(str, pos, "bad number") end
  local text = str:sub(s, e)
  local n = math.tointeger(tonumber(text)) or tonumber(text)
  if n == nil then decode_error(str, pos, "bad number") end
  return n, e + 1
end

local function decode_array(str, pos, depth)
  local out = json.array({})
  local n = 0
  pos = skip_ws(str, pos + 1)
  if str:sub(pos, pos) == "]" then return out, pos + 1 end
  while true do
    local v
    v, pos = decode_value(str, pos, depth + 1)
    n = n + 1
    if v == nil then v = json.null end
    out[n] = v
    pos = skip_ws(str, pos)
    local c = str:sub(pos, pos)
    if c == "]" then return out, pos + 1 end
    if c ~= "," then decode_error(str, pos, "expected , or ]") end
    pos = skip_ws(str, pos + 1)
  end
end

local function decode_object(str, pos, depth)
  local out = {}
  pos = skip_ws(str, pos + 1)
  if str:sub(pos, pos) == "}" then return out, pos + 1 end
  while true do
    if str:sub(pos, pos) ~= '"' then decode_error(str, pos, "expected key") end
    local key
    key, pos = decode_string(str, pos)
    pos = skip_ws(str, pos)
    if str:sub(pos, pos) ~= ":" then decode_error(str, pos, "expected :") end
    pos = skip_ws(str, pos + 1)
    local v
    v, pos = decode_value(str, pos, depth + 1)
    out[key] = v
    pos = skip_ws(str, pos)
    local c = str:sub(pos, pos)
    if c == "}" then return out, pos + 1 end
    if c ~= "," then decode_error(str, pos, "expected , or }") end
    pos = skip_ws(str, pos + 1)
  end
end

decode_value = function(str, pos, depth)
  if depth > 64 then decode_error(str, pos, "nesting too deep") end
  pos = skip_ws(str, pos)
  local c = str:sub(pos, pos)
  if c == "{" then return decode_object(str, pos, depth)
  elseif c == "[" then return decode_array(str, pos, depth)
  elseif c == '"' then return decode_string(str, pos)
  elseif c == "-" or c:match("%d") then return decode_number(str, pos)
  elseif str:sub(pos, pos + 3) == "true" then return true, pos + 4
  elseif str:sub(pos, pos + 4) == "false" then return false, pos + 5
  elseif str:sub(pos, pos + 3) == "null" then return nil, pos + 4
  end
  decode_error(str, pos, "unexpected character '" .. c .. "'")
end

-- Returns the value, or nil and an error message (never throws).
function json.decode(str)
  if type(str) ~= "string" then return nil, "json: input is not a string" end
  -- Strip a UTF-8 byte order mark (PowerShell 5.1 writes one).
  if str:sub(1, 3) == "\239\187\191" then str = str:sub(4) end
  local ok, v, pos = pcall(decode_value, str, 1, 0)
  if not ok then return nil, v end
  pos = skip_ws(str, pos)
  if pos <= #str then return nil, string.format("json: trailing data at position %d", pos) end
  return v
end

return json
