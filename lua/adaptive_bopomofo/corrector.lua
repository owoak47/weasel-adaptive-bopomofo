-- adaptive_bopomofo/corrector.lua
-- Probabilistic noisy-channel hypothesis generator for Daqian Bopomofo.
-- Generates multiple ranked valid Bopomofo key sequences given raw input & inter-key timings:
--   1. Adjacent-key mistype probability (2D spatial Gaussian)
--   2. Personal key confusion matrix
--   3. Mandarin syllable legality validation
--   4. Tone error tolerance (wrong tone, adjacent-to-tone key, missing tone)
--   5. Adjacent key transposition (intra-syllable & cross-syllable, timing-aware)
--   6. Key duplication (bounce/double-tap, timing-aware) & omission recovery
--   7. Multi-syllable beam combination into top-K candidate sequences

local keymap = require("adaptive_bopomofo.keymap")
local phonology = require("adaptive_bopomofo.phonology")

local ROLE = keymap.ROLE
local M = {}

-- Cache neighbor table per (radius, sigma)
local _neighbor_cache = {}
local function get_neighbors(cfg)
  local r = cfg.neighbor_radius or 1.45
  local s = cfg.spatial_sigma or 0.95
  local k = string.format("%.2f_%.2f", r, s)
  if not _neighbor_cache[k] then
    _neighbor_cache[k] = keymap.build_neighbor_table(r, s)
  end
  return _neighbor_cache[k]
end

-- Add or update hypothesis in a deduplicated map keyed by canonical code
local function add_hyp(map, code, logp, kind, edits)
  local existing = map[code]
  if not existing or logp > existing.logp then
    map[code] = {
      code = code,
      logp = logp,
      kind = kind,
      edits = edits or {},
    }
  end
end

-- Generate ranked valid hypotheses for a SINGLE raw syllable chunk.
-- `chunk_timings` is an array of inter-key intervals (ms) for each char in `chunk`.
function M.generate_syllable_hypotheses(chunk, chunk_timings, profile, cfg)
  local w = cfg.weights or {}
  local sigma = cfg.spatial_sigma or 0.95
  local fast_ms = cfg.timing_fast_ms or 85
  local slow_ms = cfg.timing_slow_ms or 360
  local neighbors = get_neighbors(cfg)
  local hyps = {}
  local len = #chunk
  if len == 0 then return {} end

  local parsed = phonology.parse_syllable(chunk)

  -- 0. Exact chunk
  if parsed.valid then
    -- Valid Mandarin syllable!
    add_hyp(hyps, parsed.canonical, 0.0, "exact", {})
  elseif parsed.partial and len == 1 then
    -- Single initial/medial still being typed; keep exact
    add_hyp(hyps, chunk, 0.0, "exact", {})
  end

  -- Helper: timing modifier for position i (deliberate slow key -> slightly less likely to be a typo)
  local function slow_penalty(i)
    local dt = chunk_timings and chunk_timings[i] or 0
    if dt >= slow_ms then return -0.35 end
    return 0.0
  end

  -- 1. Duplication / Key-Bounce Removal (e.g., "ssu3" -> "su3", "su33" -> "su3", "suu3" -> "su3")
  if len >= 2 then
    for i = 1, len do
      local ch = chunk:sub(i, i)
      local prev_ch = (i > 1) and chunk:sub(i - 1, i - 1) or nil
      local next_ch = (i < len) and chunk:sub(i + 1, i + 1) or nil
      local is_repeat = (ch == prev_ch) or (ch == next_ch)
      local is_adj_stray = false
      if not is_repeat then
        if prev_ch and keymap.distance(ch, prev_ch) <= 1.35 then is_adj_stray = true end
        if next_ch and keymap.distance(ch, next_ch) <= 1.35 then is_adj_stray = true end
      end

      if is_repeat or is_adj_stray then
        local cand = chunk:sub(1, i - 1) .. chunk:sub(i + 1)
        local cp = phonology.parse_syllable(cand)
        if cp.valid then
          local dt = chunk_timings and chunk_timings[i] or 999
          local lp = (w.duplication or -0.95)
          if is_repeat then
            if dt > 0 and dt <= fast_ms then
              lp = lp + (w.duplication_fast_bonus or 0.50)
            end
          else
            -- Stray adjacent key fat-fingered along with target key
            lp = lp - 0.55
            if dt > 0 and dt <= fast_ms then
              lp = lp + 0.30
            end
          end
          add_hyp(hyps, cp.canonical, lp, "duplicate", {})
        end
      end
    end
  end

  -- 2. Adjacent-key Transposition within syllable (e.g., "us3" -> "su3", "s3u" -> "su3")
  if len >= 2 then
    for i = 1, len - 1 do
      local c1, c2 = chunk:sub(i, i), chunk:sub(i + 1, i + 1)
      if c1 ~= c2 then
        local swapped = chunk:sub(1, i - 1) .. c2 .. c1 .. chunk:sub(i + 2)
        local sp = phonology.parse_syllable(swapped)
        if sp.valid and sp.canonical ~= chunk then
          local dt = chunk_timings and chunk_timings[i + 1] or 999
          local lp = (w.transposition or -1.10)
          if dt > 0 and dt <= fast_ms then
            lp = lp + (w.transposition_fast_bonus or 0.55)
          end
          add_hyp(hyps, sp.canonical, lp, "transpose", {})
        end
      end
    end
  end

  -- 3. Single-key Substitution (Adjacent-key spatial model + Personal confusion matrix)
  for i = 1, len do
    local orig = chunk:sub(i, i)
    local orig_role = ROLE[orig]
    local sp_pen = slow_penalty(i)

    -- 3a. Spatial neighbors
    local nbrs = neighbors[orig]
    if nbrs then
      for _, nb in ipairs(nbrs) do
        local sub = chunk:sub(1, i - 1) .. nb.key .. chunk:sub(i + 1)
        local sp = phonology.parse_syllable(sub)
        if sp.valid then
          local lp = nb.logp + sp_pen
          if profile then
            lp = lp + profile:confusion_bonus(orig, nb.key)
          end
          -- Slight boost if the original syllable was illegal (strong evidence of typo)
          if not parsed.valid then
            lp = lp + 0.45
          end
          add_hyp(hyps, sp.canonical, lp, "adjacent", { { typed = orig, intended = nb.key } })
        end
      end
    end

    -- 3b. Learned personal confusion targets (even if farther than default neighbor radius)
    if profile then
      local learned = profile:get_learned_targets(orig)
      if learned then
        for _, lt in ipairs(learned) do
          local sub = chunk:sub(1, i - 1) .. lt.key .. chunk:sub(i + 1)
          local sp = phonology.parse_syllable(sub)
          if sp.valid then
            local lp = keymap.spatial_logp(orig, lt.key, sigma) + profile:confusion_bonus(orig, lt.key) + sp_pen
            if not parsed.valid then lp = lp + 0.45 end
            add_hyp(hyps, sp.canonical, lp, "confusion", { { typed = orig, intended = lt.key } })
          end
        end
      end
    end

    -- 3c. Tone tolerance: if orig is a tone key, try alternative tones
    if orig_role == "T" and parsed.valid then
      for _, t in ipairs(keymap.TONES) do
        if t ~= orig then
          local sub = parsed.base .. t
          local d = keymap.distance(orig, t)
          local lp = (w.tone_error or -1.15) - math.min(0.6, d * 0.12)
          if profile then
            lp = lp + profile:confusion_bonus(orig, t)
          end
          add_hyp(hyps, sub, lp, "tone", { { typed = orig, intended = t } })
        end
      end
    end
  end

  -- 4. Omission Recovery (missing medial ㄧ/ㄨ/ㄩ or missing tone on incomplete/illegal base)
  if not parsed.valid and not parsed.dup_role and not parsed.unknown then
    -- Case 4a: Missing medial between initial and final (e.g., "r8" -> ㄐㄚ illegal -> insert ㄧ -> ㄐㄧㄚ "ru8")
    if parsed.med == "" and (parsed.init ~= "" or parsed.fin ~= "") then
      local key_if = parsed.init .. "|" .. parsed.fin
      local meds = phonology.VALID_BY_IF[key_if]
      if meds then
        for _, m in ipairs(meds) do
          local cand = parsed.init .. m .. parsed.fin .. parsed.tone
          if phonology.is_valid_syllable(cand) then
            local lp = (w.omission or -0.95)
            -- ㄐㄑㄒ (r,f,v) phonologically require ㄧ/ㄩ; missing medial is very high probability
            if parsed.init == "r" or parsed.init == "f" or parsed.init == "v" then
              lp = lp + 0.35
            end
            add_hyp(hyps, cand, lp, "omission", {})
          end
        end
      end
    end
    -- Case 4b: Missing final when initial+medial alone is invalid
    if parsed.fin == "" and (parsed.init ~= "" or parsed.med ~= "") then
      local key_im = parsed.init .. "|" .. parsed.med
      local fins = phonology.VALID_BY_IM[key_im]
      if fins then
        -- Limit to first 4 to keep candidate fan-out tight
        for idx = 1, math.min(#fins, 4) do
          local cand = parsed.init .. parsed.med .. fins[idx] .. parsed.tone
          if phonology.is_valid_syllable(cand) then
            add_hyp(hyps, cand, (w.omission or -0.95) - 0.35, "omission", {})
          end
        end
      end
    end
  end

  -- 4c. Tone tolerance when a valid base syllable has NO tone yet (add tone-less exact + mild tone completions if needed)
  -- Note: Rime's zhuyin:/abbreviation already matches toneless syllables, so we don't need to explode all 5 tones
  -- unless the last char looks like a mistyped tone key (already handled in 3a when `nb.role == "T"`!).

  -- Sort hypotheses by logp descending
  local list = {}
  for _, h in pairs(hyps) do
    table.insert(list, h)
  end
  table.sort(list, function(a, b)
    if a.logp ~= b.logp then return a.logp > b.logp end
    return a.code < b.code
  end)

  -- Keep top 6 per syllable to bound multi-syllable beam search
  local out = {}
  for i = 1, math.min(#list, 6) do
    out[i] = list[i]
  end
  return out
end

-- Generate top-K complete candidate Bopomofo sequences for the full raw input string.
-- Returns:
--   hypotheses: array of { code, logp, kind, edits, is_exact }
--   raw_is_valid: bool (true if every segmented syllable in raw input is phonologically legal)
function M.generate_hypotheses(raw, timings, profile, cfg)
  cfg = cfg or {}
  local max_hyps = cfg.max_hypotheses or 10
  local slow_ms = cfg.timing_slow_ms or 360
  local fast_ms = cfg.timing_fast_ms or 85
  local w = cfg.weights or {}

  if not raw or #raw == 0 then
    return {}, true
  end

  -- Guard against overly long inputs (latency + privacy protection)
  local max_len = cfg.max_input_length or 44
  if #raw > max_len then
    return { { code = raw, logp = 0.0, kind = "exact", edits = {}, is_exact = true } }, true
  end

  local segs = phonology.segment_keystream(raw, timings, slow_ms)
  if #segs == 0 then
    return {}, true
  end

  local raw_is_valid = true
  local seg_hyps = {}
  local is_long_sentence = (#segs >= 3)
  local max_edited_syls = cfg.max_edited_syllables or 4

  for s_idx, seg in ipairs(segs) do
    local p = phonology.parse_syllable(seg.text)
    local seg_valid = p.valid or (s_idx == #segs and p.partial)
    if not seg_valid then
      raw_is_valid = false
    end
    local sub_t = {}
    if timings then
      for k = seg.start_idx, seg.end_idx do
        table.insert(sub_t, timings[k] or 0)
      end
    end
    local sh = M.generate_syllable_hypotheses(seg.text, sub_t, profile, cfg)
    if #sh == 0 then
      -- Fallback: keep raw chunk with heavy penalty so beam search doesn't collapse
      sh = { { code = seg.text, logp = -4.0, kind = "raw_fallback", edits = {} } }
    end
    -- Smart DP pruning for long sentences (>=3 syllables):
    -- Keep tight fan-out on already-valid syllables (top 2) and richer fan-out on illegal syllables (top 4)
    if is_long_sentence then
      local cap = seg_valid and 2 or 4
      if #sh > cap then
        local trimmed = {}
        for i = 1, cap do trimmed[i] = sh[i] end
        sh = trimmed
      end
    end
    seg_hyps[s_idx] = sh
  end

  -- Dynamic Programming / Viterbi-style Beam Search across syllables:
  -- Supports >=3 simultaneous typos across long sentences in O(N * beam_width) time
  -- by merging identical prefix codes and pruning to top beam_width states at each step.
  local beam_width = is_long_sentence and 8 or math.max(10, max_hyps * 2)
  local beam = { { code = "", logp = 0.0, kinds = {}, edits = {}, edited_count = 0 } }

  for s_idx = 1, #seg_hyps do
    local best_by_code = {}
    for _, state in ipairs(beam) do
      for _, sh in ipairs(seg_hyps[s_idx]) do
        local is_edit = (sh.kind ~= "exact")
        local new_edits_cnt = state.edited_count + (is_edit and 1 or 0)
        if new_edits_cnt <= max_edited_syls then
          local new_code = state.code .. sh.code
          local new_logp = state.logp + sh.logp
          local prev_best = best_by_code[new_code]
          if not prev_best or new_logp > prev_best.logp then
            local merged_edits = {}
            for _, e in ipairs(state.edits) do table.insert(merged_edits, e) end
            for _, e in ipairs(sh.edits) do table.insert(merged_edits, e) end
            local merged_kinds = {}
            for _, kd in ipairs(state.kinds) do table.insert(merged_kinds, kd) end
            if is_edit then table.insert(merged_kinds, sh.kind) end
            best_by_code[new_code] = {
              code = new_code,
              logp = new_logp,
              kinds = merged_kinds,
              edits = merged_edits,
              edited_count = new_edits_cnt,
            }
          end
        end
      end
    end
    local next_beam = {}
    for _, st in pairs(best_by_code) do
      table.insert(next_beam, st)
    end
    table.sort(next_beam, function(a, b) return a.logp > b.logp end)
    beam = {}
    for i = 1, math.min(#next_beam, beam_width) do
      beam[i] = next_beam[i]
    end
  end

  -- Cross-syllable transposition check:
  -- 1) Adjacent swap involving a tone key (e.g., "suc3l3" -> "su3cl3")
  -- 2) Delayed tone shifted 1..2 keys right across next syllable (e.g., "sucl33" -> "su3cl3")
  local results_map = {}
  for _, b in ipairs(beam) do
    local kind = (#b.kinds == 0) and "exact" or table.concat(b.kinds, "+")
    local is_ex = (b.code == raw)
    add_hyp(results_map, b.code, b.logp, kind, b.edits)
    results_map[b.code].is_exact = is_ex
  end

  local function try_cross_candidate(cand_str, dt_idx)
    if cand_str == raw then return end
    local sw_segs = phonology.segment_keystream(cand_str, nil, slow_ms)
    if #sw_segs == 0 then return end
    for _, ss in ipairs(sw_segs) do
      if not phonology.is_valid_syllable(ss.text) then
        return
      end
    end
    local dt = timings and timings[dt_idx] or 999
    local lp = (w.transposition or -1.10)
    if dt > 0 and dt <= fast_ms then
      lp = lp + (w.transposition_fast_bonus or 0.55)
    end
    if not raw_is_valid then lp = lp + 0.55 end
    add_hyp(results_map, cand_str, lp, "cross_transpose", {})
    results_map[cand_str].is_exact = false
  end

  if #raw >= 4 and #raw <= 18 then
    for i = 1, #raw - 1 do
      local c1, c2 = raw:sub(i, i), raw:sub(i + 1, i + 1)
      if c1 ~= c2 and (ROLE[c1] == "T" or ROLE[c2] == "T") then
        local swapped = raw:sub(1, i - 1) .. c2 .. c1 .. raw:sub(i + 2)
        try_cross_candidate(swapped, i + 1)
      end
    end
    -- Check delayed tone (e.g. two tones at end like "sucl33" -> move first tone 2 positions left -> "su3cl3")
    for i = 4, #raw do
      local ch = raw:sub(i, i)
      if ROLE[ch] == "T" then
        for shift = 2, 3 do
          local target = i - shift
          if target >= 2 then
            local moved = raw:sub(1, target) .. ch .. raw:sub(target + 1, i - 1) .. raw:sub(i + 1)
            try_cross_candidate(moved, i)
          end
        end
      end
    end
  end

  local final_list = {}
  for _, h in pairs(results_map) do
    table.insert(final_list, h)
  end
  table.sort(final_list, function(a, b)
    if a.logp ~= b.logp then return a.logp > b.logp end
    return a.code < b.code
  end)

  local top = {}
  for i = 1, math.min(#final_list, max_hyps) do
    top[i] = final_list[i]
  end
  return top, raw_is_valid
end

return M
