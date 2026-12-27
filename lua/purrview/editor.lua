-- Minimaps for ordinary editor windows: one per window, opened by :Purrview
-- or automatically (config.editor.auto). The strip is a float on the
-- window's right edge (placement.lua) fed by sources.buffer (git hunks,
-- diagnostics). diffbandit tabs follow integrations/diffbandit.lua.
local Minimap = require("purrview.minimap")
local config_mod = require("purrview.config")
local diffbandit = require("purrview.integrations.diffbandit")
local placement = require("purrview.placement")
local sources = require("purrview.sources")

local M = {}

local instances = {}
local group

local function cfg()
  return config_mod.get()
end

local function editor_opts()
  return cfg().editor or {}
end

local function contains(list, v)
  for _, x in ipairs(list or {}) do
    if x == v then
      return true
    end
  end
  return false
end

--- How `win` may show a minimap: nil (not at all), "buffer" (git/diag
--- source) or "session", session, side (a diffbandit pane).
function M.classify(win)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return nil
  end
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    return nil
  end
  local kind, session, side = diffbandit.classify(win, cfg())
  if kind == "skip" then
    return nil
  end
  if kind == "session" then
    return "session", session, side
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local opts = editor_opts()
  local bt = vim.bo[buf].buftype
  if bt ~= "" and contains(opts.exclude_buftypes, bt) then
    return nil
  end
  if contains(opts.exclude_filetypes, vim.bo[buf].filetype) then
    return nil
  end
  return "buffer"
end

function M.eligible(win)
  return M.classify(win) ~= nil
end

function M.get(win)
  local mm = instances[win]
  if mm and not mm.disposed then
    return mm
  end
  instances[win] = nil
  return nil
end

local function resolve(win)
  return (win == nil or win == 0) and vim.api.nvim_get_current_win() or win
end

function M.close(win)
  win = resolve(win)
  local mm = instances[win]
  instances[win] = nil
  if mm then
    mm:close()
  end
end

function M.open(win)
  win = resolve(win)
  if not group then
    M.setup()
  end
  local kind, session, side = M.classify(win)
  if not kind then
    return nil
  end
  local existing = M.get(win)
  if existing then
    existing:render()
    return existing
  end
  local opts = editor_opts()
  local source
  local min_window_width = opts.min_window_width
  if kind == "session" then
    source = require("purrview.sources.diffbandit").session_side(session, side, cfg().diagnostics)
    min_window_width = diffbandit.min_window_width(cfg())
  else
    source = sources.buffer(vim.api.nvim_win_get_buf(win), cfg())
  end
  local mm = Minimap.new({
    config = cfg(),
    target = function()
      return win
    end,
    placement = placement.float({ min_window_width = min_window_width, zindex = opts.zindex }),
    source = source,
    on_target_closed = function()
      M.close(win)
    end,
  })
  mm.kind = kind
  instances[win] = mm
  mm:render()
  return mm
end

function M.toggle(win)
  win = resolve(win)
  if M.get(win) then
    M.close(win)
    return nil
  end
  return M.open(win)
end

--- All open editor minimaps.
function M.list()
  local out = {}
  for win in pairs(instances) do
    local mm = M.get(win)
    if mm then
      out[#out + 1] = mm
    end
  end
  return out
end

function M.close_all()
  for win in pairs(instances) do
    M.close(win)
  end
end

-- A window switched buffers: rebind, or close when no longer eligible.
local function on_buf_win_enter(win)
  local mm = M.get(win)
  if mm then
    local kind, session, side = M.classify(win)
    -- A different kind, or a diffbandit session replaced in the same tab:
    -- the source captured the old one, so start over.
    local stale = kind == "session" and (mm.source.session ~= session or mm.source.side ~= side)
    if kind ~= mm.kind or stale then
      -- The user had a minimap here: keep one if the window is still
      -- eligible (new source kind or new session), else drop it.
      M.close(win)
      if kind then
        M.open(win)
      end
      return
    end
    local buf = vim.api.nvim_win_get_buf(win)
    if mm.source.set_buffer and mm.source.bufnr ~= buf then
      mm.source.set_buffer(mm, buf)
    end
    mm:render()
    return
  end
  if diffbandit.enabled(cfg()) then
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "DiffBanditSessionOpen",
      callback = function(ev)
        local tab = type(ev.data) == "table" and ev.data.tabpage or nil
        vim.schedule(function()
          local session = diffbandit.session_for_tab(tab)
          if session then
            diffbandit.attach_session(session)
          end
        end)
      end,
    })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "DiffBanditFileChanged",
      callback = function(ev)
        local tab = type(ev.data) == "table" and ev.data.tabpage or nil
        vim.schedule(function()
          local session = diffbandit.session_for_tab(tab)
          if session then
            diffbandit.refresh_session(session, { reset_code = true, open = true, immediate = true })
          end
        end)
      end,
    })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "DiffBanditSessionClose",
      callback = function(ev)
        local tab = type(ev.data) == "table" and ev.data.tabpage or nil
        vim.schedule(function()
          diffbandit.close_session(tab)
        end)
      end,
    })
    if diffbandit.loaded() then
      vim.schedule(function()
        diffbandit.attach_all()
      end)
    end
  end
  if editor_opts().auto and editor_opts().enabled ~= false then
    M.open(win)
  end
end

--- Install buffer-switch tracking (and auto-open when configured).
function M.setup()
  group = vim.api.nvim_create_augroup("PurrviewEditor", { clear = true })
  vim.api.nvim_create_autocmd({ "BufWinEnter", "WinNew", "TabEnter", "FileType" }, {
    group = group,
    callback = function()
      -- Scheduled: a diffbandit view registers its tab only after its
      -- windows exist, and a new window gets its buffer after WinNew.
      vim.schedule(function()
        local current = vim.api.nvim_get_current_win()
        local wins = { current }
        for win in pairs(instances) do
          if win ~= current then
            wins[#wins + 1] = win
          end
        end
        for _, win in ipairs(wins) do
          if vim.api.nvim_win_is_valid(win) then
            on_buf_win_enter(win)
          end
        end
      end)
    end,
  })
  if diffbandit.enabled(cfg()) then
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "DiffBanditSessionOpen",
      callback = function(ev)
        local tab = type(ev.data) == "table" and ev.data.tabpage or nil
        vim.schedule(function()
          local session = diffbandit.session_for_tab(tab)
          if session then
            diffbandit.attach_session(session)
          end
        end)
      end,
    })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "DiffBanditFileChanged",
      callback = function(ev)
        local tab = type(ev.data) == "table" and ev.data.tabpage or nil
        vim.schedule(function()
          local session = diffbandit.session_for_tab(tab)
          if session then
            diffbandit.refresh_session(session, { reset_code = true, open = true, immediate = true })
          end
        end)
      end,
    })
    vim.api.nvim_create_autocmd("User", {
      group = group,
      pattern = "DiffBanditSessionClose",
      callback = function(ev)
        local tab = type(ev.data) == "table" and ev.data.tabpage or nil
        vim.schedule(function()
          diffbandit.close_session(tab)
        end)
      end,
    })
    if diffbandit.loaded() then
      vim.schedule(function()
        diffbandit.attach_all()
      end)
    end
  end
  if editor_opts().auto and editor_opts().enabled ~= false then
    vim.schedule(function()
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if M.eligible(win) then
          M.open(win)
        end
      end
    end)
  end
end

--- Forget the manager's autocmds (tests).
function M._reset()
  M.close_all()
  if group then
    pcall(vim.api.nvim_del_augroup_by_id, group)
    group = nil
  end
end

return M
