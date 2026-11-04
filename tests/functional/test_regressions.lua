-- Regression cases from the code review: each names the failure it guards.
local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child({ lines = 30 })
local T = MiniTest.new_set({ hooks = H.hooks(child) })

local function setup(opts)
  child.lua(
    "require('purrview').setup(...)",
    { vim.tbl_deep_extend("force", { kitty = { cell_px = { 10, 20 } } }, opts or {}) }
  )
  child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", { H.code_lines(300) })
end

local function info()
  return child.lua_get("require('purrview').info(0)")
end

T["a winbar does not add a hidden strip row"] = function()
  setup({ renderer = "braille" })
  child.wo.winbar = "WB"
  child.lua("require('purrview').open(0)")
  local h = child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    return { win = vim.api.nvim_win_get_height(mm.win), lines = vim.api.nvim_buf_line_count(mm.buf) }
  end)()]])
  eq(h.lines, h.win)
end

T["a source returning fresh tables does not re-send on cursor moves"] = function()
  setup({ renderer = "kitty", debounce_ms = 1, code_debounce_ms = 20 })
  child.lua([[
    local s = { left_buf = vim.api.nvim_get_current_buf(), left_win = vim.api.nvim_get_current_win(),
      overview_marks = function() return { { line = 3, kind = 'add' } } end }
    _G.T.mm = require('purrview').attach({
      target = function() return s.left_win end,
      placement = require('purrview.placement').float({}),
      source = require('purrview.sources.diffbandit').session_side(s, 'left'),
    })
    for _ = 1, 4 do vim.cmd('normal! 5j'); _G.T.mm:render(); vim.wait(60) end
  ]])
  eq(child.lua_get("_G.T.mm:info().transmits"), 1)
  eq(child.lua_get("_G.T.mm:info().code_builds"), 1)
end

T["a colorscheme change repaints once"] = function()
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  child.cmd("colorscheme habamax")
  H.wait_for(child, "require('purrview').info(0).transmits >= 2")
  -- Long enough for a second (duplicate) repaint to show up if there is one.
  child.lua("vim.wait(150)")
  eq(info().transmits, 2)
  eq(info().code_builds, 2)
end

T["the too-tall fallback keeps its cell content cached"] = function()
  child.o.lines = 400
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  child.lua([[
    _G.T.before = require('purrview.render.cells').total_builds
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    for _ = 1, 4 do mm:render() end
  ]])
  eq(info().painted_tier, "braille")
  eq(child.lua_get("require('purrview.render.cells').total_builds - _G.T.before"), 0)
end

T["hex highlight overrides reach the image palette"] = function()
  setup({ highlights = { PurrviewAdd = { fg = "#ff0000" }, PurrviewDiagError = { fg = "#00ff00" } } })
  local p = child.lua_get("require('purrview.highlights').palette()")
  eq(p.add, 0xFF0000)
  eq(p.diagnostics[1], 0x00FF00)
end

T["CRLF files are not all changed"] = function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local fh = io.open(dir .. "/a.txt", "wb")
  fh:write("one\r\ntwo\r\nthree\r\n")
  fh:close()
  for _, args in ipairs({ { "init", "-q" }, { "config", "core.autocrlf", "false" }, { "add", "a.txt" } }) do
    vim.system(vim.list_extend({ "git", "-C", dir }, args)):wait()
  end
  child.lua("require('purrview').setup({ renderer = 'blocks' })")
  child.cmd("edit " .. dir .. "/a.txt")
  eq(child.bo.fileformat, "dos")
  child.lua("require('purrview').open(0)")
  child.lua([[vim.wait(1000, function()
    local i = require('purrview.editor').get(vim.api.nvim_get_current_win()).source._index()
    return i and i.loaded
  end)]])
  eq(child.lua_get("#require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks"), 0)
end

T["bad option values fail at setup"] = function()
  eq(child.lua_get("pcall(require('purrview').setup, { emphasis = { code_alpha = 'x' } })"), false)
  eq(child.lua_get("pcall(require('purrview').setup, { diagnostics = { min_severity = 'bogus' } })"), false)
  eq(child.lua_get("pcall(require('purrview').setup, { width = { braille = '8' } })"), false)
  eq(child.lua_get("pcall(require('purrview').setup, { kitty = { cell_px = { 10 } } })"), false)
  eq(child.lua_get("pcall(require('purrview').setup, { integrations = { diffbandit = { enabled = 'yes' } } })"), false)
  eq(child.lua_get("pcall(require('purrview').setup, { diagnostics = { min_severity = 'error' } })"), true)
end

T["exclude_buftypes is the whole list"] = function()
  setup({ editor = { exclude_buftypes = {} } })
  child.cmd("enew | setlocal buftype=nofile")
  eq(child.lua_get("require('purrview').open(0) ~= nil"), true)
end

T["a replaced diffbandit session gets a fresh minimap"] = function()
  child.lua([[
    local function session(line)
      return { left_buf = vim.api.nvim_get_current_buf(), left_win = vim.api.nvim_get_current_win(),
        overview_marks = function() return { { line = line, kind = 'add' } } end }
    end
    package.loaded['diffbandit.state'] = { sessions = { [vim.api.nvim_get_current_tabpage()] = session(1) }, panels = {} }
    _G.T.session = session
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', 'b', 'c' })
    require('purrview').setup({ renderer = 'blocks' })
    require('purrview').open(0)
    require('diffbandit.state').sessions[vim.api.nvim_get_current_tabpage()] = _G.T.session(3)
    vim.cmd('doautocmd BufWinEnter')
  ]])
  H.wait_for(
    child,
    "(function() local mm = require('purrview.editor').get(vim.api.nvim_get_current_win()); return mm and mm:state().marks[1].line == 3 end)()"
  )
  eq(child.lua_get([[require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks[1].line]]), 3)
end

T["quitting deletes placed images"] = function()
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  local id = info().image_id
  child.lua("vim.api.nvim_exec_autocmds('VimLeavePre', {})")
  eq(
    child.lua_get(
      "(function(p) local n = 0; for _, d in ipairs(_G.T.sent) do if d:find(p, 1, true) then n = n + 1 end end; return n end)(...)",
      { "a=d,d=I,i=" .. id }
    ),
    1
  )
end

return T
