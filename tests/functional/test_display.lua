-- Display-row projection: wrapped lines, closed folds, extmark virtual lines,
-- smoothscroll, fold-opening click jumps, and floating split-move tracking.
local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child({ lines = 20, columns = 80 })
local T = MiniTest.new_set({ hooks = H.hooks(child) })

T["wrapped lines"] = MiniTest.new_set()

T["wrapped lines"]["cursor moves across wrapped rows of the same buffer line"] = function()
  child.lua([[
    vim.wo.wrap = true
    vim.wo.number = false
    vim.wo.signcolumn = 'no'
    -- 5 lines where line 2 wraps across 10 screen rows on an 80-col window.
    local lines = {
      'line 1',
      string.rep('abcdefghij', 80),
      'line 3',
      'line 4',
      'line 5',
    }
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    require('purrview').setup({ renderer = 'blocks', compact = true, debounce_ms = 1 })
    require('purrview').open(0)
  ]])
  local total = child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().line_count")
  eq(total, 14)

  -- Move cursor across wrapped rows of buffer line 2.
  local rows = {}
  for _, col in ipairs({ 0, 160, 400, 750 }) do
    child.lua("vim.api.nvim_win_set_cursor(0, { 2, ... })", { col })
    rows[#rows + 1] = child.lua_get([[
      (function()
        local s = require('purrview.editor').get(vim.api.nvim_get_current_win()):state()
        return { drow = s.cursor_line, strip_row = s.overlays.cursor_row }
      end)()
    ]])
  end
  -- Every column jump onto a later wrapped row advances both display row and strip row.
  eq(rows[1].drow < rows[2].drow, true)
  eq(rows[2].drow < rows[3].drow, true)
  eq(rows[3].drow < rows[4].drow, true)
  eq(rows[1].strip_row < rows[4].strip_row, true)
end

T["wrapped lines"]["smoothscroll advances viewport band inside a wrapped line"] = function()
  child.lua([[
    vim.wo.wrap = true
    vim.wo.smoothscroll = true
    vim.wo.number = false
    vim.wo.signcolumn = 'no'
    -- Single very long line spanning 30 wrapped screen rows.
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { string.rep('0123456789', 240) })
    require('purrview').setup({ renderer = 'blocks', compact = true })
    require('purrview').open(0)
  ]])
  local vp1 = child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().viewport")
  eq(vp1.first, 1)
  child.cmd("normal! 5\5") -- 5x <C-e>
  local vp2 = child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().viewport")
  eq(vp2.first, 6)
end

T["wrapped lines"]["clicking mid-way down a wrapped line lands on a wrapped sub-row"] = function()
  child.lua([[
    vim.wo.wrap = true
    vim.wo.number = false
    vim.wo.signcolumn = 'no'
    -- 1 line spanning 20 wrapped screen rows (full window height).
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { string.rep('abcdefghij', 160) })
    require('purrview').setup({ renderer = 'blocks', compact = true })
    require('purrview').open(0)
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    mm:jump_to_row(10)
  ]])
  local pos = child.lua_get("vim.api.nvim_win_get_cursor(0)")
  eq(pos[1], 1)
  eq(pos[2] > 500, true)
end

T["folds"] = MiniTest.new_set()

T["folds"]["closed folds collapse display rows, keep marks on fold row, and click opens fold"] = function()
  child.lua([[
    vim.wo.wrap = false
    vim.wo.foldmethod = 'manual'
    vim.wo.foldenable = true
    local lines = {}
    for i = 1, 100 do lines[i] = 'line ' .. i end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.cmd('11,93fold') -- 83 lines collapsed into 1 row -> 18 display rows total
    require('purrview').setup({ renderer = 'blocks', compact = true })
    require('purrview').open(0)
    local ns = vim.api.nvim_create_namespace('diag')
    -- Diagnostic inside the closed fold (line 50) and after it (line 95).
    vim.diagnostic.set(ns, 0, {
      { lnum = 49, col = 0, message = 'in fold', severity = vim.diagnostic.severity.ERROR },
      { lnum = 94, col = 0, message = 'after', severity = vim.diagnostic.severity.WARN },
    })
  ]])
  local state = child.lua_get([[
    (function()
      local s = require('purrview.editor').get(vim.api.nvim_get_current_win()):state()
      return {
        display_rows = s.line_count,
        raw_lines = s.raw_line_count,
        diags = s.diagnostics,
      }
    end)()
  ]])
  eq(state.raw_lines, 100)
  eq(state.display_rows, 18)
  -- Line 50 collapses to display row 11 (the fold row); line 95 shifts to row 13.
  eq(state.diags, { { line = 11, severity = 1 }, { line = 13, severity = 2 } })

  -- Clicking the fold row opens the fold.
  child.lua([[
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    mm:jump_to_row(11)
  ]])
  eq(child.lua_get("vim.fn.foldclosed(11)"), -1)
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().line_count"), 100)
end

T["virtual lines"] = MiniTest.new_set()

T["virtual lines"]["extmark virt_lines expand display height and step smoothly on scroll"] = function()
  child.lua([[
    vim.wo.wrap = false
    local lines = {}
    for i = 1, 30 do lines[i] = 'line ' .. i end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    local ns = vim.api.nvim_create_namespace('vl')
    vim.api.nvim_buf_set_extmark(0, ns, 1, 0, {
      virt_lines = { { { 'v1' } }, { { 'v2' } }, { { 'v3' } }, { { 'v4' } } },
      virt_lines_above = true,
    })
    local dns = vim.api.nvim_create_namespace('diag')
    vim.diagnostic.set(dns, 0, {
      { lnum = 4, col = 0, message = 'err', severity = vim.diagnostic.severity.ERROR },
    })
    require('purrview').setup({ renderer = 'blocks', compact = true })
    require('purrview').open(0)
  ]])
  local s1 = child.lua_get([[
    (function()
      local s = require('purrview.editor').get(vim.api.nvim_get_current_win()):state()
      return { total = s.line_count, vp = s.viewport, diags = s.diagnostics }
    end)()
  ]])
  eq(s1.total, 34)
  eq(s1.vp.first, 1)
  -- Line 5 sits below 4 virtual lines -> display row 9.
  eq(s1.diags, { { line = 9, severity = 1 } })

  -- Scrolling down 1 screen row steps into the virtual lines (topfill = 4 -> row 2).
  child.cmd("normal! \5")
  local vp2 = child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().viewport")
  eq(vp2.first, 2)
  child.cmd("normal! \5")
  local vp3 = child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().viewport")
  eq(vp3.first, 3)
end

T["chunked large wrapped buffer"] = function()
  child.lua([[
    vim.wo.wrap = true
    vim.wo.number = false
    vim.wo.signcolumn = 'no'
    local lines = {}
    for i = 1, 400 do
      lines[i] = (i % 10 == 0) and string.rep('abcdefghij', 24) or ('line ' .. i)
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    require('purrview').setup({ renderer = 'blocks', compact = true })
    require('purrview').open(0)
  ]])
  -- 400 lines with 40 lines wrapping across 3 rows each (+80 extra rows) = 480.
  local info = child.lua_get([[
    (function()
      local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
      local s = mm:state()
      return { total = s.line_count, exact = s.display._data.exact }
    end)()
  ]])
  eq(info.exact, false)
  eq(info.total, 480)
  -- Clicking the bottom strip row lands near line 400.
  child.lua([[
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    mm:jump_to_row(mm:state().height)
  ]])
  eq(child.lua_get("vim.api.nvim_win_get_cursor(0)[1] >= 380"), true)
end

T["float follows pure split moves (<C-w>x)"] = function()
  child.o.columns = 140
  child.lua([[
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', 'b', 'c' })
    require('purrview').setup({ renderer = 'blocks' })
    _G.T.win = vim.api.nvim_get_current_win()
    require('purrview').open(_G.T.win)
    vim.cmd('vsplit')
    vim.cmd('wincmd p')
  ]])
  local before = child.lua_get([[
    (function()
      local mm = require('purrview.editor').get(_G.T.win)
      return vim.api.nvim_win_get_config(mm.win).col
    end)()
  ]])
  child.cmd("wincmd x")
  H.wait_for(
    child,
    [[(function()
      local mm = require('purrview.editor').get(_G.T.win)
      local area = require('purrview.placement').text_area(_G.T.win)
      return vim.api.nvim_win_get_config(mm.win).col == area.col + area.width - mm:width()
    end)()]]
  )
  local after = child.lua_get([[
    (function()
      local mm = require('purrview.editor').get(_G.T.win)
      local area = require('purrview.placement').text_area(_G.T.win)
      return {
        col = vim.api.nvim_win_get_config(mm.win).col,
        want = area.col + area.width - mm:width(),
      }
    end)()
  ]])
  eq(after.col, after.want)
  eq(after.col ~= before, true)
end

return T
