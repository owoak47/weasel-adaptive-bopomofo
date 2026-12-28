-- adaptive_bopomofo/utils.lua
-- Lightweight utility shortcuts under the "`" prefix (disjoint from stroke [h,s,p,n,z]):
--   `d / `date  -> Current date in multiple formats (ISO, slash, Chinese, ROC)
--   `t / `time  -> Current time & datetime
--   `dt         -> Full datetime formats
--   `w / `week  -> Day of week (繁中 / 簡稱 / English)
--   `u / `ts    -> Unix timestamp (seconds / ms)
--   `=<expr>    -> Sandboxed calculator (e.g. `=128*4, `=sqrt(144)+2^5)
--   `?          -> Shortcut cheat sheet

local M = {}

local WEEK_ZH = { "日", "一", "二", "三", "四", "五", "六" }
local WEEK_EN = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }

local CALC_ENV = {
  pi = math.pi,
  e = math.exp(1),
  abs = math.abs,
  sqrt = math.sqrt,
  sin = math.sin,
  cos = math.cos,
  tan = math.tan,
  asin = math.asin,
  acos = math.acos,
  atan = math.atan,
  log = math.log,
  log10 = function(x) return math.log(x, 10) end,
  exp = math.exp,
  floor = math.floor,
  ceil = math.ceil,
  min = math.min,
  max = math.max,
  pow = function(a, b) return a ^ b end,
  round = function(x)
    if x >= 0 then return math.floor(x + 0.5) end
    return math.ceil(x - 0.5)
  end,
}

local function format_number(val)
  if type(val) ~= "number" or val ~= val or val == math.huge or val == -math.huge then
    return nil
  end
  if math.abs(val) < 1e15 and val == math.floor(val) then
    return string.format("%.0f", val)
  end
  local s = string.format("%.8f", val)
  s = s:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
  return s
end

-- Safely evaluate a math expression in an empty/math-only Lua 5.4 sandbox
function M.eval_calc(expr)
  if type(expr) ~= "string" or #expr == 0 or #expr > 80 then
    return nil
  end
  -- Reject anything outside digits, operators, parens, dot, comma, spaces, and ASCII letters
  if expr:match("[^0-9a-zA-Z%+%-%*/%%^%(%)%.%,%s]") then
    return nil
  end
  -- Verify every identifier is explicitly whitelisted in CALC_ENV
  for ident in expr:gmatch("[a-zA-Z]+") do
    if CALC_ENV[ident] == nil then
      return nil
    end
  end
  local fn, err = load("return (" .. expr .. ")", "adaptive_calc", "t", CALC_ENV)
  if not fn then
    return nil
  end
  local ok, res = pcall(fn)
  if not ok then
    return nil
  end
  return format_number(res)
end

local function emit(seg, text, comment)
  local cand = Candidate("adaptive_util", seg.start, seg._end, text, comment or "")
  cand.quality = 1000
  yield(cand)
end

function M.translate(input, seg)
  if not input or input:sub(1, 1) ~= "`" then
    return false
  end
  local body = input:sub(2)
  if #body == 0 then
    return false
  end

  local now = os.date("*t")
  local y, m, d = now.year, now.month, now.day
  local roc_y = y - 1911

  -- Date shortcuts: `d, `da, `dat, `date
  if body == "d" or body == "da" or body == "dat" or body == "date" then
    emit(seg, string.format("%04d-%02d-%02d", y, m, d), "〔日期 ISO〕")
    emit(seg, string.format("%04d/%02d/%02d", y, m, d), "〔日期 斜線〕")
    emit(seg, string.format("%d年%d月%d日", y, m, d), "〔日期 中文〕")
    if roc_y > 0 then
      emit(seg, string.format("民國%d年%d月%d日", roc_y, m, d), "〔民國年〕")
    end
    return true
  end

  -- Datetime shortcut: `dt
  if body == "dt" then
    emit(seg, string.format("%04d-%02d-%02d %02d:%02d:%02d", y, m, d, now.hour, now.min, now.sec), "〔日期時間〕")
    emit(seg, string.format("%04d/%02d/%02d %02d:%02d", y, m, d, now.hour, now.min), "〔日期時間〕")
    emit(seg, string.format("%d年%d月%d日 %02d:%02d", y, m, d, now.hour, now.min), "〔中文時間〕")
    return true
  end

  -- Time shortcuts: `t, `ti, `tim, `time
  if body == "t" or body == "ti" or body == "tim" or body == "time" then
    emit(seg, string.format("%02d:%02d", now.hour, now.min), "〔時間〕")
    emit(seg, string.format("%02d:%02d:%02d", now.hour, now.min, now.sec), "〔時間 含秒〕")
    emit(seg, string.format("%04d-%02d-%02d %02d:%02d:%02d", y, m, d, now.hour, now.min, now.sec), "〔完整時間〕")
    return true
  end

  -- Weekday shortcuts: `w, `we, `wee, `week
  if body == "w" or body == "we" or body == "wee" or body == "week" then
    local wd = now.wday or 1
    emit(seg, "星期" .. WEEK_ZH[wd], "〔星期〕")
    emit(seg, "週" .. WEEK_ZH[wd], "〔星期〕")
    emit(seg, WEEK_EN[wd], "〔Weekday〕")
    return true
  end

  -- Unix timestamp shortcuts: `u, `ts
  if body == "u" or body == "ts" then
    local ts = os.time()
    emit(seg, tostring(ts), "〔Unix 秒〕")
    emit(seg, tostring(ts) .. "000", "〔Unix 毫秒〕")
    return true
  end

  -- Sandboxed calculator: `=<expr>
  if body:sub(1, 1) == "=" then
    local expr = body:sub(2)
    if #expr == 0 then
      emit(seg, "=", "〔計算機：輸入如 `=128*4 或 `=sqrt(144)〕")
      return true
    end
    local res = M.eval_calc(expr)
    if res then
      emit(seg, res, "〔=" .. expr .. "〕")
      emit(seg, expr .. " = " .. res, "〔完整算式〕")
    else
      emit(seg, expr, "〔算式輸入中…〕")
    end
    return true
  end

  -- Help / cheat sheet: `?
  if body == "?" then
    emit(seg, "`d", "〔日期：`d / `date〕")
    emit(seg, "`t", "〔時間：`t / `time / `dt〕")
    emit(seg, "`w", "〔星期：`w / `week〕")
    emit(seg, "`u", "〔時間戳：`u / `ts〕")
    emit(seg, "`=1+1", "〔計算機：`=算式〕")
    return true
  end

  return false
end

return M
