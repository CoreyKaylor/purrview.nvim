-- Kitty graphics host tracking (Ghostty, Kitty, Rex, libghostty terminals).
--
-- Ported from diffbandit.nvim (lua/diffbandit/kitty/init.lua). Hosts (one
-- per minimap) call attach() before their first render. It sets
-- host.image_mode to "kitty" or "cells" and keeps it current: an "auto"
-- probe that resolves later flips hosts to kitty, and a runtime terminal
-- error flips them back to cells. Hosts supply on_change (re-render after a
-- flip) and refresh (repaint after a theme change).
local detect = require("purrview.kitty.detect")

local function painter()
  return require("purrview.render.kitty")
end

local M = {}

-- Minimum interval between activity-driven tmux client checks.
M.TMUX_ACTIVITY_CHECK_MS = 1000

local hosts = setmetatable({}, { __mode = "k" })
local theme_group = nil

local function effective(config)
  if detect.failed() then
    return "cells"
  end
  return detect.resolve(config)
end

-- Re-send every live image (theme change, transmission fallback).
local function refresh_all()
  for host, entry in pairs(hosts) do
    if not host.disposed and host.image_mode == "kitty" then
      M.invalidate(host)
      if entry.refresh then
        pcall(entry.refresh)
      end
    end
  end
end

local function install_theme_refresh()
  if theme_group then
    return
  end
  theme_group = vim.api.nvim_create_augroup("PurrviewKittyTheme", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = theme_group,
    callback = function()
      -- Every host repaints (cell tiers too); scheduled so it runs after
      -- highlights.apply (PurrviewHighlights) re-derived the groups. This is
      -- the only ColorScheme repaint path: one rebuild per minimap.
      vim.schedule(function()
        for host, entry in pairs(hosts) do
          if not host.disposed and entry.refresh then
            if host.image_mode == "kitty" then
              M.invalidate(host)
            end
            pcall(entry.refresh)
          end
        end
      end)
    end,
  })
  -- Quitting: delete every image we placed (the terminal keeps image data
  -- otherwise) and the temp files it has not consumed yet.
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = theme_group,
    callback = function()
      local image = require("purrview.kitty.image")
      for _, st in ipairs(image.live_states()) do
        pcall(image.destroy_state, st)
      end
    end,
  })
  detect.on_retransmit(function()
    vim.schedule(refresh_all)
  end)
  -- tmux: the outer terminal never reports back, so follow the client from
  -- tmux itself. Gaining focus (tmux focus-events) re-sends images, which
  -- covers switching back to the window and reattaching; editor activity
  -- runs a throttled check that catches a reattach (new client, perhaps a
  -- different terminal) even without focus events.
  local last_check = 0
  local function any_host()
    for host in pairs(hosts) do
      if not host.disposed then
        return host
      end
    end
    return nil
  end
  vim.api.nvim_create_autocmd("FocusGained", {
    group = theme_group,
    callback = function()
      local host = any_host()
      if host and detect.passthrough() == "tmux" then
        detect.note_visible()
        last_check = (vim.uv or vim.loop).now()
        detect.tmux_check(host.config, { retransmit = true })
      end
    end,
  })
  local function activity()
    if detect.passthrough() ~= "tmux" then
      return
    end
    local now = (vim.uv or vim.loop).now()
    if now - last_check < M.TMUX_ACTIVITY_CHECK_MS then
      return
    end
    local host = any_host()
    if host then
      last_check = now
      detect.tmux_check(host.config)
    end
  end
  M._tmux_activity = activity
  -- Any typed key or mouse event means someone is looking at this pane
  -- (whatever window has focus, even one where the cursor cannot move).
  -- Keys from :normal, feedkeys or timers (typed == "") prove nothing.
  vim.on_key(function(_, typed)
    if typed == nil or typed == "" then
      return
    end
    -- Stamp now: the key's mapping runs before any scheduled callback and
    -- may render (and transmit) synchronously; a stale stamp would mark that
    -- transmission unconfirmed and re-send every image right after it.
    if detect.passthrough() == "tmux" then
      detect.note_visible()
    end
    vim.schedule(function()
      if detect.passthrough() == "tmux" then
        detect.note_key()
      end
      activity()
    end)
  end, vim.api.nvim_create_namespace("PurrviewKittyTmuxActivity"))
  vim.api.nvim_create_autocmd("VimResized", { group = theme_group, callback = activity })
  -- Font size changes (and a terminal reporting its real pixel size after
  -- startup) arrive as resizes: re-measure the cell and, when it changed,
  -- re-raster through on_change.
  local function rerender_for_cell()
    vim.schedule(function()
      for host, entry in pairs(hosts) do
        if not host.disposed and host.image_mode == "kitty" then
          M.invalidate(host)
          if entry.on_change then
            pcall(entry.on_change, "kitty")
          end
        end
      end
    end)
  end
  vim.api.nvim_create_autocmd("VimResized", {
    group = theme_group,
    callback = function()
      local any = false
      for host in pairs(hosts) do
        any = any or (not host.disposed and host.image_mode == "kitty")
      end
      if not any then
        return
      end
      local first
      for host in pairs(hosts) do
        first = first or host
      end
      if detect.remeasure(first and first.config) then
        rerender_for_cell()
      end
    end,
  })
  -- tmux reported a different cell size (new client, font change measured
  -- only by tmux): detect already re-measured, re-size and re-raster.
  detect.on_cell_change(rerender_for_cell)
end

--- opts = { on_change = fn(mode), refresh = fn() }
function M.attach(host, opts)
  opts = opts or {}
  host.image_mode = effective(host.config)
  local entry = { refresh = opts.refresh, on_change = opts.on_change }
  entry.unsubscribe = detect.on_change(function()
    if host.disposed then
      return
    end
    local mode = effective(host.config)
    if mode == host.image_mode then
      return
    end
    host.image_mode = mode
    if mode ~= "kitty" then
      M.release(host)
    end
    if opts.on_change then
      opts.on_change(mode)
    end
  end)
  hosts[host] = entry
  install_theme_refresh()
  return host.image_mode
end

--- Drop the terminal images a host owns.
function M.release(host)
  painter().destroy(host)
end

function M.invalidate(host)
  painter().invalidate(host)
end

function M.detach(host)
  local entry = hosts[host]
  if entry and entry.unsubscribe then
    entry.unsubscribe()
  end
  hosts[host] = nil
  M.release(host)
end

function M.enabled(host)
  return host ~= nil and host.image_mode == "kitty"
end

return M
