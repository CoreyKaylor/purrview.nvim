local H = dofile("tests/helpers.lua")
local blocks = require("purrview.render.blocks")
local braille = require("purrview.render.braille")
local eq = H.eq

local T = MiniTest.new_set()

local KG = { add = "A", change = "C", delete = "D" }
local KRG = { add = "AR", change = "CR", delete = "DR" }
local DG = { "E", "W", "I", "H" }

local function rgb_to_int(rgb)
  return rgb[1] * 65536 + rgb[2] * 256 + rgb[3]
end

local function chars(row)
  local out = {}
  for i, c in ipairs(row) do
    out[i] = c.char
  end
  return table.concat(out)
end

T["braille"] = MiniTest.new_set()

T["braille"]["glyph encodes dot bits"] = function()
  eq(braille.glyph(0), "⠀")
  eq(braille.glyph(0xFF), "⣿")
  eq(braille.glyph(braille.BITS[0][0] + braille.BITS[0][3]), "⡁")
end

T["braille"]["rails frame the dot area"] = function()
  local code = { runs = {}, columns = 16 }
  for l = 1, 8 do
    code.runs[l] = { { 0, 16, { 200, 200, 200 } } }
  end
  local grid = braille.grid({
    cols = 10,
    rows = 2,
    line_count = 8,
    code = code,
    marks = { { line = 1, kind = "add", current = true } },
    diagnostics = { { line = 5, severity = 1 } },
    colors = { add = 0x00FF00 },
    rgb_to_int = rgb_to_int,
    kind_groups = KG,
    diag_groups = DG,
  })
  eq(#grid[1], 10)
  eq(grid[1][1], { char = "█", group = "A" })
  eq(grid[2][10], { char = "▐", group = "E" })
  eq(grid[1][10].char, " ")
  -- Every dot is set (code fills each column of each line) ...
  eq(chars(grid[1]):sub(4, 6), "⣿")
  -- ... and dots on the hunk row take the hunk colour, others the syntax one.
  eq(grid[1][2].fg, 0x00FF00)
  eq(grid[2][2].fg, 0xC8C8C8)
end

T["braille"]["samples source columns per dot"] = function()
  -- 40 source columns over 4 dot columns (cols = 4): 10 per dot.
  local code = { runs = { { { 0, 5, { 1, 1, 1 } } } }, columns = 40 }
  local grid = braille.grid({ cols = 4, rows = 1, line_count = 4, map_lines = 4, code = code, rgb_to_int = rgb_to_int })
  -- Line 1 is dot row 0; only dot column 0 is on.
  eq(grid[1][2].char, braille.glyph(braille.BITS[0][0]))
  eq(grid[1][3].char, braille.glyph(0))
end

T["braille"]["dims non-hunk colours"] = function()
  local code = { runs = { { { 0, 4, { 0, 0, 255 } } } }, columns = 4 }
  local grid = braille.grid({
    cols = 4,
    rows = 1,
    line_count = 1,
    code = code,
    rgb_to_int = rgb_to_int,
    dim = function()
      return 42
    end,
  })
  eq(grid[1][2].fg, 42)
end

T["blocks"] = MiniTest.new_set()

T["blocks"]["two cells: hunk rail and mark column"] = function()
  local grid = blocks.grid({
    cols = 2,
    rows = 4,
    line_count = 4,
    marks = { { line = 1, kind = "change" }, { line = 2, kind = "delete", current = true } },
    diagnostics = { { line = 2, severity = 2 } },
    search_lines = { 3 },
    kind_groups = KG,
    kind_row_groups = KRG,
    diag_groups = DG,
    search_group = "S",
  })
  eq(grid[1][1], { char = "▌", group = "C" })
  eq(grid[1][2], { char = " ", group = "CR" })
  eq(grid[2][1], { char = "█", group = "D" })
  eq(grid[2][2], { char = "▐", group = "W" })
  eq(grid[3][2], { char = "▐", group = "S" })
  eq(chars(grid[4]), "  ")
end

T["blocks"]["one cell shows the most important mark"] = function()
  local grid = blocks.grid({
    cols = 1,
    rows = 3,
    line_count = 3,
    marks = { { line = 1, kind = "add" }, { line = 2, kind = "add" } },
    diagnostics = { { line = 2, severity = 1 } },
    search_lines = { 3 },
    kind_groups = KG,
    diag_groups = DG,
    search_group = "S",
  })
  eq(grid[1][1].group, "A")
  eq(grid[2][1].group, "E")
  eq(grid[3][1].group, "S")
end

return T
