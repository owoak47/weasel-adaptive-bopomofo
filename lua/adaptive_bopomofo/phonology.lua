-- adaptive_bopomofo/phonology.lua
-- Complete Mandarin Bopomofo syllable legality table & raw keystream segmenter.
-- Validates all ~412 standard Mandarin (initial, medial, final) combinations in O(1).

local keymap = require("adaptive_bopomofo.keymap")
local ROLE = keymap.ROLE

local M = {}

-- Helper: convert Pinyin-like Zhuyin shorthand into Daqian key sequence.
-- Uses the exact same mapping as Rime's zhuyin.yaml so legality aligns 100% with terra_pinyin.
local SYM_TO_KEY = {
  ["ㄅ"]="1", ["ㄆ"]="q", ["ㄇ"]="a", ["ㄈ"]="z",
  ["ㄉ"]="2", ["ㄊ"]="w", ["ㄋ"]="s", ["ㄌ"]="x",
  ["ㄍ"]="e", ["ㄎ"]="d", ["ㄏ"]="c",
  ["ㄐ"]="r", ["ㄑ"]="f", ["ㄒ"]="v",
  ["ㄓ"]="5", ["ㄔ"]="t", ["ㄕ"]="g", ["ㄖ"]="b",
  ["ㄗ"]="y", ["ㄘ"]="h", ["ㄙ"]="n",
  ["ㄧ"]="u", ["ㄨ"]="j", ["ㄩ"]="m",
  ["ㄚ"]="8", ["ㄛ"]="i", ["ㄜ"]="k", ["ㄝ"]=",",
  ["ㄞ"]="9", ["ㄟ"]="o", ["ㄠ"]="l", ["ㄡ"]=".",
  ["ㄢ"]="0", ["ㄣ"]="p", ["ㄤ"]=";", ["ㄥ"]="/", ["ㄦ"]="-",
}

-- Complete standard Mandarin Zhuyin base syllable inventory (without tone).
-- Covers Taiwan ROC MOE & terra_pinyin standard syllables.
local VALID_ZHUYIN_LIST = {
  -- Zero-initial syllables
  "ㄚ","ㄛ","ㄜ","ㄝ","ㄞ","ㄟ","ㄠ","ㄡ","ㄢ","ㄣ","ㄤ","ㄥ","ㄦ",
  "ㄧ","ㄧㄚ","ㄧㄛ","ㄧㄝ","ㄧㄞ","ㄧㄠ","ㄧㄡ","ㄧㄢ","ㄧㄣ","ㄧㄤ","ㄧㄥ",
  "ㄨ","ㄨㄚ","ㄨㄛ","ㄨㄞ","ㄨㄟ","ㄨㄢ","ㄨㄣ","ㄨㄤ","ㄨㄥ",
  "ㄩ","ㄩㄝ","ㄩㄢ","ㄩㄣ","ㄩㄥ",
  -- ㄅ
  "ㄅㄚ","ㄅㄛ","ㄅㄞ","ㄅㄟ","ㄅㄠ","ㄅㄢ","ㄅㄣ","ㄅㄤ","ㄅㄥ",
  "ㄅㄧ","ㄅㄧㄝ","ㄅㄧㄠ","ㄅㄧㄢ","ㄅㄧㄣ","ㄅㄧㄥ","ㄅㄨ",
  -- ㄆ
  "ㄆㄚ","ㄆㄛ","ㄆㄞ","ㄆㄟ","ㄆㄠ","ㄆㄡ","ㄆㄢ","ㄆㄣ","ㄆㄤ","ㄆㄥ",
  "ㄆㄧ","ㄆㄧㄝ","ㄆㄧㄠ","ㄆㄧㄢ","ㄆㄧㄣ","ㄆㄧㄥ","ㄆㄨ",
  -- ㄇ
  "ㄇㄚ","ㄇㄛ","ㄇㄜ","ㄇㄞ","ㄇㄟ","ㄇㄠ","ㄇㄡ","ㄇㄢ","ㄇㄣ","ㄇㄤ","ㄇㄥ",
  "ㄇㄧ","ㄇㄧㄝ","ㄇㄧㄠ","ㄇㄧㄡ","ㄇㄧㄢ","ㄇㄧㄣ","ㄇㄧㄥ","ㄇㄨ",
  -- ㄈ
  "ㄈㄚ","ㄈㄛ","ㄈㄟ","ㄈㄡ","ㄈㄢ","ㄈㄣ","ㄈㄤ","ㄈㄥ","ㄈㄨ","ㄈㄧㄠ",
  -- ㄉ
  "ㄉㄚ","ㄉㄜ","ㄉㄞ","ㄉㄟ","ㄉㄠ","ㄉㄡ","ㄉㄢ","ㄉㄣ","ㄉㄤ","ㄉㄥ",
  "ㄉㄧ","ㄉㄧㄚ","ㄉㄧㄝ","ㄉㄧㄠ","ㄉㄧㄡ","ㄉㄧㄢ","ㄉㄧㄥ",
  "ㄉㄨ","ㄉㄨㄛ","ㄉㄨㄟ","ㄉㄨㄢ","ㄉㄨㄣ","ㄉㄨㄥ",
  -- ㄊ
  "ㄊㄚ","ㄊㄜ","ㄊㄞ","ㄊㄟ","ㄊㄠ","ㄊㄡ","ㄊㄢ","ㄊㄤ","ㄊㄥ",
  "ㄊㄧ","ㄊㄧㄝ","ㄊㄧㄠ","ㄊㄧㄢ","ㄊㄧㄥ",
  "ㄊㄨ","ㄊㄨㄛ","ㄊㄨㄟ","ㄊㄨㄢ","ㄊㄨㄣ","ㄊㄨㄥ",
  -- ㄋ
  "ㄋㄚ","ㄋㄜ","ㄋㄞ","ㄋㄟ","ㄋㄠ","ㄋㄡ","ㄋㄢ","ㄋㄣ","ㄋㄤ","ㄋㄥ",
  "ㄋㄧ","ㄋㄧㄝ","ㄋㄧㄠ","ㄋㄧㄡ","ㄋㄧㄢ","ㄋㄧㄣ","ㄋㄧㄤ","ㄋㄧㄥ",
  "ㄋㄨ","ㄋㄨㄛ","ㄋㄨㄢ","ㄋㄨㄣ","ㄋㄨㄥ","ㄋㄩ","ㄋㄩㄝ",
  -- ㄌ
  "ㄌㄚ","ㄌㄛ","ㄌㄜ","ㄌㄞ","ㄌㄟ","ㄌㄠ","ㄌㄡ","ㄌㄢ","ㄌㄤ","ㄌㄥ",
  "ㄌㄧ","ㄌㄧㄚ","ㄌㄧㄝ","ㄌㄧㄠ","ㄌㄧㄡ","ㄌㄧㄢ","ㄌㄧㄣ","ㄌㄧㄤ","ㄌㄧㄥ",
  "ㄌㄨ","ㄌㄨㄛ","ㄌㄨㄢ","ㄌㄨㄣ","ㄌㄨㄥ","ㄌㄩ","ㄌㄩㄝ","ㄌㄩㄢ",
  -- ㄍ
  "ㄍㄚ","ㄍㄜ","ㄍㄞ","ㄍㄟ","ㄍㄠ","ㄍㄡ","ㄍㄢ","ㄍㄣ","ㄍㄤ","ㄍㄥ",
  "ㄍㄨ","ㄍㄨㄚ","ㄍㄨㄛ","ㄍㄨㄞ","ㄍㄨㄟ","ㄍㄨㄢ","ㄍㄨㄣ","ㄍㄨㄤ","ㄍㄨㄥ",
  -- ㄎ
  "ㄎㄚ","ㄎㄜ","ㄎㄞ","ㄎㄟ","ㄎㄠ","ㄎㄡ","ㄎㄢ","ㄎㄣ","ㄎㄤ","ㄎㄥ",
  "ㄎㄨ","ㄎㄨㄚ","ㄎㄨㄛ","ㄎㄨㄞ","ㄎㄨㄟ","ㄎㄨㄢ","ㄎㄨㄣ","ㄎㄨㄤ","ㄎㄨㄥ",
  -- ㄏ
  "ㄏㄚ","ㄏㄜ","ㄏㄞ","ㄏㄟ","ㄏㄠ","ㄏㄡ","ㄏㄢ","ㄏㄣ","ㄏㄤ","ㄏㄥ",
  "ㄏㄨ","ㄏㄨㄚ","ㄏㄨㄛ","ㄏㄨㄞ","ㄏㄨㄟ","ㄏㄨㄢ","ㄏㄨㄣ","ㄏㄨㄤ","ㄏㄨㄥ",
  -- ㄐ
  "ㄐㄧ","ㄐㄧㄚ","ㄐㄧㄝ","ㄐㄧㄠ","ㄐㄧㄡ","ㄐㄧㄢ","ㄐㄧㄣ","ㄐㄧㄤ","ㄐㄧㄥ",
  "ㄐㄩ","ㄐㄩㄝ","ㄐㄩㄢ","ㄐㄩㄣ","ㄐㄩㄥ",
  -- ㄑ
  "ㄑㄧ","ㄑㄧㄚ","ㄑㄧㄝ","ㄑㄧㄠ","ㄑㄧㄡ","ㄑㄧㄢ","ㄑㄧㄣ","ㄑㄧㄤ","ㄑㄧㄥ",
  "ㄑㄩ","ㄑㄩㄝ","ㄑㄩㄢ","ㄑㄩㄣ","ㄑㄩㄥ",
  -- ㄒ
  "ㄒㄧ","ㄒㄧㄚ","ㄒㄧㄝ","ㄒㄧㄠ","ㄒㄧㄡ","ㄒㄧㄢ","ㄒㄧㄣ","ㄒㄧㄤ","ㄒㄧㄥ",
  "ㄒㄩ","ㄒㄩㄝ","ㄒㄩㄢ","ㄒㄩㄣ","ㄒㄩㄥ",
  -- ㄓ
  "ㄓ","ㄓㄚ","ㄓㄜ","ㄓㄞ","ㄓㄟ","ㄓㄠ","ㄓㄡ","ㄓㄢ","ㄓㄣ","ㄓㄤ","ㄓㄥ",
  "ㄓㄨ","ㄓㄨㄚ","ㄓㄨㄛ","ㄓㄨㄞ","ㄓㄨㄟ","ㄓㄨㄢ","ㄓㄨㄣ","ㄓㄨㄤ","ㄓㄨㄥ",
  -- ㄔ
  "ㄔ","ㄔㄚ","ㄔㄜ","ㄔㄞ","ㄔㄠ","ㄔㄡ","ㄔㄢ","ㄔㄣ","ㄔㄤ","ㄔㄥ",
  "ㄔㄨ","ㄔㄨㄚ","ㄔㄨㄛ","ㄔㄨㄞ","ㄔㄨㄟ","ㄔㄨㄢ","ㄔㄨㄣ","ㄔㄨㄤ","ㄔㄨㄥ",
  -- ㄕ
  "ㄕ","ㄕㄚ","ㄕㄜ","ㄕㄞ","ㄕㄟ","ㄕㄠ","ㄕㄡ","ㄕㄢ","ㄕㄣ","ㄕㄤ","ㄕㄥ",
  "ㄕㄨ","ㄕㄨㄚ","ㄕㄨㄛ","ㄕㄨㄞ","ㄕㄨㄟ","ㄕㄨㄢ","ㄕㄨㄣ","ㄕㄨㄤ",
  -- ㄖ
  "ㄖ","ㄖㄜ","ㄖㄠ","ㄖㄡ","ㄖㄢ","ㄖㄣ","ㄖㄤ","ㄖㄥ",
  "ㄖㄨ","ㄖㄨㄚ","ㄖㄨㄛ","ㄖㄨㄟ","ㄖㄨㄢ","ㄖㄨㄣ","ㄖㄨㄥ",
  -- ㄗ
  "ㄗ","ㄗㄚ","ㄗㄜ","ㄗㄞ","ㄗㄟ","ㄗㄠ","ㄗㄡ","ㄗㄢ","ㄗㄣ","ㄗㄤ","ㄗㄥ",
  "ㄗㄨ","ㄗㄨㄛ","ㄗㄨㄟ","ㄗㄨㄢ","ㄗㄨㄣ","ㄗㄨㄥ",
  -- ㄘ
  "ㄘ","ㄘㄚ","ㄘㄜ","ㄘㄞ","ㄘㄠ","ㄘㄡ","ㄘㄢ","ㄘㄣ","ㄘㄤ","ㄘㄥ",
  "ㄘㄨ","ㄘㄨㄛ","ㄘㄨㄟ","ㄘㄨㄢ","ㄘㄨㄣ","ㄘㄨㄥ",
  -- ㄙ
  "ㄙ","ㄙㄚ","ㄙㄜ","ㄙㄞ","ㄙㄟ","ㄙㄠ","ㄙㄡ","ㄙㄢ","ㄙㄣ","ㄙㄤ","ㄙㄥ",
  "ㄙㄨ","ㄙㄨㄛ","ㄙㄨㄟ","ㄙㄨㄢ","ㄙㄨㄣ","ㄙㄨㄥ",
}

-- Build O(1) lookup sets:
-- VALID_BASE[daqian_base] = true (canonical I-M-F order, no tone)
-- VALID_PREFIX[daqian_prefix] = true (for partial typing / omission checks)
M.VALID_BASE = {}
M.VALID_PREFIX = {}
M.VALID_BY_IF = {}  -- indexed by (I .. "|" .. F) -> list of valid medials for omission recovery
M.VALID_BY_IM = {}  -- indexed by (I .. "|" .. M) -> list of valid finals for omission recovery

local function zhuyin_to_keys(zstr)
  local parts = {}
  for _, cp in utf8.codes(zstr) do
    local ch = utf8.char(cp)
    local k = SYM_TO_KEY[ch]
    if k then table.insert(parts, k) end
  end
  return table.concat(parts)
end

for _, z in ipairs(VALID_ZHUYIN_LIST) do
  local k = zhuyin_to_keys(z)
  if #k > 0 then
    M.VALID_BASE[k] = true
    for i = 1, #k do
      M.VALID_PREFIX[k:sub(1, i)] = true
    end
    -- Parse into I, M, F
    local init_c, med_c, fin_c = "", "", ""
    for i = 1, #k do
      local c = k:sub(i, i)
      local r = ROLE[c]
      if r == "I" then init_c = c
      elseif r == "M" then med_c = c
      elseif r == "F" then fin_c = c end
    end
    if med_c ~= "" then
      local key_if = init_c .. "|" .. fin_c
      M.VALID_BY_IF[key_if] = M.VALID_BY_IF[key_if] or {}
      table.insert(M.VALID_BY_IF[key_if], med_c)
    end
    if fin_c ~= "" then
      local key_im = init_c .. "|" .. med_c
      M.VALID_BY_IM[key_im] = M.VALID_BY_IM[key_im] or {}
      table.insert(M.VALID_BY_IM[key_im], fin_c)
    end
  end
end

-- Parse a single syllable key chunk into { init, med, fin, tone, valid, canonical, errors }
-- Supports free-order typing (like bopomofo's free_order) while detecting duplicate roles.
function M.parse_syllable(chunk)
  if not chunk or #chunk == 0 then
    return { valid = false, partial = false, canonical = "", base = "", tone = "" }
  end
  local init_c, med_c, fin_c, tone_c = "", "", "", ""
  local dup_role = false
  local unknown = false
  local out_of_order = false
  local last_rank = 0
  local RANK = { I = 1, M = 2, F = 3, T = 4 }

  for i = 1, #chunk do
    local ch = chunk:sub(i, i)
    local r = ROLE[ch]
    if not r then
      unknown = true
    else
      local rk = RANK[r]
      if rk < last_rank then out_of_order = true end
      last_rank = rk
      if r == "I" then
        if init_c ~= "" then dup_role = true else init_c = ch end
      elseif r == "M" then
        if med_c ~= "" then dup_role = true else med_c = ch end
      elseif r == "F" then
        if fin_c ~= "" then dup_role = true else fin_c = ch end
      elseif r == "T" then
        if tone_c ~= "" then dup_role = true else tone_c = ch end
      end
    end
  end

  local base = init_c .. med_c .. fin_c
  local valid_base = (not unknown) and (not dup_role) and (#base > 0) and (M.VALID_BASE[base] == true)
  local partial = (not unknown) and (not dup_role) and (#base > 0) and (M.VALID_PREFIX[base] == true)
  return {
    init = init_c,
    med = med_c,
    fin = fin_c,
    tone = tone_c,
    base = base,
    canonical = base .. tone_c,
    valid = valid_base,
    partial = partial,
    dup_role = dup_role,
    unknown = unknown,
    out_of_order = out_of_order,
  }
end

function M.is_valid_syllable(chunk)
  local p = M.parse_syllable(chunk)
  return p.valid
end

-- Segment a raw keystream into syllable chunks using:
-- 1) Explicit tone markers (' ', '6', '3', '4', '7')
-- 2) Phonological role resets (e.g. seeing an Initial after a Final/Medial/Initial when current chunk already has content)
-- 3) Deliberate inter-key timing pauses (dt > timing_slow_ms) when current chunk is already a valid base syllable
-- Returns array of { text = string, start_idx = int, end_idx = int, has_tone = bool }
function M.segment_keystream(raw, timings, timing_slow_ms)
  timing_slow_ms = timing_slow_ms or 360
  local segs = {}
  local n = #raw
  if n == 0 then return segs end

  local cur_start = 1
  local has_I, has_M, has_F = false, false, false

  local function flush(end_i, has_tone)
    if end_i >= cur_start then
      table.insert(segs, {
        text = raw:sub(cur_start, end_i),
        start_idx = cur_start,
        end_idx = end_i,
        has_tone = has_tone or false,
      })
    end
    cur_start = end_i + 1
    has_I, has_M, has_F = false, false, false
  end

  for i = 1, n do
    local ch = raw:sub(i, i)
    local r = ROLE[ch]
    local dt = (timings and timings[i]) or 0

    -- Check if we should start a new syllable BEFORE index i
    if i > cur_start then
      local cur_chunk = raw:sub(cur_start, i - 1)
      local cur_parsed = M.parse_syllable(cur_chunk)
      if r == "I" and (has_I or has_M or has_F) and cur_parsed.valid then
        -- Wait: don't split on rapid double-tap of the EXACT same initial (e.g. "ssu3")!
        local prev_ch = raw:sub(i - 1, i - 1)
        if not (ch == prev_ch and i == cur_start + 1) then
          flush(i - 1, false)
        end
      elseif dt >= timing_slow_ms and cur_parsed.valid and r ~= "T" then
        -- Deliberate pause after a complete valid syllable -> syllable boundary
        flush(i - 1, false)
      end
    end

    if r == "T" then
      -- If a tone follows another tone immediately (double-tap tone like "su33"), attach to previous segment if possible
      if i == cur_start and #segs > 0 and segs[#segs].has_tone then
        local prev = segs[#segs]
        prev.text = prev.text .. ch
        prev.end_idx = i
        cur_start = i + 1
      else
        flush(i, true)
      end
    elseif r == "I" then
      has_I = true
    elseif r == "M" then
      has_M = true
    elseif r == "F" then
      has_F = true
    end
  end

  if cur_start <= n then
    flush(n, false)
  end

  return segs
end

return M
