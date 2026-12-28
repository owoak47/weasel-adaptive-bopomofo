-- adaptive_bopomofo/engine.lua
-- Rime Lua integration: processor, translator, and filter.
-- Uses ONLY verified librime-lua APIs (Lua 5.4, Component.ScriptTranslator,
-- context.commit_notifier, os.clock() ms wall-clock timing on Windows).

local config_mod = require("adaptive_bopomofo.config")
local keymap = require("adaptive_bopomofo.keymap")
local phonology = require("adaptive_bopomofo.phonology")
local profile_mod = require("adaptive_bopomofo.profile")
local corrector = require("adaptive_bopomofo.corrector")
local utils = require("adaptive_bopomofo.utils")

local M = {}

-- Shared per-session state (keyed by schema/user_data_dir so processor, translator, filter cooperate)
local STATE = {
  cfg = nil,
  profile = nil,
  timings = {},          -- timings[i] = dt_ms between key i-1 and key i
  last_key_ms = nil,
  last_input = "",
  raw_only_input = nil,  -- when set, disables correction for current composition (Ctrl+Shift+R)
  last_committed = nil,  -- previous committed CJK word for contextual bigram scoring
  cand_meta = {},        -- cand_meta[text] = { code, kind, edits, channel_logp, is_corr }
  last_raw_valid = true,
  last_latency_ms = 0.0,
}

local function get_profile_path(cfg)
  local udir = rime_api and rime_api.get_user_data_dir and rime_api.get_user_data_dir() or "."
  local fname = (cfg and cfg.profile_filename) or "adaptive_bopomofo_profile.lua"
  return udir .. "/" .. fname
end

local function ensure_initialized(env)
  local schema_cfg = env and env.engine and env.engine.schema and env.engine.schema.config
  if not STATE.cfg then
    STATE.cfg = config_mod.load(schema_cfg)
  end
  if not STATE.profile then
    STATE.profile = profile_mod.new(get_profile_path(STATE.cfg), STATE.cfg)
  end
end

-- Numpad (X11 KP_* keysyms) -> ASCII mapping for calculator mode (`=...)
local KP_TO_CHAR = {
  [0xFFB0] = "0", [0xFFB1] = "1", [0xFFB2] = "2", [0xFFB3] = "3", [0xFFB4] = "4",
  [0xFFB5] = "5", [0xFFB6] = "6", [0xFFB7] = "7", [0xFFB8] = "8", [0xFFB9] = "9",
  [0xFFAE] = ".", -- KP_Decimal
  [0xFFAB] = "+", -- KP_Add
  [0xFFAD] = "-", -- KP_Subtract
  [0xFFAA] = "*", -- KP_Multiply
  [0xFFAF] = "/", -- KP_Divide
  [0xFFBD] = "=", -- KP_Equal
}

local function now_ms()
  return os.clock() * 1000.0
end

local function is_correction_active(ctx)
  if not STATE.cfg or not STATE.cfg.enabled then return false end
  if ctx:get_option("ascii_mode") then return false end
  -- Switch option `adaptive_correction` defaults to true (1)
  local opt = ctx:get_option("adaptive_correction")
  if opt == false then return false end
  if STATE.raw_only_input and STATE.raw_only_input == ctx.input then
    return false
  end
  return true
end

local function is_learning_active(ctx)
  if not STATE.cfg or not STATE.cfg.learning_enabled then return false end
  if ctx:get_option("ascii_mode") then return false end
  local opt = ctx:get_option("adaptive_learning")
  if opt == false then return false end
  return true
end

-- ============================================================================
-- 1. PROCESSOR: Inter-key timing capture, raw-recovery hotkey, commit learning
-- ============================================================================
M.processor = {
  init = function(env)
    ensure_initialized(env)
    STATE.timings = {}
    STATE.last_key_ms = nil
    STATE.last_input = ""
    STATE.raw_only_input = nil
    STATE.cand_meta = {}

    local ctx = env.engine.context
    if ctx and ctx.commit_notifier then
      env._commit_conn = ctx.commit_notifier:connect(function(c)
        local committed = c:get_commit_text()
        if committed and #committed > 0 then
          if is_learning_active(c) and profile_mod.is_safe_cjk_word(committed) then
            local meta = STATE.cand_meta[committed]
            local edits = (meta and meta.is_corr) and meta.edits or nil
            STATE.profile:record_commit(committed, STATE.last_committed, edits, STATE.cfg.learning_rate)
            STATE.last_committed = committed
          elseif profile_mod.is_safe_cjk_word(committed) then
            STATE.last_committed = committed
          else
            -- Non-CJK commit (punctuation, English, numbers): break bigram context
            STATE.last_committed = nil
          end
        end
        STATE.timings = {}
        STATE.last_key_ms = nil
        STATE.last_input = ""
        STATE.raw_only_input = nil
        STATE.cand_meta = {}
      end)
    end
  end,

  func = function(key, env)
    ensure_initialized(env)
    local ctx = env.engine.context
    -- Ignore key releases
    if key:release() then
      return 2 -- kNoop
    end

    -- Hotkey: Ctrl+Shift+R -> Toggle raw sequence recovery for current input
    if ctx:is_composing() and key:ctrl() and key:shift() and (key.keycode == 0x52 or key.keycode == 0x72) then
      if STATE.raw_only_input == ctx.input then
        STATE.raw_only_input = nil
      else
        STATE.raw_only_input = ctx.input
      end
      ctx:refresh_non_confirmed_composition()
      return 1 -- kAccepted
    end

    -- Never record anything in ASCII mode or with Ctrl/Alt modifiers
    if ctx:get_option("ascii_mode") or key:ctrl() or key:alt() then
      return 2
    end

    local kc = key.keycode

    -- Numpad support inside calculator mode (`=...) and when starting `= via KP_Equal
    if STATE.cfg and STATE.cfg.utils_enabled ~= false then
      local cur_in = ctx.input or ""
      if cur_in:sub(1, 2) == "`=" then
        local kp_ch = KP_TO_CHAR[kc]
        if kp_ch and kp_ch ~= "=" then
          ctx:push_input(kp_ch)
          return 1 -- kAccepted
        elseif kc == 0xFF8D then -- KP_Enter: confirm & commit current candidate
          if ctx:has_menu() then
            ctx:confirm_current_selection()
          end
          ctx:commit()
          return 1 -- kAccepted
        end
      elseif cur_in == "`" and kc == 0xFFBD then -- ` + KP_Equal
        ctx:push_input("=")
        return 1 -- kAccepted
      end
    end

    -- Backspace: trim timing buffer
    if kc == 0xFF08 then
      if #STATE.timings > 0 then
        table.remove(STATE.timings)
      end
      STATE.raw_only_input = nil
      return 2
    end

    -- Escape: clear timing buffer
    if kc == 0xFF1B then
      STATE.timings = {}
      STATE.last_key_ms = nil
      STATE.raw_only_input = nil
      return 2
    end

    -- Printable ASCII Bopomofo key: record inter-key interval
    if kc >= 0x20 and kc <= 0x7E then
      local ch = string.char(kc)
      if keymap.is_bopomofo_key(ch) then
        local t = now_ms()
        -- Sync timing array length if composition was cleared/changed externally
        local cur_len = #(ctx.input or "")
        if cur_len == 0 then
          STATE.timings = {}
          STATE.last_key_ms = nil
        elseif #STATE.timings > cur_len then
          while #STATE.timings > cur_len do
            table.remove(STATE.timings)
          end
        end
        local dt = 0.0
        if STATE.last_key_ms and #STATE.timings > 0 then
          dt = math.max(0.0, t - STATE.last_key_ms)
        end
        table.insert(STATE.timings, dt)
        STATE.last_key_ms = t
        STATE.raw_only_input = nil
      end
    end

    return 2 -- kNoop (let Rime's speller & other processors handle the key)
  end,

  fini = function(env)
    if env._commit_conn then
      env._commit_conn:disconnect()
      env._commit_conn = nil
    end
    if STATE.profile and STATE.profile.dirty_commits > 0 then
      STATE.profile:save()
    end
  end,
}

-- ============================================================================
-- 2. TRANSLATOR: Generate probabilistic hypotheses & query native ScriptTranslator
-- ============================================================================
M.translator = {
  init = function(env)
    ensure_initialized(env)
    -- Cache native script_translator for fast, zero-overhead dictionary/LM queries
    local ok, st = pcall(function()
      return Component.ScriptTranslator(env.engine, env.engine.schema, "translator", "script_translator")
    end)
    if ok and st then
      env.script_translator = st
    else
      env.script_translator = nil
    end
  end,

  func = function(input, seg, env)
    ensure_initialized(env)
    local ctx = env.engine.context
    -- Utility shortcuts under "`" prefix (`d, `t, `dt, `w, `u, `=expr, `?)
    if input:sub(1, 1) == "`" then
      if STATE.cfg and STATE.cfg.utils_enabled ~= false then
        utils.translate(input, seg)
      end
      return
    end
    if not env.script_translator then return end
    if not input or #input < 2 then return end
    if not is_correction_active(ctx) then return end

    -- Skip non-Bopomofo patterns
    for i = 1, #input do
      local ch = input:sub(i, i)
      if not keymap.is_bopomofo_key(ch) and ch ~= "'" then
        return
      end
    end

    local t_start = now_ms()
    local cfg = STATE.cfg
    local budget_ms = cfg.time_budget_ms or 6.0

    local hyps, raw_valid = corrector.generate_hypotheses(input, STATE.timings, STATE.profile, cfg)
    STATE.last_raw_valid = raw_valid
    STATE.cand_meta = {}

    local max_per_hyp = (#input >= 9) and 1 or (cfg.max_cands_per_hypothesis or 2)
    local seen_text = {}
    local queried = 0
    local max_queries = (#input >= 9) and 4 or (#hyps)

    for _, h in ipairs(hyps) do
      -- Enforce latency budget (< 10 ms target)
      if queried >= max_queries or (now_ms() - t_start) > budget_ms then
        break
      end

      if not h.is_exact and h.code ~= input then
        queried = queried + 1
        local qseg = Segment(0, #h.code)
        qseg.tags = Set{"abc"}
        local tr = env.script_translator:query(h.code, qseg)
        if tr then
          local taken = 0
          for c in tr:iter() do
            local txt = c.text
            if txt and #txt > 0 then
              -- Only accept full-span matches (avoid single-char prefix fragments for multi-syllable typos)
              local c_span = (c._end - c.start)
              local target_span = #h.code
              if c_span >= target_span or (#h.code <= 4) then
                if not seen_text[txt] then
                  seen_text[txt] = true
                  local hint = ""
                  if cfg.show_correction_hint then
                    hint = "≈" .. keymap.to_zhuyin(h.code)
                  end
                  local nc = Candidate("adaptive_corr", seg.start, seg._end, txt, hint)
                  -- Store native quality on candidate so filter can rank precisely
                  nc.quality = c.quality or 1e-6
                  STATE.cand_meta[txt] = {
                    code = h.code,
                    kind = h.kind,
                    edits = h.edits,
                    channel_logp = h.logp,
                    native_quality = c.quality or 1e-6,
                    is_corr = true,
                  }
                  yield(nc)
                  taken = taken + 1
                  if taken >= max_per_hyp then break end
                end
              end
            end
          end
        end
      end
    end

    STATE.last_latency_ms = now_ms() - t_start
  end,

  fini = function(env)
    env.script_translator = nil
  end,
}

-- ============================================================================
-- 3. FILTER: Context semantic scoring, personal frequency ranking,
--            and low-confidence protection (never force-replace exact #1)
-- ============================================================================
M.filter = {
  init = function(env)
    ensure_initialized(env)
  end,

  func = function(input, env)
    ensure_initialized(env)
    local ctx = env.engine.context
    local cfg = STATE.cfg
    local prof = STATE.profile
    local w = cfg.weights or {}

    if not cfg.enabled or ctx:get_option("ascii_mode") then
      for cand in input:iter() do yield(cand) end
      return
    end

    local exact_list = {}
    local corr_list = {}
    local seen_exact_span = {}
    local now_ts = os.time()
    local prev_word = STATE.last_committed

    -- Lazily pull only the top window (24 candidates = ~5 pages) before ranking,
    -- instead of draining the entire native translator stream on every keystroke!
    local max_collect = 24
    local iter_fn, iter_state, iter_var = input:iter()

    for _ = 1, max_collect do
      local cand = iter_fn(iter_state, iter_var)
      if not cand then break end
      -- Pass utility shortcut candidates straight through without LM reranking
      if cand.type == "adaptive_util" then
        yield(cand)
      else
      local txt = cand.text
      local is_corr = (cand.type == "adaptive_corr")
      local span = math.max(1, (cand._end or 0) - (cand.start or 0))
      local base_q = math.max(cand.quality or 1e-9, 1e-12)
      local lm_logp = math.log(base_q)
      local ctx_bonus = prof:bigram_bonus(prev_word, txt) * (w.context_bigram or 2.2)
      local freq_bonus = prof:unigram_bonus(txt, now_ts) * (w.personal_freq or 1.4)

      if is_corr then
        local meta = STATE.cand_meta[txt]
        local ch_lp = (meta and meta.channel_logp or -2.0) * (w.channel or 1.0)
        local total = lm_logp + ch_lp + ctx_bonus + freq_bonus
        table.insert(corr_list, { cand = cand, score = total, text = txt, span = span })
      else
        if not seen_exact_span[txt] or span > seen_exact_span[txt] then
          seen_exact_span[txt] = span
        end
        local total = lm_logp + ctx_bonus + freq_bonus
        if not STATE.last_raw_valid then
          total = total + (w.illegal_exact_penalty or -4.0)
        end
        table.insert(exact_list, { cand = cand, score = total, text = txt, span = span, orig_idx = #exact_list + 1 })
      end
      end
    end

    -- Deduplicate corrections against exact candidates:
    -- Only discard a correction if an exact candidate ALREADY covers at least the same span
    -- AND the raw input is phonologically valid. Otherwise, let full-span corrections supersede
    -- partial-span exact fragments (e.g. "r8 " -> "家" span 3 beats partial "r" -> "家" span 1).
    local dedup_corr = {}
    local promoted_corr_texts = {}
    for _, item in ipairs(corr_list) do
      local ex_span = seen_exact_span[item.text]
      if ex_span and ex_span >= item.span and STATE.last_raw_valid then
        -- Exact match already covers full span on valid input; skip duplicate correction
      else
        table.insert(dedup_corr, item)
        if ex_span and (item.span > ex_span or not STATE.last_raw_valid) then
          promoted_corr_texts[item.text] = true
        end
      end
    end
    if next(promoted_corr_texts) ~= nil then
      local filtered_exact = {}
      for _, it in ipairs(exact_list) do
        if not promoted_corr_texts[it.text] then
          table.insert(filtered_exact, it)
        end
      end
      exact_list = filtered_exact
    end

    -- Rank exact candidates: preserve longer span coverage first (matching native Rime),
    -- then rank by personal frequency + contextual bigram + native LM quality.
    table.sort(exact_list, function(a, b)
      if a.span ~= b.span then
        return a.span > b.span
      end
      if math.abs(a.score - b.score) > 1e-6 then
        return a.score > b.score
      end
      return a.orig_idx < b.orig_idx
    end)

    -- Rank correction candidates
    table.sort(dedup_corr, function(a, b)
      if a.span ~= b.span then
        return a.span > b.span
      end
      return a.score > b.score
    end)

    local promote_margin = cfg.auto_promote_margin or 3.5

    -- Low-confidence protection:
    -- * If raw input is phonologically VALID and has exact matches:
    --   Only promote a correction above exact #1 if its score beats exact #1 by >= promote_margin.
    --   Otherwise, keep exact #1 first, then interleave top corrections in positions #2+!
    -- * If raw input is phonologically ILLEGAL (likely typo):
    --   Allow high-scoring corrections to rise to #1, while still preserving exact/raw candidates below.
    if #exact_list > 0 and STATE.last_raw_valid then
      local top_exact = exact_list[1]
      local promoted = {}
      local non_promoted = {}
      for _, citem in ipairs(dedup_corr) do
        if citem.score >= (top_exact.score + promote_margin) then
          table.insert(promoted, citem)
        else
          table.insert(non_promoted, citem)
        end
      end

      for _, it in ipairs(promoted) do yield(it.cand) end
      yield(top_exact.cand)
      -- Interleave top corrections right after exact #1 so they are immediately selectable
      local c_idx = 1
      for i = 2, #exact_list do
        if c_idx <= math.min(#non_promoted, 3) and non_promoted[c_idx].score > exact_list[i].score then
          yield(non_promoted[c_idx].cand)
          c_idx = c_idx + 1
        end
        yield(exact_list[i].cand)
      end
      while c_idx <= #non_promoted do
        yield(non_promoted[c_idx].cand)
        c_idx = c_idx + 1
      end
    else
      -- Raw input is illegal or has no exact matches: merge by span & score so best correction leads
      local merged = {}
      for _, it in ipairs(dedup_corr) do table.insert(merged, it) end
      for _, it in ipairs(exact_list) do table.insert(merged, it) end
      table.sort(merged, function(a, b)
        if a.span ~= b.span then return a.span > b.span end
        return a.score > b.score
      end)
      for _, it in ipairs(merged) do yield(it.cand) end
    end

    -- Lazily pass through any remaining candidates only if the user pages further
    for cand in iter_fn, iter_state, iter_var do
      yield(cand)
    end
  end,

  fini = function(env) end,
}

-- Expose internal state for diagnostics/testing
M._STATE = STATE

return M
