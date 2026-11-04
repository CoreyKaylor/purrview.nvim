-- Projection between buffer lines and minimap rows, plus the row overlays
-- every tier shares (viewport band, selection, cursor row, search rows,
-- diagnostic rows, hunk rows).
--
-- Derived from diffbandit.nvim's util/overview.lua (minimap-kitty branch).
-- Pure apart from active_search() / search_lines(), which read options.
local M = {}

local KIND_PRIORITY = { delete = 1, add = 2, change = 3 }

--- Minimum reduction factor: source lines per minimap row. Files shorter
--- than rows x factor are not stretched to fill the strip; they take the top
--- of it at that scale. `value` (config.min_reduction) = number, or nil for
--- "auto": with code shape in pixels (cell = { w, h }), the factor that draws
--- characters about twice as tall as wide; with a dot grid (dots_per_row),
--- one source line per dot row (dots_per_row lines per cell row);
--- otherwise 0 (always fill).
function M.min_reduction(value, ctx)
  value = tonumber(value)
  if value then
    return math.max(0, value)
  end
  ctx = ctx or {}
  if ctx.cell then
    return (ctx.cell.h or 20) / (2 * math.max(1, ctx.char_px or 1))
  end
  if ctx.dots_per_row then
    return ctx.dots_per_row
  end
  return 0
end

--- Lines the full strip height represents: the line count, or more when
--- the minimum reduction keeps a short file from stretching.
function M.map_lines(line_count, height, min_reduction)
  line_count = math.max(1, tonumber(line_count) or 1)
  return math.max(line_count, math.max(1, height or 1) * (min_reduction or 0))
end

--- Row (1-based) a source line lands on.
function M.row_for_line(line, map_lines, height)
  map_lines = math.max(1, tonumber(map_lines) or 1)
  height = math.max(1, tonumber(height) or 1)
  line = math.max(1, math.min(map_lines, tonumber(line) or 1))
  return math.max(1, math.min(height, math.floor(((line - 1) * height) / map_lines) + 1))
end

--- Source line under row `row` (1-based): the line at the row's middle,
--- clamped to the document.
function M.line_for_row(row, line_count, map_lines, height)
  line_count = math.max(1, tonumber(line_count) or 1)
  map_lines = math.max(line_count, tonumber(map_lines) or line_count)
  height = math.max(1, tonumber(height) or 1)
  row = math.max(1, math.min(height, row))
  local line = math.floor((row - 0.5) * map_lines / height) + 1
  return math.max(1, math.min(line_count, line))
end

--- Rows [first, last] covered by the source line range { first, last }.
function M.range_rows(range, line_count, height, map_lines)
  if not range or not range.first or not range.last then
    return nil
  end
  line_count = math.max(1, tonumber(line_count) or 1)
  map_lines = map_lines or line_count
  local first = math.max(1, math.min(line_count, math.min(range.first, range.last)))
  local last = math.max(first, math.min(line_count, math.max(range.first, range.last)))
  return M.row_for_line(first, map_lines, height), M.row_for_line(last, map_lines, height)
end

--- Per-row hunk mark: { [row] = { kind, current } }. The current hunk wins
--- a shared row, then the higher kind priority (change > add > delete).
function M.project_marks(marks, map_lines, height)
  local rows = {}
  for _, mark in ipairs(marks or {}) do
    local row = M.row_for_line(mark.line, map_lines, height)
    local existing = rows[row]
    local replace = not existing
      or (mark.current and not existing.current)
      or (
        existing.current == (mark.current == true)
        and (KIND_PRIORITY[mark.kind] or 0) > (KIND_PRIORITY[existing.kind] or 0)
      )
    if replace then
      rows[row] = { kind = mark.kind, current = mark.current == true }
    end
  end
  return rows
end

--- Row overlays shared by every tier. state = { line_count, height,
--- map_lines?, viewport?, selection?, cursor_line?, search_lines?,
--- diagnostics? }; flags = { viewport, selection, cursor } (false = off).
--- Returns { band?, selection?, cursor_row?, search_rows = {[row]=true},
--- diagnostic_rows = {[row]=severity} }.
function M.row_overlays(state, flags)
  flags = flags or {}
  local height = math.max(1, tonumber(state.height) or 1)
  local map_lines = state.map_lines or M.map_lines(state.line_count, height, 0)
  local out = { search_rows = {}, diagnostic_rows = {} }
  if flags.viewport ~= false then
    local first, last = M.range_rows(state.viewport, state.line_count, height, map_lines)
    out.band = first and { first = first, last = last } or nil
  end
  if flags.selection ~= false then
    local first, last = M.range_rows(state.selection, state.line_count, height, map_lines)
    out.selection = first and { first = first, last = last } or nil
  end
  if flags.cursor ~= false and state.cursor_line then
    out.cursor_row = M.row_for_line(state.cursor_line, map_lines, height)
  end
  for _, line in ipairs(state.search_lines or {}) do
    out.search_rows[M.row_for_line(line, map_lines, height)] = true
  end
  -- Most severe diagnostic per row (1 = error .. 4 = hint).
  for _, d in ipairs(state.diagnostics or {}) do
    local row = M.row_for_line(d.line, map_lines, height)
    local cur = out.diagnostic_rows[row]
    if not cur or d.severity < cur then
      out.diagnostic_rows[row] = d.severity
    end
  end
  return out
end

function M.in_range(range, row)
  return range ~= nil and row >= range.first and row <= range.last
end

--- The active search pattern when its matches are highlighted ('hlsearch'
--- on and not suspended by :nohlsearch), else nil.
function M.active_search()
  if not vim.o.hlsearch or vim.v.hlsearch ~= 1 then
    return nil
  end
  local pattern = vim.fn.getreg("/")
  if type(pattern) ~= "string" or pattern == "" then
    return nil
  end
  return pattern
end

--- Lines (1-based) of `lines` matching the Vim regex `pattern`, honouring
--- 'ignorecase' and 'smartcase' like / does. Invalid patterns match nothing.
function M.search_lines(lines, pattern)
  local out = {}
  if not pattern or pattern == "" then
    return out
  end
  -- vim.regex ignores 'ignorecase': pick the case mode explicitly, as /
  -- would, unless the pattern carries its own \c / \C.
  local pat = pattern
  if not pat:find("\\[cC]") then
    local ignore = vim.o.ignorecase
    if ignore and vim.o.smartcase then
      local stripped = pat:gsub("\\.", "")
      ignore = not stripped:find("%u")
    end
    pat = (ignore and "\\c" or "\\C") .. pat
  end
  local ok, re = pcall(vim.regex, pat)
  if not ok or not re then
    return out
  end
  for i, line in ipairs(lines or {}) do
    local okm, s = pcall(re.match_str, re, line)
    if okm and s then
      out[#out + 1] = i
    end
  end
  return out
end

return M
