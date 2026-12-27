-- Minimap: a strip describing one target window.
--
-- Derived from diffbandit.nvim's minimap/init.lua (minimap-kitty branch).
-- What differs between uses is supplied by the caller:
--   * a placement (placement.lua): a float on the target's right edge, or a
--     host-managed window (diffbandit's overview sidecar);
--   * a source (sources/init.lua): lines, hunk marks and diagnostics.
-- The minimap owns everything else: tier choice (render/init.lua), scale,
-- the code shape, overlays, its Kitty host registration, triggers, mouse.
local braille = require("purrview.render.braille")
local blocks = require("purrview.render.blocks")
local cells = require("purrview.render.cells")
local config_mod = require("purrview.config")
local detect = require("purrview.kitty.detect")
local display = require("purrview.model.display")
local highlights = require("purrview.highlights")
local image = require("purrview.kitty.image")
local kitty = require("purrview.kitty")
local kitty_paint = require("purrview.render.kitty")
local mouse = require("purrview.mouse")
local placement = require("purrview.placement")
local projection = require("purrview.model.projection")
local raster = require("purrview.render.raster")
local render = require("purrview.render")
local schedule = require("purrview.util.schedule")
local smooth_scroll = require("purrview.util.smooth_scroll")
local syntax = require("purrview.model.syntax")

local Minimap = {}
Minimap.__index = Minimap

local next_id = 0
local live_minimaps = setmetatable({}, { __mode = "k" })
local global_compact = false

-- One namespace for every strip: each minimap paints only its own buffer.
local NS = vim.api.nvim_create_namespace("PurrviewMinimap")

local function valid_win(win)
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

local function valid_buf(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

--- spec = {
---   config?      purrview config (default: current)
---   target       fn() -> win: the window the strip describes
---   placement    { ensure(mm, width) -> win, buf | nil, hide(mm), close(mm),
---                  follows_layout? }
---   source       { buf(mm), lines(mm), line_count(mm), marks(mm),
---                  diagnostics?(mm), attach?(mm), detach?(mm),
---                  on_text_changed?(mm), set_buffer?(mm, buf) }
---   on_target_closed?(mm)
---   on_keyboard_enter?(mm)   entered by keyboard; default focuses target
---   width?(mm, tier) -> cells  host-chosen width; default config.width
--- }
function Minimap.new(spec)
  next_id = next_id + 1
  local mm = setmetatable({
    id = next_id,
    config = spec.config or config_mod.get(),
    target = spec.target,
    placement = spec.placement,
    source = spec.source,
    on_target_closed = spec.on_target_closed,
    on_keyboard_enter = spec.on_keyboard_enter,
    width_fn = spec.width,
    compact = spec.compact,
    ns = NS,
    code_generation = 0,
    cell_memo = {},
    display_cache = {},
    display_proj = {},
    paints = 0,
  }, Minimap)
  live_minimaps[mm] = true
  -- Its own Kitty host: resolves "kitty" | "cells" now, follows a later
  -- probe answer or a terminal rejection, and re-sends on theme changes.
  kitty.attach(mm, {
    on_change = function()
      mm:render()
    end,
    refresh = function()
      mm:refresh_images()
    end,
  })
  if mm.source.attach then
    mm.source.attach(mm)
  end
  mm:install_autocmds()
  return mm
end

function Minimap:target_win()
  local win = self.target()
  return valid_win(win) and win or nil
end

function Minimap:target_buf()
  local buf = self.source.buf(self)
  return valid_buf(buf) and buf or nil
end

--- Tier right now ("kitty" | "braille" | "blocks") and why.
function Minimap:tier()
  return render.tier(self)
end

--- Whether this minimap is currently in compact (tight scrollbar) mode.
function Minimap:is_compact()
  if self.compact ~= nil then
    return self.compact == true
  end
  return global_compact
end

--- Read global compact mode.
function Minimap.is_global_compact()
  return global_compact
end

--- Set global compact mode and re-render every live minimap.
function Minimap.set_global_compact(enabled)
  local next_state = enabled == true
  if global_compact == next_state then
    return global_compact
  end
  global_compact = next_state
  for mm in pairs(live_minimaps) do
    if not mm.disposed and mm.compact == nil then
      mm:render()
    end
  end
  return global_compact
end

function Minimap:width(tier)
  tier = tier or self:tier()
  local compact = self:is_compact()
  if self.width_fn then
    return self.width_fn(self, tier, compact)
  end
  return config_mod.width(self.config, tier, compact)
end

--- Theme refresh / retransmission: re-send the image, rebuild colours.
function Minimap:refresh_images()
  kitty_paint.invalidate(self)
  self.code_generation = self.code_generation + 1
  self.cell_memo = {}
  self:render()
end

-- --- state -----------------------------------------------------------------

local function code_shape_on(self, tier)
  if self:is_compact() then
    return false
  end
  return self.config.code_shape ~= false and tier ~= "blocks"
end

-- Scale and code geometry per tier.
local function geometry(self, tier, cols, height, line_count)
  local g = { tier = tier, cols = cols }
  local code = code_shape_on(self, tier)
  local ctx
  if tier == "kitty" then
    g.cell = detect.cell_size(self.config)
    g.char_px = raster.char_px(g.cell.w)
    g.code_columns = raster.code_columns({
      cols = cols,
      rows = 1,
      cell_w = g.cell.w,
      cell_h = g.cell.h,
      char_px = g.char_px,
      emphasis = self.config.emphasis,
    })
    ctx = code and { cell = g.cell, char_px = g.char_px } or nil
  elseif tier == "braille" then
    -- Each dot column samples several source columns: a 10-cell strip has
    -- 16 dot columns over the first `code_columns` (default 100) columns.
    g.code_columns = tonumber(self.config.code_columns) or 100
    ctx = code and { dots_per_row = braille.DOTS_PER_ROW } or nil
  end
  g.code = code
  g.min_reduction = projection.min_reduction(self.config.min_reduction, ctx)
  g.map_lines = projection.map_lines(line_count, height, g.min_reduction)
  return g
end

-- Identity of the text a paint describes: the target buffer and its
-- changedtick. Not the lines table: sources may build a fresh one per call.
local function text_key(self, lines)
  local buf = self:target_buf()
  if buf then
    return buf .. "@" .. vim.api.nvim_buf_get_changedtick(buf)
  end
  return tostring(lines)
end

local function search_lines(self, lines)
  if self.config.search == false then
    return {}
  end
  local pattern = projection.active_search()
  if not pattern then
    return {}
  end
  local key = table.concat({
    pattern,
    tostring(vim.o.ignorecase),
    tostring(vim.o.smartcase),
    text_key(self, lines),
  }, "\31")
  if self.search_cache and self.search_cache.key == key then
    return self.search_cache.lines
  end
  local found = projection.search_lines(lines, pattern)
  self.search_cache = { key = key, lines = found }
  return found
end

local VISUAL_MODES = { v = true, V = true, ["\22"] = true }

local function selection(win)
  if vim.api.nvim_get_current_win() ~= win then
    return nil
  end
  if not VISUAL_MODES[vim.api.nvim_get_mode().mode] then
    return nil
  end
  return { first = vim.fn.line("v"), last = vim.fn.line(".") }
end

-- Code-shape runs, cached per lines, columns and buffer tick. Edits keep
-- the previous shape until typing pauses: treesitter capture iteration costs
-- ~20ms per 1000 lines.
local function code_layer(self, lines, columns, encode)
  local buf = self:target_buf()
  -- The filetype is part of the key: a buffer whose filetype is set after
  -- the first build (late detection, :setf) gets its syntax colours.
  local ft = buf and vim.bo[buf].filetype or ""
  local key = table.concat({ text_key(self, lines), columns, self.code_generation, ft, encode and "img" or "txt" }, ":")
  local cached = self.code_cache
  if cached and cached.key == key then
    return cached
  end
  if
    cached
    and cached.buf == buf
    and cached.columns == columns
    and cached.generation == self.code_generation
    and cached.ft == ft
    and cached.encoded == (encode ~= nil)
  then
    local delay = tonumber(self.config.code_debounce_ms) or 400
    schedule.reschedule_once(self, "code_rebuild_scheduled", function()
      if self.code_cache == cached then
        self.code_cache = nil
        self:render()
      end
    end, delay)
    return cached
  end
  local built = syntax.build(lines, {
    buf = buf,
    max_cols = columns,
    tabstop = buf and vim.bo[buf].tabstop or 8,
    encode = encode,
  })
  built.key = key
  built.buf = buf
  built.generation = self.code_generation
  built.ft = ft
  built.columns = columns
  built.encoded = encode ~= nil
  self.code_cache = built
  self.code_builds = (self.code_builds or 0) + 1
  return built
end

-- Memoize display-row projections per (raw_table, dmap.key) so cursor moves
-- and scrolls reuse the exact same table identity.
local function project_cached(self, slot, dmap, raw, fn)
  if not dmap.active then
    return raw
  end
  local entry = self.display_proj[slot]
  if entry and entry.key == dmap.key and entry.raw == raw then
    return entry.out
  end
  local out = fn(dmap, raw)
  self.display_proj[slot] = { key = dmap.key, raw = raw, out = out }
  return out
end

--- Everything one paint needs, or nil when the target is gone.
function Minimap:state(tier)
  local win = self:target_win()
  if not win then
    return nil
  end
  tier = tier or self:tier()
  -- Text-area rows: a winbar is part of the window height but not of the
  -- text the strip sits beside.
  local area = placement.text_area(win)
  local height = math.max(1, area and area.height or vim.api.nvim_win_get_height(win))
  local cols = self:width(tier)
  local wants_search = self.config.search ~= false and projection.active_search() ~= nil
  local need_lines = code_shape_on(self, tier) or wants_search
  local lines = need_lines and (self.source.lines(self) or {}) or {}
  local raw_line_count = need_lines and #lines or self.source.line_count(self)
  local dmap = display.for_window(win, raw_line_count, self.display_cache)
  self.last_display_rows = dmap.total_rows
  local display_count = dmap.total_rows
  local g = geometry(self, tier, cols, height, display_count)
  local raw_marks = self.source.marks(self) or {}
  local raw_diags = self.source.diagnostics and self.source.diagnostics(self) or {}
  local raw_search = search_lines(self, lines)
  local raw_selection = self.config.selection ~= false and selection(win) or nil
  local s = {
    win = win,
    tier = tier,
    geometry = g,
    display = dmap,
    cols = cols,
    rows = height,
    lines = lines,
    marks = project_cached(self, "marks", dmap, raw_marks, display.project_marks),
    diagnostics = project_cached(self, "diags", dmap, raw_diags, display.project_diagnostics),
    line_count = display_count,
    raw_line_count = raw_line_count,
    map_lines = g.map_lines,
    height = height,
    cursor_line = dmap.cursor_row(),
    viewport = dmap.viewport(height),
    selection = display.project_selection(dmap, raw_selection),
    search_lines = project_cached(self, "search", dmap, raw_search, display.project_search),
  }
  s.overlays = projection.row_overlays(s, {
    viewport = self.config.viewport,
    selection = self.config.selection,
    cursor = self.config.cursor,
  })
  return s
end

-- --- paint -----------------------------------------------------------------

-- Content signature of a marks list, recomputed only when the table changes
-- (sources that build fresh tables still hit the painters' caches).
local function marks_key(self, marks)
  if marks ~= self.marks_seen then
    local parts = {}
    for i, m in ipairs(marks) do
      parts[i] = m.line .. m.kind:sub(1, 1) .. (m.current and "*" or "")
    end
    self.marks_seen, self.marks_sig = marks, table.concat(parts, ",")
  end
  return self.marks_sig
end

local function diag_key(diags)
  local parts = {}
  for _, d in ipairs(diags or {}) do
    parts[#parts + 1] = d.line .. ":" .. d.severity
  end
  return table.concat(parts, ",")
end

local function projected_code(self, s, encode)
  if not s.geometry.code then
    return nil
  end
  local code = code_layer(self, s.lines, s.geometry.code_columns, encode)
  if not (code and s.display and s.display.active) then
    return code
  end
  local key = (code.key or "") .. "|d:" .. s.display.key
  local cached = self.display_proj.code
  if cached and cached.key == key then
    return cached.out
  end
  local out = display.project_code(s.display, code)
  self.display_proj.code = { key = key, out = out }
  return out
end

local function paint_braille(self, s)
  local p = highlights.palette()
  local alpha = math.min(1, ((self.config.emphasis or {}).code_alpha or 0.55) + 0.25)
  local code = projected_code(self, s)
  local key = table.concat({
    "braille",
    s.cols,
    s.rows,
    tostring(s.map_lines),
    s.line_count,
    marks_key(self, s.marks),
    diag_key(s.diagnostics),
    code and code.key or "-",
  }, "|")
  cells.paint(self.cell_memo, { buf = s.buf, ns = self.ns, rows = s.rows, overlays = s.overlays }, key, function()
    return braille.grid({
      cols = s.cols,
      rows = s.rows,
      line_count = s.line_count,
      map_lines = s.map_lines,
      code = code,
      marks = s.marks,
      diagnostics = s.diagnostics,
      colors = { add = p.add, change = p.change, delete = p.delete },
      rgb_to_int = highlights.rgb_to_int,
      dim = function(v)
        return highlights.blend(p.strip, v, alpha)
      end,
      kind_groups = highlights.KIND_GROUP,
      diag_groups = highlights.DIAGNOSTIC_GROUPS,
    })
  end)
end

local function paint_blocks(self, s)
  local key = table.concat({
    "blocks",
    s.cols,
    s.rows,
    tostring(s.map_lines),
    s.line_count,
    marks_key(self, s.marks),
    diag_key(s.diagnostics),
    table.concat(s.search_lines or {}, ","),
  }, "|")
  -- Search rows are drawn in the content (▐), not as a row background.
  local overlays = vim.tbl_extend("force", s.overlays, { search_rows = {} })
  cells.paint(self.cell_memo, { buf = s.buf, ns = self.ns, rows = s.rows, overlays = overlays }, key, function()
    return blocks.grid({
      cols = s.cols,
      rows = s.rows,
      line_count = s.line_count,
      map_lines = s.map_lines,
      marks = s.marks,
      diagnostics = s.diagnostics,
      search_lines = s.search_lines,
      kind_groups = highlights.KIND_GROUP,
      kind_row_groups = highlights.KIND_ROW_GROUP,
      diag_groups = highlights.DIAGNOSTIC_GROUPS,
      search_group = "PurrviewSearch",
    })
  end)
end

local function paint_kitty(self, s)
  local encode = image.encoder(self.config)
  local code = projected_code(self, s, encode)
  return kitty_paint.paint(self, {
    buf = s.buf,
    ns = self.ns,
    cols = s.cols,
    rows = s.rows,
    marks = s.marks,
    line_count = s.line_count,
    map_lines = s.map_lines,
    overlays = s.overlays,
    search_lines = s.search_lines,
    diagnostics = s.diagnostics,
    code = code,
    char_px = s.geometry.char_px,
  })
end

function Minimap:render()
  if self.disposed then
    return
  end
  local tier = self:tier()
  local s = self:state(tier)
  if s and tier == "kitty" and not kitty_paint.fits(s.cols, s.rows) then
    -- Too many rows for placeholders: the best cell tier until the layout
    -- changes (decided before painting so the cell content stays cached).
    tier = render.below("kitty")
    s = self:state(tier)
  end
  if not s then
    self.placement.hide(self)
    self.win = nil
    return
  end
  local win, buf = self.placement.ensure(self, s.cols)
  if not (valid_win(win) and valid_buf(buf)) then
    self.win = nil
    return
  end
  self.win, self.buf = win, buf
  s.buf = buf
  if self.config.mouse ~= false then
    mouse.register(win, buf, self)
  end
  if tier ~= self.painted_tier then
    -- Leaving a tier: drop its image / cell content.
    if self.painted_tier == "kitty" then
      kitty_paint.destroy(self)
    end
    self.cell_memo = {}
    vim.api.nvim_buf_clear_namespace(buf, cells.content_ns, 0, -1)
    vim.api.nvim_buf_clear_namespace(buf, self.ns, 0, -1)
  end
  if tier == "kitty" then
    paint_kitty(self, s)
  elseif tier == "braille" then
    paint_braille(self, s)
  elseif tier == "blocks" then
    paint_blocks(self, s)
  end
  self.painted_tier = tier
  self.paints = self.paints + 1
end

--- Debounced repaint (cursor moves, scrolling, mode changes).
function Minimap:request_render()
  if self.disposed then
    return
  end
  schedule.schedule_once(self, "render_scheduled", function()
    self:render()
  end, tonumber(self.config.debounce_ms) or 32)
end

--- The Kitty image state of this minimap (tests, :Purrview info).
function Minimap:image_state()
  return self.kitty_image
end

--- Drop the cached code shape (a new document).
function Minimap:reset_code()
  self.code_cache = nil
  self.cell_memo = {}
  self.display_cache = {}
  self.display_proj = {}
end

--- Check whether the target window's display-row count changed (e.g. a fold
--- toggled with za/zo/zc without firing WinScrolled or CursorMoved).
function Minimap.check_display_heights()
  for mm in pairs(live_minimaps) do
    if not mm.disposed then
      local win = mm:target_win()
      if win and vim.wo[win].foldenable then
        local ok, h = pcall(vim.api.nvim_win_text_height, win, {})
        if ok and h and h.all ~= mm.last_display_rows then
          mm:request_render()
        end
      end
    end
  end
end

-- --- interaction -------------------------------------------------------------

--- Centre the target on the line (and wrapped sub-row) under strip row `row` (1-based).
function Minimap:jump_to_row(row)
  local s = self:state()
  if not s then
    return
  end
  local drow = projection.line_for_row(row, s.line_count, s.map_lines, s.height)
  local line, sub_row = s.display.location_for_display_row(drow)
  smooth_scroll.guard_win(s.win, function()
    pcall(vim.api.nvim_win_set_cursor, s.win, { line, 0 })
    pcall(vim.api.nvim_win_call, s.win, function()
      vim.cmd("normal! zv")
      if sub_row > 0 and vim.wo[s.win].wrap then
        vim.cmd("normal! " .. sub_row .. "gj")
      end
      vim.cmd("normal! zz")
    end)
  end)
  self:render()
end

--- Scroll the target by `count` lines (positive = down).
function Minimap:scroll(count)
  local win = self:target_win()
  if not win or count == 0 then
    return
  end
  local key = count > 0 and "\5" or "\25"
  smooth_scroll.guard_win(win, function()
    pcall(vim.api.nvim_win_call, win, function()
      vim.cmd("normal! " .. math.abs(count) .. key)
    end)
  end)
end

function Minimap:focus_target()
  local win = self:target_win()
  if win and vim.api.nvim_get_current_win() ~= win then
    pcall(vim.api.nvim_set_current_win, win)
  end
end

-- --- lifecycle ---------------------------------------------------------------

function Minimap:install_autocmds()
  local group = vim.api.nvim_create_augroup("PurrviewMinimap" .. self.id, { clear = true })
  self.augroup = group
  local function guarded(fn)
    return function(ev)
      if self.disposed then
        return
      end
      return fn(ev)
    end
  end
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = guarded(function()
      -- ev.match names only the first scrolled window; v:event has all.
      local target = self:target_win()
      if target and (vim.v.event or {})[tostring(target)] then
        self:request_render()
      end
    end),
  })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "ModeChanged" }, {
    group = group,
    callback = guarded(function()
      if vim.api.nvim_get_current_win() == self:target_win() then
        self:request_render()
      end
    end),
  })
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    pattern = { "/", "?" },
    callback = guarded(function()
      vim.schedule(function()
        self:request_render()
      end)
    end),
  })
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = {
      "hlsearch",
      "termguicolors",
      "wrap",
      "linebreak",
      "breakindent",
      "foldenable",
      "foldlevel",
      "foldmethod",
      "smoothscroll",
      "number",
      "relativenumber",
      "signcolumn",
    },
    callback = guarded(function()
      vim.schedule(function()
        self:render()
      end)
    end),
  })
  if self.source.diagnostics then
    vim.api.nvim_create_autocmd("DiagnosticChanged", {
      group = group,
      callback = guarded(function(ev)
        if ev.buf == self:target_buf() then
          self:request_render()
        end
      end),
    })
  end
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    callback = guarded(function(ev)
      if ev.buf == self:target_buf() then
        if self.source.on_text_changed then
          self.source.on_text_changed(self)
        end
        self:request_render()
      end
    end),
  })
  if self.placement.follows_layout then
    -- A float must follow its target when splits resize OR move (<C-w>x/H/L/r).
    local function area_key(win)
      local a = win and placement.text_area(win)
      return a and table.concat({ a.row, a.col, a.width, a.height }, ":") or nil
    end
    self.last_area_key = area_key(self:target_win())
    vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
      group = group,
      callback = guarded(function()
        vim.schedule(function()
          self.last_area_key = area_key(self:target_win())
          self:render()
        end)
      end),
    })
    vim.api.nvim_create_autocmd({ "WinEnter", "WinClosed" }, {
      group = group,
      callback = guarded(function()
        vim.schedule(function()
          if self.disposed then
            return
          end
          local win = self:target_win()
          local k = area_key(win)
          if k and k ~= self.last_area_key then
            self.last_area_key = k
            self:render()
          end
        end)
      end),
    })
  end
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = guarded(function(ev)
      if tonumber(ev.match) == self.target() then
        vim.schedule(function()
          if self.on_target_closed then
            self.on_target_closed(self)
          else
            self:close()
          end
        end)
      end
    end),
  })
end

function Minimap:close()
  if self.disposed then
    return
  end
  self.disposed = true
  live_minimaps[self] = nil
  schedule.cancel_schedule_once(self, "render_scheduled")
  schedule.cancel_schedule_once(self, "code_rebuild_scheduled")
  if self.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, self.augroup)
  end
  mouse.unregister(self)
  if self.source.detach then
    self.source.detach(self)
  end
  kitty.detach(self)
  self.placement.close(self)
end

--- Snapshot for :Purrview info and tests.
function Minimap:info()
  local tier, why = self:tier()
  local st = self.kitty_image
  return {
    id = self.id,
    tier = tier,
    reason = why,
    painted_tier = self.painted_tier,
    image_mode = self.image_mode,
    compact = self:is_compact(),
    width = self:width(tier),
    paints = self.paints,
    transmits = st and st.transmits or 0,
    image_id = st and st.id or nil,
    cell_builds = self.cell_memo.builds or 0,
    code_builds = self.code_builds or 0,
    detect = { detect.status() },
  }
end

return Minimap
