-- What a minimap draws for a buffer: its lines, hunk marks and
-- diagnostics.
--
-- Hunk source resolution (config.git.source):
--   "auto"      gitsigns when attached to the buffer, else mini.diff when
--               enabled for it, else purrview's own index diff
--   "gitsigns" | "mini_diff" | "index"   only that source
--   false       no hunks
-- The choice is re-checked on every paint, so a plugin attaching late (lazy
-- loading) takes over without reopening the minimap.
local diagnostics = require("purrview.sources.diagnostics")
local git_index = require("purrview.sources.git_index")
local gitsigns = require("purrview.sources.gitsigns")
local hunks_mod = require("purrview.sources.hunks")
local mini_diff = require("purrview.sources.mini_diff")

local M = {}

M.EXTERNAL = { gitsigns, mini_diff }

--- The external hunk source in charge of `buf` for `setting`, or nil.
function M.external_for(buf, setting)
  if setting == false or setting == "index" then
    return nil
  end
  for _, src in ipairs(M.EXTERNAL) do
    if (setting == "auto" or setting == nil or setting == src.name) and src.available(buf) then
      return src
    end
  end
  return nil
end

--- Source for an ordinary buffer. cfg = purrview config.
function M.buffer(bufnr, cfg)
  cfg = cfg or require("purrview.config").get()
  local git_cfg = cfg.git or {}
  local setting = git_cfg.source
  if setting == nil then
    setting = "auto"
  end
  local p = { bufnr = bufnr }
  local index
  local mm_ref

  local function lines()
    if not vim.api.nvim_buf_is_valid(p.bufnr) then
      return {}
    end
    local tick = vim.api.nvim_buf_get_changedtick(p.bufnr)
    if p.lines_tick ~= tick then
      p.lines_cache = vim.api.nvim_buf_get_lines(p.bufnr, 0, -1, false)
      p.lines_tick = tick
    end
    return p.lines_cache
  end

  local function notify()
    if mm_ref and not mm_ref.disposed then
      mm_ref:request_render()
    end
  end

  local function ensure_index()
    if index or setting == false or (setting ~= "auto" and setting ~= "index") then
      return
    end
    index = git_index.new(p.bufnr, lines, notify, { debounce_ms = git_cfg.debounce_ms })
    index.refresh()
  end

  --- Current hunks and the name of the source that produced them.
  function p.hunks()
    if setting == false then
      return {}, nil
    end
    local ext = M.external_for(p.bufnr, setting)
    if ext then
      return ext.hunks(p.bufnr) or {}, ext.name
    end
    if setting ~= "auto" and setting ~= "index" then
      return {}, nil
    end
    ensure_index()
    return index.get(), "index"
  end

  function p.buf()
    return p.bufnr
  end

  p.lines = lines

  function p.line_count()
    if not vim.api.nvim_buf_is_valid(p.bufnr) then
      return 0
    end
    return vim.api.nvim_buf_line_count(p.bufnr)
  end

  -- Marks are rebuilt only when the hunks or the hunk under the cursor
  -- change, so painters can key on table identity.
  function p.marks(mm)
    local win = mm:target_win()
    local cursor = win and vim.api.nvim_win_get_cursor(win)[1] or nil
    local hunks, name = p.hunks()
    local sig = hunks_mod.signature(hunks)
    local current = hunks_mod.current_index(hunks, cursor)
    local cache = p.marks_cache
    if not (cache and cache.sig == sig and cache.current == current) then
      cache = { sig = sig, current = current, marks = hunks_mod.hunk_marks(hunks, current), source = name }
      p.marks_cache = cache
    end
    p.hunk_source = name
    return cache.marks
  end

  local diag = cfg.diagnostics or {}
  if diag.enabled ~= false then
    function p.diagnostics()
      local items = diagnostics.get(p.bufnr, diag.min_severity or "warn")
      -- Same identity while unchanged (painters memoise on it).
      local parts = {}
      for i, d in ipairs(items) do
        parts[i] = d.line .. ":" .. d.severity
      end
      local key = table.concat(parts, ",")
      if p.diag_cache and p.diag_cache.key == key then
        return p.diag_cache.items
      end
      p.diag_cache = { key = key, items = items }
      return items
    end
  end

  function p.on_text_changed()
    if index then
      index.on_text_changed()
    end
  end

  function p.attach(mm)
    mm_ref = mm
    p.augroup = vim.api.nvim_create_augroup("PurrviewSource" .. mm.id, { clear = true })
    -- The index changes on write-and-stage, external git commands (focus
    -- returns) and staging from other plugins (buffer entered again).
    vim.api.nvim_create_autocmd({ "BufWritePost", "BufEnter", "FocusGained" }, {
      group = p.augroup,
      callback = function(ev)
        if index and (ev.event == "FocusGained" or ev.buf == p.bufnr) then
          index.refresh()
        end
      end,
    })
    vim.api.nvim_create_autocmd("User", {
      group = p.augroup,
      pattern = { gitsigns.event, mini_diff.event },
      callback = function(ev)
        local src = ev.match == gitsigns.event and gitsigns or mini_diff
        local b = src.event_buf(ev)
        if b == nil or b == p.bufnr then
          notify()
        end
      end,
    })
  end

  function p.detach()
    if index then
      index.detach()
    end
    if p.augroup then
      pcall(vim.api.nvim_del_augroup_by_id, p.augroup)
      p.augroup = nil
    end
  end

  --- The target window now shows another buffer.
  function p.set_buffer(mm, buf)
    p.bufnr = buf
    p.lines_cache, p.lines_tick, p.marks_cache, p.diag_cache = nil, nil, nil, nil
    if index then
      index.set_buffer(buf)
    end
    mm:reset_code()
  end

  --- Test hook: the builtin index loader (nil until used).
  function p._index()
    return index
  end

  return p
end

return M
