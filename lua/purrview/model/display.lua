-- Display-row projection for a Neovim window: accounts for wrapped lines,
-- closed folds, and extmark virtual lines (and diff filler) via Neovim 0.12's
-- nvim_win_text_height().
--
-- Fast path: when wrap is off and the window has no virtual lines or closed
-- folds (total.fill == 0 and total.all == line_count), the mapping is the
-- identity (display row == buffer line) with zero extra queries.
--
-- When wrap, closed folds, or virtual lines are present, coordinates move into
-- 1-based display-row space (1..total_rows):
--   * cursor_row tracks wrapped sub-rows within the same buffer line;
--   * viewport tracks topfill (virtual lines) and skipcol (smoothscroll);
--   * buffer-line marks, diagnostics, search hits, selection, and code shape
--     project onto their display rows;
--   * display_to_location() maps a clicked display row back to { line, sub_row }.
local M = {}

local EXACT_LIMIT = 256
local TARGET_CHUNKS = 128

local floor, max, min = math.floor, math.max, math.min

local function win_text_height(win, opts)
  local ok, res = pcall(vim.api.nvim_win_text_height, win, opts or {})
  if ok and type(res) == "table" then
    return res
  end
  return nil
end

local function clamp(v, lo, hi)
  return max(lo, min(hi, v))
end

local function fold_bounds(win, lnum)
  local res = vim.api.nvim_win_call(win, function()
    local fc = vim.fn.foldclosed(lnum)
    if fc == -1 then
      return nil
    end
    return { fc, vim.fn.foldclosedend(lnum) }
  end)
  if res then
    return res[1], max(res[1], res[2] or res[1])
  end
  return nil, nil
end

local function build_exact(win, line_count, total_rows)
  local starts, ends = {}, {}
  local cum = 0
  local l = 1
  while l <= line_count do
    local fc, fe = fold_bounds(win, l)
    if fc then
      local h = win_text_height(win, { start_row = fc - 1, end_row = fe - 1 })
      local add = h and h.all or 1
      cum = cum + add
      local d = clamp(cum, 1, total_rows)
      for k = fc, min(fe, line_count) do
        starts[k] = d
        ends[k] = d
      end
      l = fe + 1
    else
      local h = win_text_height(win, { start_row = l - 1, end_row = l - 1 })
      local all = h and h.all or 1
      local fill = h and h.fill or 0
      local s = clamp(cum + fill + 1, 1, total_rows)
      local e = clamp(cum + all, s, total_rows)
      starts[l] = s
      ends[l] = e
      cum = cum + all
      l = l + 1
    end
  end
  return {
    exact = true,
    starts = starts,
    ends = ends,
    total_rows = total_rows,
    line_count = line_count,
  }
end

local function build_chunked(win, line_count, total_rows)
  local step = max(1, floor(line_count / TARGET_CHUNKS))
  local chunks = {}
  local cum = 0
  local l = 1
  while l <= line_count do
    local s = l
    local e = min(line_count, l + step - 1)
    local _, fe = fold_bounds(win, e)
    if fe and fe > e then
      e = min(line_count, fe)
    end
    local h = win_text_height(win, { start_row = s - 1, end_row = e - 1 })
    local all = h and h.all or (e - s + 1)
    local d_start = clamp(cum + 1, 1, total_rows)
    cum = cum + all
    local d_end = clamp(cum, d_start, total_rows)
    chunks[#chunks + 1] = {
      first_line = s,
      last_line = e,
      d_start = d_start,
      d_end = d_end,
      base = cum - all,
    }
    l = e + 1
  end
  return {
    exact = false,
    chunks = chunks,
    total_rows = total_rows,
    line_count = line_count,
  }
end

local function find_chunk_by_line(chunks, line)
  local lo, hi = 1, #chunks
  while lo <= hi do
    local mid = floor((lo + hi) / 2)
    local c = chunks[mid]
    if line < c.first_line then
      hi = mid - 1
    elseif line > c.last_line then
      lo = mid + 1
    else
      return c
    end
  end
  return chunks[#chunks]
end

local function find_chunk_by_display(chunks, drow)
  local lo, hi = 1, #chunks
  while lo <= hi do
    local mid = floor((lo + hi) / 2)
    local c = chunks[mid]
    if drow < c.d_start then
      hi = mid - 1
    elseif drow > c.d_end then
      lo = mid + 1
    else
      return c
    end
  end
  if drow < chunks[1].d_start then
    return chunks[1]
  end
  return chunks[#chunks]
end

local function layout_key(win, buf, line_count, total)
  local wo = vim.wo[win]
  return table.concat({
    buf or 0,
    buf and vim.api.nvim_buf_get_changedtick(buf) or 0,
    line_count,
    vim.api.nvim_win_get_width(win),
    total.all,
    total.fill or 0,
    wo.wrap and 1 or 0,
    wo.linebreak and 1 or 0,
    wo.breakindent and 1 or 0,
    wo.foldenable and 1 or 0,
    wo.foldlevel or 0,
    tostring(wo.foldmethod or ""),
  }, ":")
end

--- Inspect `win` and build (or reuse from `cache`) a display-row projection.
--- Returns a map object with:
---   active        boolean (false = 1:1 identity with buffer lines)
---   line_count    buffer line count
---   total_rows    total display rows (>= 1)
---   key           stable cache key for this display layout
---   viewport(height) -> { first, last }
---   cursor_row() -> display row (1-based)
---   line_span(line) -> d_first, d_last
---   location_for_display_row(drow) -> line, sub_row (0-based wrapped offset)
function M.for_window(win, line_count, cache)
  line_count = max(1, tonumber(line_count) or 1)
  local buf = vim.api.nvim_win_get_buf(win)
  local total = win_text_height(win, {})
  local total_rows = total and max(1, total.all) or line_count
  local wrap = vim.wo[win].wrap == true
  local has_fill = total and (total.fill or 0) > 0
  -- Without wrap or virtual lines, no line can expand beyond 1 screen row, so
  -- total_rows == line_count proves there are no closed folds either.
  local active = total ~= nil and (wrap or has_fill or total_rows ~= line_count)

  if not active then
    return {
      active = false,
      win = win,
      line_count = line_count,
      total_rows = line_count,
      key = "id:" .. line_count,
      viewport = function()
        return { first = vim.fn.line("w0", win), last = vim.fn.line("w$", win) }
      end,
      cursor_row = function()
        return vim.api.nvim_win_get_cursor(win)[1]
      end,
      line_span = function(line)
        local l = clamp(tonumber(line) or 1, 1, line_count)
        return l, l
      end,
      location_for_display_row = function(drow)
        return clamp(drow, 1, line_count), 0
      end,
    }
  end

  local key = layout_key(win, buf, line_count, total)
  local table_data
  if cache and cache.key == key then
    table_data = cache.data
  else
    if line_count <= EXACT_LIMIT then
      table_data = build_exact(win, line_count, total_rows)
    else
      table_data = build_chunked(win, line_count, total_rows)
    end
    if cache then
      cache.key = key
      cache.data = table_data
    end
  end

  local map = {
    active = true,
    win = win,
    line_count = line_count,
    total_rows = total_rows,
    key = key,
    _data = table_data,
  }

  function map.viewport(height)
    local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
    local topline = clamp(view.topline or 1, 1, line_count)
    local topfill = view.topfill or 0
    local skipcol = view.skipcol or 0
    local h = win_text_height(win, {
      start_row = 0,
      end_row = topline - 1,
      end_vcol = skipcol,
    })
    local first = clamp((h and h.all or (topline - 1)) - topfill + 1, 1, total_rows)
    local last = clamp(first + max(1, height or 1) - 1, first, total_rows)
    return { first = first, last = last }
  end

  function map.cursor_row()
    local pos = vim.api.nvim_win_get_cursor(win)
    local lnum = clamp(pos[1], 1, line_count)
    local vc = vim.api.nvim_win_call(win, function()
      return vim.fn.virtcol(".")
    end)
    local h = win_text_height(win, {
      start_row = 0,
      end_row = lnum - 1,
      end_vcol = max(1, vc or 1),
    })
    return clamp(h and h.all or lnum, 1, total_rows)
  end

  function map.line_span(line)
    local l = clamp(tonumber(line) or 1, 1, line_count)
    if table_data.exact then
      return table_data.starts[l] or l, table_data.ends[l] or l
    end
    local c = find_chunk_by_line(table_data.chunks, l)
    if not c then
      return clamp(l, 1, total_rows), clamp(l, 1, total_rows)
    end
    if c.d_start == c.d_end or c.first_line == c.last_line then
      return c.d_start, c.d_end
    end
    local span_lines = c.last_line - c.first_line + 1
    local span_rows = c.d_end - c.d_start + 1
    local rel = l - c.first_line
    local s = clamp(c.d_start + floor(rel * span_rows / span_lines), c.d_start, c.d_end)
    local e = clamp(c.d_start + floor((rel + 1) * span_rows / span_lines) - 1, s, c.d_end)
    return s, e
  end

  function map.location_for_display_row(drow)
    drow = clamp(floor(drow + 0.5), 1, total_rows)
    if table_data.exact then
      local starts, ends = table_data.starts, table_data.ends
      -- Binary search for the first line whose display end >= drow.
      local lo, hi = 1, line_count
      local found = line_count
      while lo <= hi do
        local mid = floor((lo + hi) / 2)
        if (ends[mid] or mid) >= drow then
          found = mid
          hi = mid - 1
        else
          lo = mid + 1
        end
      end
      local sub = max(0, drow - (starts[found] or drow))
      return found, sub
    end
    local c = find_chunk_by_display(table_data.chunks, drow)
    if not c then
      return clamp(drow, 1, line_count), 0
    end
    -- Scan lines inside this single small chunk for exact line + wrapped offset.
    local cum = c.base
    local l = c.first_line
    while l <= c.last_line do
      local fc, fe = fold_bounds(win, l)
      if fc then
        local h = win_text_height(win, { start_row = fc - 1, end_row = fe - 1 })
        cum = cum + (h and h.all or 1)
        if cum >= drow then
          return fc, 0
        end
        l = fe + 1
      else
        local h = win_text_height(win, { start_row = l - 1, end_row = l - 1 })
        local all = h and h.all or 1
        local fill = h and h.fill or 0
        local line_text_start = cum + fill + 1
        cum = cum + all
        if cum >= drow then
          return l, max(0, drow - line_text_start)
        end
        l = l + 1
      end
    end
    return c.last_line, 0
  end

  return map
end

--- Project buffer-line hunk marks onto display rows. A wrapped line spans its
--- display rows; a folded hunk collapses onto the fold row.
function M.project_marks(map, marks)
  if not map.active then
    return marks
  end
  local out = {}
  for _, m in ipairs(marks or {}) do
    if m.line then
      local d0, d1 = map.line_span(m.line)
      for d = d0, d1 do
        out[#out + 1] = { line = d, kind = m.kind, current = m.current }
      end
    end
  end
  return out
end

--- Project buffer-line diagnostics onto display rows.
function M.project_diagnostics(map, diags)
  if not map.active then
    return diags
  end
  local out = {}
  for _, d in ipairs(diags or {}) do
    if d.line then
      local d0 = map.line_span(d.line)
      out[#out + 1] = { line = d0, severity = d.severity }
    end
  end
  return out
end

--- Project buffer-line search matches onto display rows.
function M.project_search(map, lines)
  if not map.active then
    return lines
  end
  local out = {}
  local last = nil
  for _, l in ipairs(lines or {}) do
    local d0 = map.line_span(l)
    if d0 ~= last then
      out[#out + 1] = d0
      last = d0
    end
  end
  return out
end

--- Project a visual selection { first, last } onto display rows.
function M.project_selection(map, sel)
  if not (sel and map.active) then
    return sel
  end
  local lo = min(sel.first, sel.last)
  local hi = max(sel.first, sel.last)
  local d0 = map.line_span(lo)
  local _, d1 = map.line_span(hi)
  return { first = d0, last = max(d0, d1) }
end

--- Project a syntax code layer's runs onto display rows. Wrapped lines keep
--- their text runs across their wrapped display rows; collapsed folds show the
--- fold's leading line on its single display row.
function M.project_code(map, code)
  if not (code and map.active) then
    return code
  end
  local runs = {}
  local cols = max(1, code.columns or 80)
  for line, line_runs in pairs(code.runs or {}) do
    local d0, d1 = map.line_span(line)
    if d0 == d1 then
      if not runs[d0] then
        runs[d0] = line_runs
      end
    else
      local span = d1 - d0 + 1
      -- Distribute wide lines across their wrapped display rows so wrapped
      -- paragraphs keep a faithful silhouette on the strip.
      local max_end = 0
      for _, r in ipairs(line_runs) do
        if r[2] > max_end then
          max_end = r[2]
        end
      end
      local slice_w = max(1, floor((max(max_end, span) + span - 1) / span))
      for idx = 0, span - 1 do
        local lo = idx * slice_w
        local hi = min(cols, lo + slice_w)
        local sub = {}
        for _, r in ipairs(line_runs) do
          local a = max(lo, r[1])
          local b = min(hi, r[2])
          if b > a then
            sub[#sub + 1] = { a - lo, b - lo, r[3] }
          end
        end
        if #sub > 0 then
          runs[d0 + idx] = sub
        end
      end
    end
  end
  return {
    runs = runs,
    columns = code.columns,
    key = (code.key or "") .. "|d:" .. map.key,
  }
end

return M
