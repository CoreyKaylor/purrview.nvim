-- purrview.nvim: a minimap for Neovim drawn with Kitty graphics (Ghostty,
-- Kitty, other libghostty terminals), falling back to braille dots and then
-- block cells.
local M = {}

local configured = false
local bound_compact_lhs = nil

local function ensure()
  if not configured then
    M.setup()
  end
end

local function apply_keymaps(cfg, opts)
  local prev = bound_compact_lhs or vim.g._purrview_default_compact_lhs
  if prev and prev ~= "" then
    pcall(vim.keymap.del, "n", prev)
  end
  bound_compact_lhs = nil
  vim.g._purrview_default_compact_lhs = nil
  local lhs = (cfg.keymaps or {}).compact
  if type(lhs) == "string" and lhs ~= "" then
    local explicit = type(opts) == "table" and type(opts.keymaps) == "table" and opts.keymaps.compact ~= nil
    if explicit or vim.fn.maparg(lhs, "n") == "" then
      vim.keymap.set("n", lhs, "<Plug>(PurrviewCompact)", {
        remap = true,
        silent = true,
        desc = "Purrview: toggle compact scrollbar",
      })
      bound_compact_lhs = lhs
    end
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
  require("purrview.minimap").set_global_compact(cfg.compact == true)
  apply_keymaps(cfg, opts)
  local editor = require("purrview.editor")
  editor._reset()
  if cfg.editor.enabled ~= false then
    editor.setup()
  end
  return cfg
end

--- Internal bootstrap hook called from plugin/purrview.lua when a diffbandit
--- session opens before setup() has been called.
function M._on_diffbandit_open(tab)
  if configured then
    return
  end
  ensure()
  local diffbandit = require("purrview.integrations.diffbandit")
  if diffbandit.replaces_overview() then
    local session = diffbandit.session_for_tab(tab)
    if session then
      diffbandit.attach_session(session)
    end
  end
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

--- Toggle or set compact (tight scrollbar) mode globally across all minimaps.
--- Pass true/false to set explicitly, or nil to toggle. Returns the new state.
function M.compact(enabled)
  ensure()
  local Minimap = require("purrview.minimap")
  local next_state = enabled == nil and (not Minimap.is_global_compact()) or (enabled == true)
  return Minimap.set_global_compact(next_state)
end

--- Whether compact (tight scrollbar) mode is currently active.
function M.is_compact()
  return require("purrview.minimap").is_global_compact()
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
