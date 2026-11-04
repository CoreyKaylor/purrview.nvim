-- purrview.nvim: a minimap for Neovim drawn with Kitty graphics (Ghostty,
-- Kitty, other libghostty terminals), falling back to braille dots and then
-- block cells.
local M = {}

local configured = false

local function ensure()
  if not configured then
    M.setup()
  end
end

--- Configure purrview (optional: :Purrview works with the defaults).
function M.setup(opts)
  local config = require("purrview.config")
  local cfg = config.setup(opts)
  configured = true
  -- Repaints after a theme change come from kitty/init.lua (every host,
  -- including attach()ed ones), once per minimap.
  require("purrview.highlights").setup()
  local editor = require("purrview.editor")
  editor._reset()
  if cfg.editor.enabled ~= false then
    editor.setup()
  end
  return cfg
end

function M.open(win)
  ensure()
  return require("purrview.editor").open(win)
end

function M.close(win)
  ensure()
  return require("purrview.editor").close(win)
end

function M.toggle(win)
  ensure()
  return require("purrview.editor").toggle(win)
end

--- Repaint every minimap, re-sending images.
function M.refresh()
  ensure()
  require("purrview.highlights").apply()
  for _, mm in ipairs(require("purrview.editor").list()) do
    mm:refresh_images()
  end
end

--- Attach a minimap with a caller-supplied target, placement and source
--- (see minimap.lua Minimap.new). For hosts that own their layout, e.g. a
--- diffbandit sidecar: placement = require("purrview.placement").managed(
--- get_win, get_buf), source = require("purrview.sources.diffbandit")
--- .session_side(session, side). The caller closes it with mm:close().
function M.attach(spec)
  ensure()
  local mm = require("purrview.minimap").new(spec)
  mm:render()
  return mm
end

--- Diagnostic snapshot of the minimap for `win` (or every one).
function M.info(win)
  ensure()
  local editor = require("purrview.editor")
  if win then
    local mm = editor.get(win == 0 and vim.api.nvim_get_current_win() or win)
    return mm and mm:info() or nil
  end
  local out = {}
  for _, mm in ipairs(editor.list()) do
    out[#out + 1] = mm:info()
  end
  return out
end

return M
