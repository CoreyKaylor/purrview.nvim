-- Braille tier: the code shape as 2x4 dot cells (U+2800..U+28FF), for
-- terminals without Kitty graphics.
--
--   col 1          hunk rail: ▌ in the hunk colour (█ for the current hunk)
--   cols 2..n-1    braille code shape; dots on hunk rows take the hunk
--                  colour, others a dimmed syntax colour
--   col n          diagnostic rail: ▐ in the severity colour
--
-- grid() is pure: it returns, per strip row, a list of cells
-- { char, fg? (integer colour), group? (highlight name) } for
-- render/cells.lua to paint.
local projection = require("purrview.model.projection")

local M = {}

local bor = require("bit").bor
local floor, max, min = math.floor, math.max, math.min

M.DOTS_PER_ROW = 4
M.DOTS_PER_COL = 2

-- Dot bit for (dot column 0..1, dot row 0..3).
local BITS = {
  [0] = { [0] = 0x01, 0x02, 0x04, 0x40 },
  [1] = { [0] = 0x08, 0x10, 0x20, 0x80 },
}
M.BITS = BITS

local function utf8(cp)
  if cp < 0x10000 then
    return string.char(0xE0 + floor(cp / 0x1000), 0x80 + floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  end
  error("braille codepoints are in the BMP")
end

local GLYPHS = {}
for bits = 0, 255 do
  GLYPHS[bits] = utf8(0x2800 + bits)
end

--- The braille character for a dot bit mask (0 = blank braille cell).
function M.glyph(bits)
  return GLYPHS[bits]
end

local RAIL_HUNK, RAIL_CURRENT, RAIL_DIAG = "▌", "█", "▐"
M.RAIL_HUNK, M.RAIL_CURRENT, M.RAIL_DIAG = RAIL_HUNK, RAIL_CURRENT, RAIL_DIAG

--- Columns of the code area in dots for a strip `cols` cells wide.
function M.dot_columns(cols)
  return max(0, cols - 2) * M.DOTS_PER_COL
end

-- Per-line dot coverage: { [dot_col] = { [rgb_key] = weight } } where the
-- weight is the number of characters of that colour under the dot.
local function line_dots(runs, cpd, dcols)
  local dots = {}
  for _, run in ipairs(runs or {}) do
    local c0, c1, rgb = run[1], run[2], run[3]
    local d0 = floor(c0 / cpd)
    local d1 = min(dcols - 1, floor((c1 - 1) / cpd))
    for d = d0, d1 do
      local lo = max(c0, d * cpd)
      local hi = min(c1, (d + 1) * cpd)
      local wgt = hi - lo
      if wgt > 0 then
        local cell = dots[d]
        if not cell then
          cell = {}
          dots[d] = cell
        end
        cell[rgb] = (cell[rgb] or 0) + wgt
      end
    end
  end
  return dots
end

--- spec = { cols, rows, line_count, map_lines?, code? = { runs, columns },
---   marks = { { line, kind, current } }, diagnostics?, colors = {
---   add, change, delete, diagnostics[sev], strip }, rgb_to_int = fn,
---   dim = fn(int) -> int, kind_groups, diag_groups }.
--- Returns { [row] = { cells... } }.
function M.grid(spec)
  local cols, rows = spec.cols, spec.rows
  local map_lines = max(1, spec.map_lines or spec.line_count or 1)
  local line_count = max(1, spec.line_count or 1)
  local dcols = M.dot_columns(cols)
  local drows = rows * M.DOTS_PER_ROW
  local code = spec.code
  local columns = code and max(1, code.columns or dcols) or 1
  local cpd = columns / max(1, dcols) -- source columns per dot column
  local to_int = spec.rgb_to_int

  local hunk_rows = projection.project_marks(spec.marks, map_lines, rows)
  local diag_rows = projection.row_overlays({
    line_count = line_count,
    height = rows,
    map_lines = map_lines,
    diagnostics = spec.diagnostics,
  }, { viewport = false, selection = false, cursor = false }).diagnostic_rows

  local line_cache = {}
  local function dots_for(line)
    local d = line_cache[line]
    if d == nil then
      local runs = code and code.runs[line]
      d = runs and line_dots(runs, cpd, dcols) or false
      line_cache[line] = d
    end
    return d or nil
  end

  local out = {}
  for row = 1, rows do
    local cells = {}
    local hunk = hunk_rows[row]
    if hunk then
      cells[1] = {
        char = hunk.current and RAIL_CURRENT or RAIL_HUNK,
        group = spec.kind_groups and spec.kind_groups[hunk.kind],
      }
    else
      cells[1] = { char = " " }
    end
    for c = 0, (cols - 2) - 1 do
      local bits = 0
      local weights = {}
      if code then
        for dr = 0, M.DOTS_PER_ROW - 1 do
          local drow = (row - 1) * M.DOTS_PER_ROW + dr
          local first = floor(drow * map_lines / drows) + 1
          local last = max(first, floor((drow + 1) * map_lines / drows))
          for line = first, min(last, line_count) do
            local d = dots_for(line)
            if d then
              for dc = 0, 1 do
                local cell = d[c * 2 + dc]
                if cell then
                  bits = bor(bits, BITS[dc][dr])
                  for rgb, wgt in pairs(cell) do
                    weights[rgb] = (weights[rgb] or 0) + wgt
                  end
                end
              end
            end
          end
        end
      end
      local cell = { char = GLYPHS[bits] }
      if bits ~= 0 then
        if hunk and spec.colors and spec.colors[hunk.kind] then
          cell.fg = spec.colors[hunk.kind]
        else
          local best, best_w = nil, -1
          for rgb, wgt in pairs(weights) do
            if wgt > best_w then
              best, best_w = rgb, wgt
            end
          end
          if best and to_int then
            local v = to_int(best)
            cell.fg = spec.dim and spec.dim(v) or v
          end
        end
      end
      cells[#cells + 1] = cell
    end
    if cols >= 2 then
      local sev = diag_rows[row]
      if sev then
        cells[#cells + 1] = { char = RAIL_DIAG, group = spec.diag_groups and spec.diag_groups[sev] }
      else
        cells[#cells + 1] = { char = " " }
      end
    end
    out[row] = cells
  end
  return out
end

return M
