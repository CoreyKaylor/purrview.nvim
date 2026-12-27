-- Cooperation with WinScrolled-driven smooth-scrolling plugins (snacks.scroll,
-- mini.animate), adapted from diffbandit.nvim's util/smooth_scroll.lua.
--
-- Strip scratch buffers opt out permanently so they stay locked at topline = 1.
-- Programmatic jumps and drags on a target window briefly guard its buffer so
-- smooth-scrolling plugins do not rewind the jump, then restore the buffer's
-- flags and prime snacks.scroll at the new viewport.
local M = {}

--- Permanently opt a minimap strip buffer out of smooth-scrolling plugins.
function M.disable_chrome(buf)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.b[buf].snacks_scroll = false
    vim.b[buf].minianimate_disable = true
  end
end

local function prime_snacks(win)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return
  end
  local snacks_scroll = package.loaded["snacks.scroll"]
  if type(snacks_scroll) == "table" and snacks_scroll.enabled and type(snacks_scroll.check) == "function" then
    pcall(snacks_scroll.check, win)
  end
end

local active_guards = {}

--- Run `fn()` while guarding `win`'s buffer from smooth-scroll interception.
function M.guard_win(win, fn)
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return fn()
  end
  local buf = vim.api.nvim_win_get_buf(win)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return fn()
  end
  local entry = active_guards[buf]
  if not entry then
    entry = {
      prev_snacks = vim.b[buf].snacks_scroll,
      prev_mini = vim.b[buf].minianimate_disable,
      gen = 0,
    }
    active_guards[buf] = entry
  end
  entry.gen = entry.gen + 1
  local gen = entry.gen
  vim.b[buf].snacks_scroll = false
  vim.b[buf].minianimate_disable = true
  local ok, result = pcall(fn)
  vim.schedule(function()
    local cur = active_guards[buf]
    if not cur or cur.gen ~= gen then
      return
    end
    active_guards[buf] = nil
    if vim.api.nvim_buf_is_valid(buf) then
      vim.b[buf].snacks_scroll = cur.prev_snacks
      vim.b[buf].minianimate_disable = cur.prev_mini
    end
    prime_snacks(win)
  end)
  if not ok then
    error(result, 0)
  end
  return result
end

return M
