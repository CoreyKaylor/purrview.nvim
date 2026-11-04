-- One side of a diffbandit.nvim 2-way session as a minimap source: its
-- pane buffer and lines, and the session's own hunk marks (which follow
-- its alignment and current chunk) instead of git's.
--
-- Every access is guarded: diffbandit's session object is not a public API,
-- so a shape change degrades to "no marks" rather than an error.
local M = {}

M.name = "diffbandit"

local function call(fn, ...)
  local ok, v = pcall(fn, ...)
  if ok then
    return v
  end
  return nil
end

--- session = diffbandit Session, side = "left" | "right"; diag =
--- config.diagnostics ({ enabled, min_severity }).
function M.session_side(session, side, diag)
  diag = diag or {}
  local p = { session = session, side = side }

  function p.buf()
    return side == "left" and session.left_buf or session.right_buf
  end

  -- Cached per buffer and changedtick: painters key on the text, and a
  -- full copy per paint would be wasted work.
  function p.lines()
    local buf = p.buf()
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
      return {}
    end
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    if p.lines_buf ~= buf or p.lines_tick ~= tick then
      p.lines_cache = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      p.lines_buf, p.lines_tick = buf, tick
    end
    return p.lines_cache
  end

  function p.line_count()
    local buf = p.buf()
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
      return 0
    end
    return vim.api.nvim_buf_line_count(buf)
  end

  function p.marks()
    if type(session.overview_marks) ~= "function" then
      return {}
    end
    local marks = call(session.overview_marks, session, side)
    return type(marks) == "table" and marks or {}
  end

  if diag.enabled ~= false then
    function p.diagnostics()
      local buf = p.buf()
      if not (buf and vim.api.nvim_buf_is_valid(buf)) then
        return {}
      end
      return require("purrview.sources.diagnostics").get(buf, diag.min_severity or "warn")
    end
  end

  return p
end

return M
