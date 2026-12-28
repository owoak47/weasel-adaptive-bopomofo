-- adaptive_bopomofo/config.lua
-- Configuration loader with safe defaults and Rime schema.config overrides.

local M = {}

M.DEFAULTS = {
  enabled = true,
  learning_enabled = true,
  time_budget_ms = 3.0,
  max_hypotheses = 6,
  max_cands_per_hypothesis = 2,
  spatial_sigma = 0.95,
  neighbor_radius = 1.45,
  timing_fast_ms = 85,
  timing_slow_ms = 360,
  auto_promote_margin = 3.5,
  show_correction_hint = true,
  learning_rate = 1.0,
  save_every_commits = 20,
  save_min_interval_sec = 45,
  utils_enabled = true,
  max_unigram_entries = 4000,
  max_bigram_entries = 6000,
  max_input_length = 44,
  max_edited_syllables = 4,
  profile_filename = "adaptive_bopomofo_profile.lua",
  weights = {
    channel = 1.0,
    context_bigram = 2.2,
    static_bigram_scale = 0.55,
    personal_freq = 1.4,
    tone_error = -1.15,
    transposition = -1.10,
    transposition_fast_bonus = 0.55,
    duplication = -0.95,
    duplication_fast_bonus = 0.50,
    omission = -0.95,
    illegal_exact_penalty = -4.0,
  },
}

local function deep_copy(tbl)
  local out = {}
  for k, v in pairs(tbl) do
    if type(v) == "table" then
      out[k] = deep_copy(v)
    else
      out[k] = v
    end
  end
  return out
end

local function read_bool(cfg, key, default_val)
  local v = cfg:get_bool(key)
  if v == nil then return default_val end
  return v
end

local function read_double(cfg, key, default_val)
  local v = cfg:get_double(key)
  if v == nil then return default_val end
  return v
end

local function read_int(cfg, key, default_val)
  local v = cfg:get_int(key)
  if v == nil then return default_val end
  return v
end

local function read_string(cfg, key, default_val)
  local v = cfg:get_string(key)
  if v == nil or v == "" then return default_val end
  return v
end

function M.load(rime_config)
  local c = deep_copy(M.DEFAULTS)
  if not rime_config then
    return c
  end
  local p = "adaptive_bopomofo/"
  c.enabled = read_bool(rime_config, p .. "enabled", c.enabled)
  c.learning_enabled = read_bool(rime_config, p .. "learning_enabled", c.learning_enabled)
  c.time_budget_ms = read_double(rime_config, p .. "time_budget_ms", c.time_budget_ms)
  c.max_hypotheses = read_int(rime_config, p .. "max_hypotheses", c.max_hypotheses)
  c.max_cands_per_hypothesis = read_int(rime_config, p .. "max_cands_per_hypothesis", c.max_cands_per_hypothesis)
  c.spatial_sigma = read_double(rime_config, p .. "spatial_sigma", c.spatial_sigma)
  c.neighbor_radius = read_double(rime_config, p .. "neighbor_radius", c.neighbor_radius)
  c.timing_fast_ms = read_double(rime_config, p .. "timing_fast_ms", c.timing_fast_ms)
  c.timing_slow_ms = read_double(rime_config, p .. "timing_slow_ms", c.timing_slow_ms)
  c.auto_promote_margin = read_double(rime_config, p .. "auto_promote_margin", c.auto_promote_margin)
  c.show_correction_hint = read_bool(rime_config, p .. "show_correction_hint", c.show_correction_hint)
  c.learning_rate = read_double(rime_config, p .. "learning_rate", c.learning_rate)
  c.save_every_commits = read_int(rime_config, p .. "save_every_commits", c.save_every_commits)
  c.save_min_interval_sec = read_int(rime_config, p .. "save_min_interval_sec", c.save_min_interval_sec)
  c.utils_enabled = read_bool(rime_config, p .. "utils_enabled", c.utils_enabled)
  c.max_unigram_entries = read_int(rime_config, p .. "max_unigram_entries", c.max_unigram_entries)
  c.max_bigram_entries = read_int(rime_config, p .. "max_bigram_entries", c.max_bigram_entries)
  c.max_input_length = read_int(rime_config, p .. "max_input_length", c.max_input_length)
  c.max_edited_syllables = read_int(rime_config, p .. "max_edited_syllables", c.max_edited_syllables)
  c.profile_filename = read_string(rime_config, p .. "profile_filename", c.profile_filename)

  local wp = p .. "weights/"
  for k, def_v in pairs(c.weights) do
    c.weights[k] = read_double(rime_config, wp .. k, def_v)
  end
  return c
end

return M
