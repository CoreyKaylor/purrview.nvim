-- Blocks tier: the plainest strip, for terminals without truecolor or
-- fonts without braille. No code shape: one cell row per strip row.
--
--   col 1          hunk rail: ▌ in the hunk colour (█ for the current hunk)
--   cols 2..n-1    hunk rows tinted with the hunk colour
--   col n          diagnostic ▐ (severity colour), else search ▐
--
-- A 1-cell strip shows the most important mark per row:
-- diagnostic > hunk > search. grid() is pure.
local projection = require("purrview.model.projection")

local M = {}

local RAIL_HUNK, RAIL_CURRENT, RAIL_MARK = "▌", "█", "▐"

--- spec = { cols, rows, line_count, map_lines?, marks, diagnostics?,
---   search_lines?, kind_groups, kind_row_groups, diag_groups,
---   search_group }. Returns { [row] = { cells... } }.
function M.grid(spec)
  local cols, rows = math.max(1, spec.cols), spec.rows
  local map_lines = math.max(1, spec.map_lines or spec.line_count or 1)
  local hunk_rows = projection.project_marks(spec.marks, map_lines, rows)
  local ov = projection.row_overlays({
    line_count = spec.line_count,
    height = rows,
    map_lines = map_lines,
    diagnostics = spec.diagnostics,
    search_lines = spec.search_lines,
  }, { viewport = false, selection = false, cursor = false })
  local kg, krg, dg = spec.kind_groups or {}, spec.kind_row_groups or {}, spec.diag_groups or {}

  local out = {}
  for row = 1, rows do
    local hunk = hunk_rows[row]
    local sev = ov.diagnostic_rows[row]
    local search = ov.search_rows[row]
    local cells = {}
    if cols == 1 then
      if sev then
        cells[1] = { char = RAIL_MARK, group = dg[sev] }
      elseif hunk then
        cells[1] = { char = hunk.current and RAIL_CURRENT or RAIL_HUNK, group = kg[hunk.kind] }
      elseif search then
        cells[1] = { char = RAIL_MARK, group = spec.search_group }
      else
        cells[1] = { char = " " }
      end
    else
      cells[1] = hunk and { char = hunk.current and RAIL_CURRENT or RAIL_HUNK, group = kg[hunk.kind] } or { char = " " }
      for c = 2, cols - 1 do
        cells[c] = { char = " ", group = hunk and krg[hunk.kind] or nil }
      end
      if sev then
        cells[cols] = { char = RAIL_MARK, group = dg[sev] }
      elseif search then
        cells[cols] = { char = RAIL_MARK, group = spec.search_group }
      else
        cells[cols] = { char = " ", group = hunk and krg[hunk.kind] or nil }
      end
    end
    out[row] = cells
  end
  return out
end

return M
