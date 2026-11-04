-- Pixel minimap strip for the Kitty tier (pure: no Neovim API).
--
-- Derived from diffbandit.nvim's kitty/overview_raster.lua, re-laid-out so
-- the marks are never lost in the code shape:
--
--   x: [0, rail)            hunk rail: saturated hunk colour, always on top
--      [rail+gap, diag_x0)  code area: hunk-row tint, search band, code text
--      [diag_x0, w)         diagnostic rail: severity colour, always on top
--
-- The code layer is dimmed (emphasis.code_alpha) so rails and tints stay the
-- brightest things on the strip, and every mark is at least
-- emphasis.min_mark_px tall however many lines share a pixel row. Without a
-- code layer (code_shape off) hunks fill the code area as solid blocks.
--
-- Each pixel row is a list of horizontal runs { x0, x1, rgb, alpha } blended
-- in order (later runs win), so paint order is the z-order:
--   hunk tint < diagnostic tint < search < code < current-hunk outline
--   < hunk rail < diagnostic rail
local M = {}

local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil

-- Later kinds win where marks overlap.
local KIND_PRIORITY = { delete = 1, add = 2, change = 3 }
M.KIND_PRIORITY = KIND_PRIORITY

--- Group per-line marks { line, kind, current? } into contiguous spans of
--- the same kind and current flag, sorted by line: { first, last, kind,
--- current }.
function M.spans(marks)
  local sorted = {}
  for _, mark in ipairs(marks or {}) do
    if mark.line and KIND_PRIORITY[mark.kind] then
      sorted[#sorted + 1] = mark
    end
  end
  table.sort(sorted, function(a, b)
    if a.line ~= b.line then
      return a.line < b.line
    end
    return (KIND_PRIORITY[a.kind] or 0) < (KIND_PRIORITY[b.kind] or 0)
  end)
  local spans = {}
  local cur
  for _, mark in ipairs(sorted) do
    local current = mark.current == true
    if cur and cur.kind == mark.kind and cur.current == current and mark.line <= cur.last + 1 then
      cur.last = max(cur.last, mark.line)
    else
      cur = { first = mark.line, last = mark.line, kind = mark.kind, current = current }
      spans[#spans + 1] = cur
    end
  end
  return spans
end

--- Stable key for the raster inputs that depend on the marks.
function M.spans_key(spans, line_count)
  local parts = { tostring(line_count) }
  for _, s in ipairs(spans) do
    parts[#parts + 1] = s.first .. "-" .. s.last .. s.kind:sub(1, 1) .. (s.current and "*" or "")
  end
  return table.concat(parts, ",")
end

--- Code-shape character width in px for a cell `cell_w` px wide: 1px at
--- ordinary DPI, 2px on HiDPI cells.
function M.char_px(cell_w)
  return max(1, floor((cell_w or 10) / 8))
end

M.DEFAULT_EMPHASIS = {
  rail_px = nil, -- default: cell_w / 2, at least 3
  diag_px = nil, -- default: rail_px
  gap_px = nil, -- default: cell_w / 8, at least 1
  min_mark_px = nil, -- default: cell_h / 3, at least 3
  hunk_tint = 0.28,
  diag_tint = 0.22,
  code_alpha = 0.55,
  search_alpha = 0.45,
}

local function emphasis(spec)
  local e = spec.emphasis or {}
  local d = M.DEFAULT_EMPHASIS
  return {
    rail_px = e.rail_px,
    diag_px = e.diag_px,
    gap_px = e.gap_px,
    min_mark_px = e.min_mark_px,
    hunk_tint = e.hunk_tint or d.hunk_tint,
    diag_tint = e.diag_tint or d.diag_tint,
    code_alpha = e.code_alpha or d.code_alpha,
    search_alpha = e.search_alpha or d.search_alpha,
  }
end

--- Pixel layout for a strip. Exposed for tests.
--- Returns { width, height, rail, gap, diag_x0, code_x0, code_x1, min_px,
--- char_px, emphasis }.
function M.metrics(spec)
  local cw, ch = spec.cell_w, spec.cell_h
  local w, h = spec.cols * cw, spec.rows * ch
  local e = emphasis(spec)
  local rail = e.rail_px or max(3, floor(cw / 2))
  local diag = e.diag_px or rail
  local gap = e.gap_px or max(1, floor(cw / 8))
  -- Very narrow strips (1-cell fallback widths) keep rails but no gap.
  if rail + diag + 2 * gap + 1 > w then
    gap = 0
    rail = max(1, min(rail, floor(w / 3)))
    diag = rail
  end
  local code_x0 = rail + gap
  local diag_x0 = w - diag
  local code_x1 = max(code_x0 + 1, diag_x0 - gap)
  local char_px = spec.char_px or M.char_px(cw)
  -- A code layer built for more columns than fit is squeezed: characters
  -- become fractional pixels blended by coverage.
  local columns = spec.code and spec.code.columns
  if columns and columns > 0 then
    char_px = min(char_px, (code_x1 - code_x0) / columns)
  end
  return {
    width = w,
    height = h,
    rail = rail,
    gap = gap,
    diag_x0 = diag_x0,
    code_x0 = code_x0,
    code_x1 = code_x1,
    min_px = e.min_mark_px or max(3, floor(ch / 3)),
    char_px = char_px,
    emphasis = e,
  }
end

--- Columns of text the code area can show.
function M.code_columns(spec)
  local m = M.metrics(spec)
  return max(1, floor((m.code_x1 - m.code_x0) / (spec.char_px or M.char_px(spec.cell_w))))
end

--- Pixel extent [y0, y1) of a span before the minimum-height rule.
function M.span_extent(span, map_lines, height)
  map_lines = max(1, map_lines or 1)
  local first = max(1, span.first)
  local last = max(first, span.last)
  return (first - 1) * height / map_lines, last * height / map_lines
end

--- Snap [y0, y1) to whole pixels and widen it to at least `thick` px,
--- kept inside [0, h). Exposed for tests.
function M.at_least(y0, y1, thick, h)
  y0, y1 = floor(y0 + 0.5), floor(y1 + 0.5)
  if y1 - y0 < thick then
    -- Centre the widened mark on the original extent.
    local mid = (y0 + y1) / 2
    y0 = floor(mid - thick / 2 + 0.5)
    y1 = y0 + thick
  end
  if y0 < 0 then
    y0, y1 = 0, min(h, y1 - y0)
  elseif y1 > h then
    y0, y1 = max(0, h - (y1 - y0)), h
  end
  return max(0, y0), min(h, y1)
end

local function add_run(rows, py, x0, x1, rgb, alpha)
  if not rgb or x1 <= x0 or alpha <= 0 then
    return
  end
  local row = rows[py]
  if not row then
    row = {}
    rows[py] = row
  end
  row[#row + 1] = { x0, x1, rgb, alpha }
end

local function add_band(rows, h, y0, y1, x0, x1, rgb, alpha)
  for py = max(0, y0), min(h - 1, y1 - 1) do
    add_run(rows, py, x0, x1, rgb, alpha)
  end
end

local function code_runs(rows, code, m, map_lines, h)
  local lp = h / max(1, map_lines)
  local glyph = lp >= 2 and max(1, floor(lp * 0.7)) or lp
  local base_alpha = m.emphasis.code_alpha
  for line, runs in pairs(code.runs or {}) do
    local y0 = (line - 1) * lp
    local py0 = floor(y0)
    local py1, alpha
    if lp >= 2 then
      py1 = py0 + glyph - 1
      alpha = base_alpha
    else
      py1 = min(h - 1, floor(y0 + glyph - 1e-9))
      alpha = base_alpha * min(1, glyph)
    end
    if py0 < h then
      for _, run in ipairs(runs) do
        local x0 = m.code_x0 + run[1] * m.char_px
        local x1 = min(m.code_x1, m.code_x0 + run[2] * m.char_px)
        if x1 > x0 then
          for py = py0, min(h - 1, py1) do
            add_run(rows, py, x0, x1, run[3], alpha)
          end
        end
      end
    end
  end
end

--- Run lists per pixel row (0-based) for the strip. Pure and exposed so
--- tests can assert z-order without decoding bytes.
--- spec = { line_count, map_lines?, cols, rows, cell_w, cell_h,
---   palette = { add|delete|change = { fill = rgb }, outline?, search?,
---               diagnostics = { [severity] = rgb } },
---   search_lines?, diagnostics? = { { line, severity } },
---   code? = { runs, columns? }, emphasis?, char_px? }
function M.layers(spans, spec)
  local m = M.metrics(spec)
  local w, h = m.width, m.height
  local rows = {}
  if w <= 0 or h <= 0 then
    return rows, m
  end
  local map_lines = max(1, spec.map_lines or spec.line_count or 1)
  local palette = spec.palette or {}
  local e = m.emphasis
  local has_code = spec.code ~= nil

  local ordered = {}
  for i, s in ipairs(spans or {}) do
    ordered[i] = s
  end
  table.sort(ordered, function(a, b)
    local pa, pb = KIND_PRIORITY[a.kind] or 0, KIND_PRIORITY[b.kind] or 0
    if pa ~= pb then
      return pa < pb
    end
    return a.first < b.first
  end)
  local exact, marked = {}, {}
  for i, s in ipairs(ordered) do
    local y0, y1 = M.span_extent(s, map_lines, h)
    exact[i] = { max(0, floor(y0)), min(h, max(floor(y0) + 1, ceil(y1))) }
    marked[i] = { M.at_least(y0, y1, m.min_px, h) }
  end

  -- 1. Hunk tint (code shape) or solid hunk blocks (no code shape).
  for i, s in ipairs(ordered) do
    local fill = palette[s.kind] and palette[s.kind].fill
    if has_code then
      add_band(rows, h, exact[i][1], exact[i][2], m.code_x0, m.code_x1, fill, e.hunk_tint)
    else
      add_band(rows, h, marked[i][1], marked[i][2], m.code_x0, m.code_x1, fill, 1)
    end
  end

  -- Diagnostics, most severe last (drawn on top).
  local diag_colors = palette.diagnostics or {}
  local diags = {}
  for i, d in ipairs(spec.diagnostics or {}) do
    diags[i] = d
  end
  table.sort(diags, function(a, b)
    return (a.severity or 4) > (b.severity or 4)
  end)
  local function diag_extent(d)
    return M.at_least((d.line - 1) * h / map_lines, d.line * h / map_lines, m.min_px, h)
  end

  -- 1b. Diagnostic tint: a faint band across the code area, so a diagnostic
  -- reads as a line across the strip, not only a tick on its rail.
  if has_code and e.diag_tint > 0 then
    for _, d in ipairs(diags) do
      local y0, y1 = diag_extent(d)
      add_band(rows, h, y0, y1, m.code_x0, m.code_x1, diag_colors[d.severity], e.diag_tint)
    end
  end

  -- 2. Search matches: translucent full-width bands under the text.
  if palette.search then
    for _, line in ipairs(spec.search_lines or {}) do
      local y0, y1 = M.at_least((line - 1) * h / map_lines, line * h / map_lines, max(2, floor(m.min_px / 2)), h)
      add_band(rows, h, y0, y1, m.code_x0, m.code_x1, palette.search, has_code and e.search_alpha or 1)
    end
  end

  -- 3. Code shape.
  if has_code then
    code_runs(rows, spec.code, m, map_lines, h)
  end

  -- 4. Current hunk: 1px outline lines above and below, across the strip.
  if palette.outline then
    for i, s in ipairs(ordered) do
      if s.current then
        local y0, y1 = marked[i][1], marked[i][2]
        add_band(rows, h, y0 - 1, y0, 0, m.diag_x0, palette.outline, 1)
        add_band(rows, h, y1, y1 + 1, 0, m.diag_x0, palette.outline, 1)
      end
    end
  end

  -- 5. Hunk rail.
  for i, s in ipairs(ordered) do
    local fill = palette[s.kind] and palette[s.kind].fill
    add_band(rows, h, marked[i][1], marked[i][2], 0, m.rail, fill, 1)
  end

  -- 6. Diagnostic rail, most severe drawn last.
  for _, d in ipairs(diags) do
    local y0, y1 = diag_extent(d)
    add_band(rows, h, y0, y1, m.diag_x0, w, diag_colors[d.severity], 1)
  end
  return rows, m
end

local function byte(v)
  return floor(v + 0.5)
end

--- Rasterize the strip (see layers() for spec). Returns RGBA bytes,
--- width_px, height_px. Uncovered pixels are transparent so the cell
--- background (viewport band, cursor row) shows through.
function M.render(spans, spec)
  local rows, m = M.layers(spans, spec)
  local w, h = m.width, m.height
  if w <= 0 or h <= 0 then
    return "", w, h
  end
  local transparent_row = string.rep("\0\0\0\0", w)
  local r, g, b, a = {}, {}, {}, {}
  local out = {}
  local char = string.char
  for y = 0, h - 1 do
    local runs = rows[y]
    if not runs then
      out[y + 1] = transparent_row
    else
      for x = 0, w - 1 do
        r[x], g[x], b[x], a[x] = 0, 0, 0, 0
      end
      for _, run in ipairs(runs) do
        local x0, x1, rgb, alpha = run[1], run[2], run[3], run[4]
        for x = max(0, floor(x0)), min(w, ceil(x1)) - 1 do
          local cov = min(x1, x + 1) - max(x0, x)
          local sa = alpha * min(1, cov)
          if sa > 0 then
            -- Straight-alpha source-over.
            local da = a[x]
            local inv = da * (1 - sa)
            local oa = sa + inv
            r[x] = (rgb[1] * sa + r[x] * inv) / oa
            g[x] = (rgb[2] * sa + g[x] * inv) / oa
            b[x] = (rgb[3] * sa + b[x] * inv) / oa
            a[x] = oa
          end
        end
      end
      local parts = {}
      for x = 0, w - 1 do
        if a[x] <= 0 then
          parts[x + 1] = "\0\0\0\0"
        else
          parts[x + 1] = char(byte(r[x]), byte(g[x]), byte(b[x]), byte(a[x] * 255))
        end
      end
      out[y + 1] = table.concat(parts)
    end
  end
  return table.concat(out), w, h
end

return M
