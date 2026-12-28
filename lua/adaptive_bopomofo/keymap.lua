-- adaptive_bopomofo/keymap.lua
-- Daqian (大千式) Bopomofo physical keyboard geometry, role tables,
-- spatial Gaussian mistype probability model, and Zhuyin display formatting.

local M = {}

-- Physical QWERTY 2D coordinates (row, col) with standard staggered offsets
-- Row 0: 1 2 3 4 5 6 7 8 9 0 -
-- Row 1: q w e r t y u i o p (offset +0.50)
-- Row 2: a s d f g h j k l ; (offset +0.75)
-- Row 3: z x c v b n m , . / (offset +1.25)
-- Row 4: space               (center ~5.25)
M.COORDS = {
  ["1"] = { 0.0, 0.00 }, ["2"] = { 0.0, 1.00 }, ["3"] = { 0.0, 2.00 }, ["4"] = { 0.0, 3.00 },
  ["5"] = { 0.0, 4.00 }, ["6"] = { 0.0, 5.00 }, ["7"] = { 0.0, 6.00 }, ["8"] = { 0.0, 7.00 },
  ["9"] = { 0.0, 8.00 }, ["0"] = { 0.0, 9.00 }, ["-"] = { 0.0, 10.00 },

  ["q"] = { 1.0, 0.50 }, ["w"] = { 1.0, 1.50 }, ["e"] = { 1.0, 2.50 }, ["r"] = { 1.0, 3.50 },
  ["t"] = { 1.0, 4.50 }, ["y"] = { 1.0, 5.50 }, ["u"] = { 1.0, 6.50 }, ["i"] = { 1.0, 7.50 },
  ["o"] = { 1.0, 8.50 }, ["p"] = { 1.0, 9.50 },

  ["a"] = { 2.0, 0.75 }, ["s"] = { 2.0, 1.75 }, ["d"] = { 2.0, 2.75 }, ["f"] = { 2.0, 3.75 },
  ["g"] = { 2.0, 4.75 }, ["h"] = { 2.0, 5.75 }, ["j"] = { 2.0, 6.75 }, ["k"] = { 2.0, 7.75 },
  ["l"] = { 2.0, 8.75 }, [";"] = { 2.0, 9.75 },

  ["z"] = { 3.0, 1.25 }, ["x"] = { 3.0, 2.25 }, ["c"] = { 3.0, 3.25 }, ["v"] = { 3.0, 4.25 },
  ["b"] = { 3.0, 5.25 }, ["n"] = { 3.0, 6.25 }, ["m"] = { 3.0, 7.25 }, [","] = { 3.0, 8.25 },
  ["."] = { 3.0, 9.25 }, ["/"] = { 3.0, 10.25 },

  [" "] = { 4.0, 5.25 },
}

-- Daqian key -> Zhuyin symbol
M.KEY_TO_ZHUYIN = {
  ["1"] = "ㄅ", ["q"] = "ㄆ", ["a"] = "ㄇ", ["z"] = "ㄈ",
  ["2"] = "ㄉ", ["w"] = "ㄊ", ["s"] = "ㄋ", ["x"] = "ㄌ",
  ["e"] = "ㄍ", ["d"] = "ㄎ", ["c"] = "ㄏ",
  ["r"] = "ㄐ", ["f"] = "ㄑ", ["v"] = "ㄒ",
  ["5"] = "ㄓ", ["t"] = "ㄔ", ["g"] = "ㄕ", ["b"] = "ㄖ",
  ["y"] = "ㄗ", ["h"] = "ㄘ", ["n"] = "ㄙ",
  ["u"] = "ㄧ", ["j"] = "ㄨ", ["m"] = "ㄩ",
  ["8"] = "ㄚ", ["i"] = "ㄛ", ["k"] = "ㄜ", [","] = "ㄝ",
  ["9"] = "ㄞ", ["o"] = "ㄟ", ["l"] = "ㄠ", ["."] = "ㄡ",
  ["0"] = "ㄢ", ["p"] = "ㄣ", [";"] = "ㄤ", ["/"] = "ㄥ", ["-"] = "ㄦ",
  [" "] = "ˉ", ["6"] = "ˊ", ["3"] = "ˇ", ["4"] = "ˋ", ["7"] = "˙",
}

-- Role classification: "I" (initial), "M" (medial), "F" (final), "T" (tone)
M.ROLE = {
  ["1"]="I", ["q"]="I", ["a"]="I", ["z"]="I",
  ["2"]="I", ["w"]="I", ["s"]="I", ["x"]="I",
  ["e"]="I", ["d"]="I", ["c"]="I",
  ["r"]="I", ["f"]="I", ["v"]="I",
  ["5"]="I", ["t"]="I", ["g"]="I", ["b"]="I",
  ["y"]="I", ["h"]="I", ["n"]="I",
  ["u"]="M", ["j"]="M", ["m"]="M",
  ["8"]="F", ["i"]="F", ["k"]="F", [","]="F",
  ["9"]="F", ["o"]="F", ["l"]="F", ["."]="F",
  ["0"]="F", ["p"]="F", [";"]="F", ["/"]="F", ["-"]="F",
  [" "]="T", ["6"]="T", ["3"]="T", ["4"]="T", ["7"]="T",
}

M.TONES = { " ", "6", "3", "4", "7" }
M.MEDIALS = { "u", "j", "m" }
M.ALL_KEYS = {}
for k in pairs(M.KEY_TO_ZHUYIN) do
  table.insert(M.ALL_KEYS, k)
end
table.sort(M.ALL_KEYS)

function M.distance(k1, k2)
  if k1 == k2 then return 0.0 end
  local c1, c2 = M.COORDS[k1], M.COORDS[k2]
  if not c1 or not c2 then return 99.0 end
  local dr = c1[1] - c2[1]
  local dc = c1[2] - c2[2]
  return math.sqrt(dr * dr + dc * dc)
end

-- Log spatial likelihood log P_spatial(typed | intended)
function M.spatial_logp(typed, intended, sigma)
  if typed == intended then return 0.0 end
  sigma = sigma or 0.95
  local d = M.distance(typed, intended)
  if d > 5.0 then return -8.0 end
  -- Slightly higher base penalty than 0 so exact match is always preferred
  return -0.55 - (d * d) / (2.0 * sigma * sigma)
end

-- Build neighbor lookup table: neighbors[typed] = { { key=intended, dist=d, logp=lp }, ... }
function M.build_neighbor_table(radius, sigma)
  radius = radius or 1.45
  sigma = sigma or 0.95
  local tbl = {}
  for _, k1 in ipairs(M.ALL_KEYS) do
    local list = {}
    for _, k2 in ipairs(M.ALL_KEYS) do
      if k1 ~= k2 then
        local d = M.distance(k1, k2)
        if d <= radius then
          table.insert(list, {
            key = k2,
            dist = d,
            logp = M.spatial_logp(k1, k2, sigma),
            role = M.ROLE[k2],
          })
        end
      end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    tbl[k1] = list
  end
  -- Spacebar is physically wide and commonly hit instead of adjacent bottom-row keys or vice versa
  -- Add mild neighbor links for tone keys commonly confused with each other
  return tbl
end

function M.is_bopomofo_key(ch)
  return M.KEY_TO_ZHUYIN[ch] ~= nil
end

function M.to_zhuyin(code)
  local out = {}
  for i = 1, #code do
    local ch = code:sub(i, i)
    local z = M.KEY_TO_ZHUYIN[ch]
    if z then
      table.insert(out, z)
    elseif ch ~= "'" then
      table.insert(out, ch)
    end
  end
  return table.concat(out)
end

return M
