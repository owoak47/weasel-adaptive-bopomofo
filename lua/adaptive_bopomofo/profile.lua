-- adaptive_bopomofo/profile.lua
-- Personalization & continuous learning store:
--   * Learned key confusion matrix: confusion[typed][intended] = count
--   * Personal word frequency:      unigrams[word] = { c = count, t = last_ts }
--   * Contextual bigram model:      bigrams[prev_word][word] = count
-- Privacy guarantees:
--   * Only stores CJK Hanzi words (never passwords, ASCII, digits, URLs, emails).
--   * Only stores single-character Daqian Bopomofo key pairs in confusion matrix.
--   * Stored locally in a plain, human-inspectable Lua data file that can be
--     reset, exported, or imported at any time.

local keymap = require("adaptive_bopomofo.keymap")

-- Optional offline static Traditional Chinese bigram table (built from essay.txt)
local ok_sb, STATIC_BIGRAMS = pcall(require, "adaptive_bopomofo.static_bigram")
if not ok_sb or type(STATIC_BIGRAMS) ~= "table" then
  STATIC_BIGRAMS = {}
end

local M = {}
M.__index = M

-- Check if a UTF-8 string consists purely of CJK Unified Ideographs (2..16 chars or 1..12 chars)
function M.is_safe_cjk_word(s)
  if type(s) ~= "string" or #s == 0 or #s > 48 then
    return false
  end
  local char_count = 0
  for _, cp in utf8.codes(s) do
    char_count = char_count + 1
    local is_cjk = (cp >= 0x4E00 and cp <= 0x9FFF)
      or (cp >= 0x3400 and cp <= 0x4DBF)
      or (cp >= 0xF900 and cp <= 0xFAFF)
      or (cp >= 0x20000 and cp <= 0x2A6DF)
    if not is_cjk then
      return false
    end
  end
  return char_count >= 1 and char_count <= 12
end

local function new_empty_data()
  return {
    version = 1,
    total_commits = 0,
    total_corrections_learned = 0,
    confusion = {},       -- confusion[typed][intended] = float
    confusion_totals = {},-- confusion_totals[typed] = float
    unigrams = {},        -- unigrams[word] = { c = count, t = ts }
    bigrams = {},         -- bigrams[prev][curr] = count
  }
end

function M.new(filepath, cfg)
  local self = setmetatable({}, M)
  self.filepath = filepath
  self.cfg = cfg or {}
  self.data = new_empty_data()
  self.dirty_commits = 0
  self.last_save_ts = os.time()
  if filepath then
    self:load()
  end
  return self
end

function M:reset()
  self.data = new_empty_data()
  self.dirty_commits = 0
  if self.filepath then
    self:save()
  end
end

-- Safe load using restricted empty environment (Lua 5.4 load with mode="t")
function M:load()
  if not self.filepath then return false end
  local fp = io.open(self.filepath, "r")
  if not fp then return false end
  local src = fp:read("*a")
  fp:close()
  if not src or #src == 0 then return false end

  local chunk, err = load(src, "adaptive_profile", "t", {})
  if not chunk then return false end
  local ok, tbl = pcall(chunk)
  if not ok or type(tbl) ~= "table" then return false end

  local d = new_empty_data()
  d.version = tonumber(tbl.version) or 1
  d.total_commits = tonumber(tbl.total_commits) or 0
  d.total_corrections_learned = tonumber(tbl.total_corrections_learned) or 0
  if type(tbl.confusion) == "table" then
    for k1, row in pairs(tbl.confusion) do
      if type(k1) == "string" and #k1 == 1 and type(row) == "table" then
        d.confusion[k1] = {}
        local tot = 0
        for k2, cnt in pairs(row) do
          if type(k2) == "string" and #k2 == 1 and type(cnt) == "number" and cnt > 0 then
            d.confusion[k1][k2] = cnt
            tot = tot + cnt
          end
        end
        d.confusion_totals[k1] = tot
      end
    end
  end
  if type(tbl.unigrams) == "table" then
    for w, entry in pairs(tbl.unigrams) do
      if M.is_safe_cjk_word(w) and type(entry) == "table" then
        d.unigrams[w] = { c = tonumber(entry.c) or 1, t = tonumber(entry.t) or 0 }
      end
    end
  end
  if type(tbl.bigrams) == "table" then
    for w1, row in pairs(tbl.bigrams) do
      if M.is_safe_cjk_word(w1) and type(row) == "table" then
        d.bigrams[w1] = {}
        for w2, cnt in pairs(row) do
          if M.is_safe_cjk_word(w2) and type(cnt) == "number" and cnt > 0 then
            d.bigrams[w1][w2] = cnt
          end
        end
      end
    end
  end
  self.data = d
  return true
end

local function escape_lua_str(s)
  return string.format("%q", s)
end

function M:prune_if_needed()
  local max_u = self.cfg.max_unigram_entries or 4000
  local u_count = 0
  for _ in pairs(self.data.unigrams) do u_count = u_count + 1 end
  if u_count > max_u then
    local list = {}
    for w, e in pairs(self.data.unigrams) do
      table.insert(list, { w = w, score = (e.c or 1) })
    end
    table.sort(list, function(a, b) return a.score > b.score end)
    local kept = {}
    local limit = math.floor(max_u * 0.85)
    for i = 1, math.min(#list, limit) do
      local w = list[i].w
      kept[w] = self.data.unigrams[w]
    end
    self.data.unigrams = kept
  end

  local max_b = self.cfg.max_bigram_entries or 6000
  local b_count = 0
  for _, row in pairs(self.data.bigrams) do
    for _ in pairs(row) do b_count = b_count + 1 end
  end
  if b_count > max_b then
    local list = {}
    for w1, row in pairs(self.data.bigrams) do
      for w2, cnt in pairs(row) do
        table.insert(list, { w1 = w1, w2 = w2, c = cnt })
      end
    end
    table.sort(list, function(a, b) return a.c > b.c end)
    local kept = {}
    local limit = math.floor(max_b * 0.85)
    for i = 1, math.min(#list, limit) do
      local it = list[i]
      kept[it.w1] = kept[it.w1] or {}
      kept[it.w1][it.w2] = it.c
    end
    self.data.bigrams = kept
  end
end

function M:save()
  if not self.filepath then return false end
  self:prune_if_needed()

  local lines = {}
  table.insert(lines, "-- Adaptive Bopomofo Personal Profile (auto-generated, safe to export/reset)")
  table.insert(lines, "return {")
  table.insert(lines, string.format("  version = %d,", self.data.version or 1))
  table.insert(lines, string.format("  total_commits = %d,", self.data.total_commits or 0))
  table.insert(lines, string.format("  total_corrections_learned = %d,", self.data.total_corrections_learned or 0))

  -- Confusion matrix
  table.insert(lines, "  confusion = {")
  for k1, row in pairs(self.data.confusion) do
    local parts = {}
    for k2, cnt in pairs(row) do
      table.insert(parts, string.format("[%s]=%.3f", escape_lua_str(k2), cnt))
    end
    if #parts > 0 then
      table.insert(lines, string.format("    [%s] = { %s },", escape_lua_str(k1), table.concat(parts, ", ")))
    end
  end
  table.insert(lines, "  },")

  -- Unigrams
  table.insert(lines, "  unigrams = {")
  for w, e in pairs(self.data.unigrams) do
    table.insert(lines, string.format("    [%s] = { c = %.2f, t = %d },", escape_lua_str(w), e.c or 1, e.t or 0))
  end
  table.insert(lines, "  },")

  -- Bigrams
  table.insert(lines, "  bigrams = {")
  for w1, row in pairs(self.data.bigrams) do
    local parts = {}
    for w2, cnt in pairs(row) do
      table.insert(parts, string.format("[%s]=%.2f", escape_lua_str(w2), cnt))
    end
    if #parts > 0 then
      table.insert(lines, string.format("    [%s] = { %s },", escape_lua_str(w1), table.concat(parts, ", ")))
    end
  end
  table.insert(lines, "  },")
  table.insert(lines, "}")

  local tmp_path = self.filepath .. ".tmp"
  local fp = io.open(tmp_path, "w")
  if not fp then
    fp = io.open(self.filepath, "w")
    if not fp then return false end
    fp:write(table.concat(lines, "\n") .. "\n")
    fp:close()
    self.dirty_commits = 0
    return true
  end
  fp:write(table.concat(lines, "\n") .. "\n")
  fp:close()
  os.remove(self.filepath)
  os.rename(tmp_path, self.filepath)
  self.dirty_commits = 0
  self.last_save_ts = os.time()
  return true
end

-- Learned confusion bonus in log-space for typed -> intended
function M:confusion_bonus(typed, intended)
  local row = self.data.confusion[typed]
  if not row then return 0.0 end
  local cnt = row[intended]
  if not cnt or cnt <= 0 then return 0.0 end
  local total = self.data.confusion_totals[typed] or cnt
  -- Smoothed empirical log-lift (capped so it never overwhelms phonology)
  local p = (cnt + 0.5) / (total + 3.0)
  return math.min(1.6, math.log(1.0 + cnt * 1.5) * 0.55 + p * 0.6)
end

-- Return extra learned confusion targets for `typed` that might be beyond default radius
function M:get_learned_targets(typed)
  local row = self.data.confusion[typed]
  if not row then return nil end
  local out = {}
  for intended, cnt in pairs(row) do
    if cnt >= 1.0 then
      table.insert(out, { key = intended, count = cnt })
    end
  end
  table.sort(out, function(a, b) return a.count > b.count end)
  return out
end

-- Personal unigram frequency bonus (log-scaled with gentle recency boost)
function M:unigram_bonus(word, now_ts)
  local e = self.data.unigrams[word]
  if not e or not e.c or e.c <= 0 then return 0.0 end
  local base = math.log(1.0 + e.c)
  local recency = 0.0
  if now_ts and e.t and e.t > 0 then
    local age_hours = math.max(0, (now_ts - e.t) / 3600.0)
    if age_hours < 24 then
      recency = 0.35 * math.exp(-age_hours / 12.0)
    end
  end
  return math.min(4.0, base * 0.65 + recency)
end

-- Extract first k UTF-8 characters of a string
local function utf8_head(s, k)
  local len = utf8.len(s)
  if not len or len <= k then return s end
  local next_byte = utf8.offset(s, k + 1)
  if not next_byte then return s end
  return s:sub(1, next_byte - 1)
end

-- Extract last k UTF-8 characters of a string (for suffix bigram fallback on longer commits)
local function utf8_tail(s, k)
  local len = utf8.len(s)
  if not len or len <= k then return s end
  local byte_pos = utf8.offset(s, len - k + 1)
  if not byte_pos then return s end
  return s:sub(byte_pos)
end

-- Contextual bigram semantic score bonus P(word | prev_word)
-- Combines personal learned bigrams (strongest) + offline static Traditional Chinese bigrams (cold start).
function M:bigram_bonus(prev_word, word)
  if not prev_word or prev_word == "" then return 0.0 end

  local personal_bonus = 0.0
  local row = self.data.bigrams[prev_word]
  if row and row[word] and row[word] > 0 then
    personal_bonus = math.min(4.5, math.log(1.0 + row[word] * 2.0) * 1.15)
  else
    -- Fallback to last 2 chars of prev_word -> exact word or head 2 chars of word (improves long-sentence recall)
    local p_tail2 = utf8_tail(prev_word, 2)
    local w_head2 = utf8_head(word, 2)
    local trow = (p_tail2 ~= prev_word) and self.data.bigrams[p_tail2] or row
    if trow then
      local cnt = trow[word] or (w_head2 ~= word and trow[w_head2]) or nil
      if cnt and cnt > 0 then
        personal_bonus = math.min(3.4, math.log(1.0 + cnt * 2.0) * 0.85)
      end
    end
  end

  local static_scale = (self.cfg and self.cfg.weights and self.cfg.weights.static_bigram_scale) or 0.55
  local static_bonus = 0.0
  if static_scale > 0 then
    local srow = STATIC_BIGRAMS[prev_word]
    if srow and srow[word] then
      static_bonus = srow[word] * static_scale
    else
      -- Fallback to last 2 chars or last 1 char of prev_word for multi-word commits
      local tail2 = utf8_tail(prev_word, 2)
      if tail2 ~= prev_word then
        local srow2 = STATIC_BIGRAMS[tail2]
        if srow2 and srow2[word] then
          static_bonus = srow2[word] * static_scale * 0.85
        end
      end
      if static_bonus == 0.0 then
        local tail1 = utf8_tail(prev_word, 1)
        if tail1 ~= prev_word then
          local srow1 = STATIC_BIGRAMS[tail1]
          if srow1 and srow1[word] then
            static_bonus = srow1[word] * static_scale * 0.65
          end
        end
      end
    end
  end

  -- Personal habits take priority when both exist, while static prior aids cold start
  return math.min(4.8, personal_bonus + static_bonus)
end

-- Record a confirmed user commit (and optional learned key confusion pairs)
function M:record_commit(word, prev_word, key_edits, lr)
  if not M.is_safe_cjk_word(word) then
    return false
  end
  lr = lr or self.cfg.learning_rate or 1.0
  local now = os.time()
  self.data.total_commits = (self.data.total_commits or 0) + 1

  -- Update personal unigram frequency
  local u = self.data.unigrams[word]
  if not u then
    self.data.unigrams[word] = { c = lr, t = now }
  else
    u.c = (u.c or 0) + lr
    u.t = now
  end

  -- For longer sentence commits (>= 4 chars), also reinforce 2-char head/tail sub-phrases
  local w_len = utf8.len(word) or 0
  if w_len >= 4 then
    local sub_lr = lr * 0.35
    for _, subw in ipairs({ utf8_head(word, 2), utf8_tail(word, 2) }) do
      if M.is_safe_cjk_word(subw) then
        local su = self.data.unigrams[subw]
        if not su then
          self.data.unigrams[subw] = { c = sub_lr, t = now }
        else
          su.c = (su.c or 0) + sub_lr
          su.t = now
        end
      end
    end
  end

  -- Update contextual bigram (full pair + 2-char boundary bridge for long commits)
  if prev_word and M.is_safe_cjk_word(prev_word) then
    self.data.bigrams[prev_word] = self.data.bigrams[prev_word] or {}
    self.data.bigrams[prev_word][word] = (self.data.bigrams[prev_word][word] or 0) + lr

    local p_len = utf8.len(prev_word) or 0
    if p_len >= 3 or w_len >= 3 then
      local p_tail2 = utf8_tail(prev_word, 2)
      local w_head2 = utf8_head(word, 2)
      if (p_tail2 ~= prev_word or w_head2 ~= word)
        and M.is_safe_cjk_word(p_tail2) and M.is_safe_cjk_word(w_head2) then
        self.data.bigrams[p_tail2] = self.data.bigrams[p_tail2] or {}
        self.data.bigrams[p_tail2][w_head2] = (self.data.bigrams[p_tail2][w_head2] or 0) + (lr * 0.5)
      end
    end
  end

  -- Update confusion matrix from confirmed correction edits
  if type(key_edits) == "table" and #key_edits > 0 then
    local learned_any = false
    for _, ed in ipairs(key_edits) do
      local t_key, i_key = ed.typed, ed.intended
      if type(t_key) == "string" and #t_key == 1
        and type(i_key) == "string" and #i_key == 1
        and t_key ~= i_key
        and keymap.is_bopomofo_key(t_key)
        and keymap.is_bopomofo_key(i_key) then
        self.data.confusion[t_key] = self.data.confusion[t_key] or {}
        self.data.confusion[t_key][i_key] = (self.data.confusion[t_key][i_key] or 0) + lr
        self.data.confusion_totals[t_key] = (self.data.confusion_totals[t_key] or 0) + lr
        learned_any = true
      end
    end
    if learned_any then
      self.data.total_corrections_learned = (self.data.total_corrections_learned or 0) + 1
    end
  end

  self.dirty_commits = self.dirty_commits + 1
  local save_every = self.cfg.save_every_commits or 20
  local min_interval = self.cfg.save_min_interval_sec or 45
  local elapsed = now - (self.last_save_ts or 0)
  if self.dirty_commits >= save_every and (min_interval <= 0 or elapsed >= min_interval) then
    self:save()
  end
  return true
end

return M
