-- Paints a cell grid (render/braille.lua, render/blocks.lua) into a strip
-- buffer: one buffer line per strip row, a highlight extmark per coloured
-- cell, and a row background per overlay (viewport, selection, search row,
-- cursor row).
--
-- Content (text + cell colours) is rebuilt only when `content_key` changes;
-- scrolling and cursor moves only replace the row-background extmarks, in a
-- separate namespace.
local highlights = require("purrview.highlights")
local projection = require("purrview.model.projection")

local M = {}

-- Content rebuilds across all strips (tests: a per-host memo can be reset).
M.total_builds = 0

local content_ns = vim.api.nvim_create_namespace("PurrviewCellsContent")

local fg_groups = {}
local fg_generation = nil

--- Highlight group with only a foreground colour (integer).
local function fg_group(v)
  if fg_generation ~= highlights.generation then
    fg_groups = {}
    fg_generation = highlights.generation
  end
  local name = fg_groups[v]
  if not name then
    name = string.format("PurrviewDot%06x", v)
    vim.api.nvim_set_hl(0, name, { fg = v })
    fg_groups[v] = name
  end
  return name
end
M.fg_group = fg_group

--- Text lines and per-cell { row, col0, col1, group } spans for a grid.
--- Pure apart from fg_group(). Exposed for tests.
function M.layout(grid, rows)
  local lines, spans = {}, {}
  for row = 1, rows do
    local parts = {}
    local col = 0
    for _, cell in ipairs(grid[row] or {}) do
      local ch = cell.char or " "
      local group = cell.group or (cell.fg and fg_group(cell.fg)) or nil
      if group then
        spans[#spans + 1] = { row - 1, col, col + #ch, group }
      end
      parts[#parts + 1] = ch
      col = col + #ch
    end
    lines[row] = table.concat(parts)
  end
  return lines, spans
end

local function row_group(ov, row)
  if ov.cursor_row == row then
    return "PurrviewCursorRow"
  elseif projection.in_range(ov.selection, row) then
    return "PurrviewSelection"
  elseif ov.search_rows and ov.search_rows[row] then
    return "PurrviewSearchRow"
  elseif projection.in_range(ov.band, row) then
    return "PurrviewViewport"
  end
  return nil
end

--- st = per-host paint memo; s = { buf, ns, rows, overlays };
--- build() -> grid is called only when content_key changed.
function M.paint(st, s, content_key, build)
  local buf = s.buf
  if st.content_key ~= content_key or st.content_buf ~= buf or st.generation ~= highlights.generation then
    local lines, spans = M.layout(build(), s.rows)
    local modifiable = vim.bo[buf].modifiable
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = modifiable
    vim.api.nvim_buf_clear_namespace(buf, content_ns, 0, -1)
    for _, sp in ipairs(spans) do
      vim.api.nvim_buf_set_extmark(buf, content_ns, sp[1], sp[2], {
        end_col = sp[3],
        hl_group = sp[4],
        priority = 200,
      })
    end
    st.content_key, st.content_buf, st.generation = content_key, buf, highlights.generation
    st.builds = (st.builds or 0) + 1
    M.total_builds = M.total_builds + 1
  end
  vim.api.nvim_buf_clear_namespace(buf, s.ns, 0, -1)
  local ov = s.overlays or {}
  for row = 1, s.rows do
    local g = row_group(ov, row)
    if g then
      vim.api.nvim_buf_set_extmark(buf, s.ns, row - 1, 0, { line_hl_group = g, priority = 100 })
    end
  end
end

M.content_ns = content_ns

return M
