-- Reference screenshots of the cell tiers (text + highlight attributes).
-- Regenerate by deleting tests/screenshots/<name> and re-running.
local H = dofile("tests/helpers.lua")

local child = H.new_child({ lines = 24, columns = 80 })
local T = MiniTest.new_set({ hooks = H.hooks(child) })

local function scene(renderer)
  child.lua("require('purrview').setup(...)", { { renderer = renderer, git = { source = "mini_diff" } } })
  child.lua([[
    vim.cmd('colorscheme default')
    vim.o.background = 'dark'
    _G.MiniDiff = { get_buf_data = function() return { hunks = {
      { type = 'add', buf_start = 10, buf_count = 6 },
      { type = 'change', buf_start = 60, buf_count = 3 },
      { type = 'delete', buf_start = 120, buf_count = 0 },
    } } end }
  ]])
  child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", { H.code_lines(160) })
  child.lua([[
    local ns = vim.api.nvim_create_namespace('shot')
    vim.diagnostic.set(ns, 0, {
      { lnum = 80, col = 0, message = 'boom', severity = vim.diagnostic.severity.ERROR },
      { lnum = 140, col = 0, message = 'hmm', severity = vim.diagnostic.severity.WARN },
    })
    vim.cmd('normal! 61G')
    require('purrview').open(0)
  ]])
end

T["braille"] = function()
  scene("braille")
  MiniTest.expect.reference_screenshot(H.strip_screenshot(child))
end

T["blocks"] = function()
  scene("blocks")
  MiniTest.expect.reference_screenshot(H.strip_screenshot(child))
end

return T
