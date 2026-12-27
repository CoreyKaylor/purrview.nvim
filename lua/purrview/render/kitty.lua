-- Kitty tier: the strip as one Kitty image, at pixel resolution
-- (render/raster.lua), placed through Unicode placeholders.
--
-- Derived from diffbandit.nvim's kitty/overview.lua. The strip buffer is
-- static (line r is strip row r and never scrolls), so its own text is the
-- placeholder grid. The image is re-rasterized and re-sent only when marks,
-- size, cell size, code shape or palette change. The viewport band, the
-- selection and the cursor row are cell backgrounds (per-row highlight
-- groups that keep the image id as foreground) showing through transparent
-- pixels, so scrolling and cursor moves only swap highlights.
local detect = require("purrview.kitty.detect")
local highlights = require("purrview.highlights")
local image = require("purrview.kitty.image")
local projection = require("purrview.model.projection")
local protocol = require("purrview.kitty.protocol")
local raster = require("purrview.render.raster")

local M = {}

local function ensure_groups(st)
  local p = highlights.palette()
  local groups = {
    base = { name = st.hl, bg = p.strip_bg },
    viewport = { name = st.hl .. "Viewport", bg = p.viewport },
    cursor = { name = st.hl .. "Cursor", bg = p.cursor },
    selection = { name = st.hl .. "Selection", bg = p.selection },
  }
  for _, g in pairs(groups) do
    local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = g.name, link = false })
    if not (ok and hl and hl.fg == st.id and hl.bg == g.bg) then
      vim.api.nvim_set_hl(0, g.name, { fg = protocol.id_to_hex(st.id), bg = g.bg })
    end
  end
  return groups
end

--- Raster palette (rgb tables in the image colour space) and its key.
function M.palette(config)
  local p = highlights.palette()
  local encode = image.encoder(config)
  local function rgb(v)
    return v and encode(highlights.int_to_rgb(v)) or nil
  end
  local out = {
    add = { fill = rgb(p.add) },
    change = { fill = rgb(p.change) },
    delete = { fill = rgb(p.delete) },
    outline = rgb(p.outline),
    search = rgb(p.search),
    diagnostics = {},
  }
  local parts = { p.add, p.change, p.delete, p.outline, p.search }
  for sev = 1, 4 do
    out.diagnostics[sev] = rgb(p.diagnostics[sev])
    parts[#parts + 1] = p.diagnostics[sev]
  end
  local _, space = image.encoder(config)
  parts[#parts + 1] = space
  return out, table.concat(vim.tbl_map(tostring, parts), ",")
end

local function set_placeholder_lines(st, buf, cols, rows)
  local key = cols .. "x" .. rows
  if st.lines_key == key and st.lines_buf == buf then
    return true
  end
  local lines = {}
  for r = 0, rows - 1 do
    local run = protocol.placeholder_run(r, 0, cols)
    if not run then
      return false
    end
    lines[#lines + 1] = run
  end
  local modifiable = vim.bo[buf].modifiable
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = modifiable
  st.lines_key, st.lines_buf = key, buf
  return true
end

--- Whether a strip of cols x rows cells can be addressed by placeholders.
function M.fits(cols, rows)
  return cols >= 1 and rows >= 1 and cols <= protocol.MAX_INDEX + 1 and rows <= protocol.MAX_INDEX + 1
end

-- Shrink cell pixels proportionally when the image would exceed the cap; the
-- placement still spans cols x rows cells and the terminal scales it.
local function capped_cell(cell, cols, rows, max_px)
  local w, h = cell.w, cell.h
  max_px = tonumber(max_px) or 4e6
  local area = cols * w * rows * h
  if area > max_px and area > 0 then
    local scale = math.sqrt(max_px / area)
    w = math.max(1, math.floor(w * scale))
    h = math.max(1, math.floor(h * scale))
  end
  return { w = w, h = h }
end

--- Paint the strip. s = { buf, ns, cols, rows, marks, line_count,
--- map_lines, overlays, search_lines, diagnostics, code? }. Returns false
--- when the strip cannot be drawn as an image (the caller falls back).
function M.paint(host, s)
  local buf = s.buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) or not M.fits(s.cols, s.rows) then
    M.destroy(host)
    return false
  end
  local st = host.kitty_image
  if not st then
    st = image.new_state()
    host.kitty_image = st
  end
  local groups = ensure_groups(st)
  if not set_placeholder_lines(st, buf, s.cols, s.rows) then
    M.destroy(host)
    return false
  end

  local cfg = host.config or {}
  local cell = capped_cell(detect.cell_size(cfg), s.cols, s.rows, (cfg.kitty or {}).max_image_px)
  local pal, pal_key = M.palette(cfg)
  -- Cursor moves and scrolling repaint only highlights: reuse the spans and
  -- their key while the marks table (sources cache it) and line count are
  -- the same, and the search key while the search result table is.
  local memo = st.memo or {}
  st.memo = memo
  if memo.marks ~= s.marks or memo.line_count ~= s.line_count then
    memo.marks, memo.line_count = s.marks, s.line_count
    memo.spans = raster.spans(s.marks)
    memo.spans_key = raster.spans_key(memo.spans, s.line_count)
  end
  local search_lines = s.search_lines or {}
  if memo.search ~= search_lines then
    memo.search = search_lines
    memo.search_key = table.concat(search_lines, ",")
  end
  if memo.diagnostics ~= s.diagnostics then
    memo.diagnostics = s.diagnostics
    local parts = {}
    for _, d in ipairs(s.diagnostics or {}) do
      parts[#parts + 1] = d.line .. ":" .. d.severity
    end
    memo.diag_key = table.concat(parts, ",")
  end
  local emphasis = cfg.emphasis or {}
  local key = table.concat({
    memo.diag_key,
    s.cols,
    s.rows,
    cell.w,
    cell.h,
    pal_key,
    memo.spans_key,
    tostring(s.map_lines),
    memo.search_key,
    s.code and s.code.key or "-",
    vim.inspect(emphasis, { newline = "", indent = "" }),
  }, "|")
  if key ~= st.last_key then
    local spec = {
      line_count = s.line_count,
      map_lines = s.map_lines,
      cols = s.cols,
      rows = s.rows,
      cell_w = cell.w,
      cell_h = cell.h,
      palette = pal,
      search_lines = search_lines,
      diagnostics = s.diagnostics,
      code = s.code,
      emphasis = emphasis,
      char_px = s.char_px,
    }
    local bytes, width, height = raster.render(memo.spans, spec)
    image.transmit(host, st, bytes, width, height, { cols = s.cols, rows = s.rows })
    st.last_key = key
  end

  vim.api.nvim_buf_clear_namespace(buf, s.ns, 0, -1)
  local ov = s.overlays or {}
  for row = 1, s.rows do
    local g = groups.base
    if ov.cursor_row == row then
      g = groups.cursor
    elseif projection.in_range(ov.selection, row) then
      g = groups.selection
    elseif projection.in_range(ov.band, row) then
      g = groups.viewport
    end
    vim.api.nvim_buf_set_extmark(buf, s.ns, row - 1, 0, { line_hl_group = g.name })
  end
  return true
end

--- Forget the transmitted image so the next paint re-sends it.
function M.invalidate(host)
  if host.kitty_image then
    host.kitty_image.last_key = nil
  end
end

--- Delete the host's terminal image (tier flip, close).
function M.destroy(host)
  if host.kitty_image then
    image.destroy_state(host.kitty_image)
    host.kitty_image = nil
  end
end

return M
