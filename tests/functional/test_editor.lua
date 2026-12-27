local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child()
local T = MiniTest.new_set({ hooks = H.hooks(child) })

local function setup(opts)
  child.lua("require('purrview').setup(...)", { opts or {} })
  child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", { H.code_lines(200) })
end

local function open()
  return child.lua_get("(function() local mm = require('purrview').open(0); return mm and mm.id end)()")
end

T["opens a float on the right edge of the window"] = function()
  setup({ renderer = "braille" })
  eq(open() ~= vim.NIL, true)
  local info = child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    local cfg = vim.api.nvim_win_get_config(mm.win)
    return { relative = cfg.relative, col = cfg.col, width = cfg.width, height = cfg.height,
      focusable = cfg.focusable, lines = vim.api.nvim_buf_line_count(mm.buf),
      win_width = vim.api.nvim_win_get_width(0), win_height = vim.api.nvim_win_get_height(0) }
  end)()]])
  eq(info.relative, "editor")
  eq(info.width, 10)
  eq(info.col, info.win_width - 10)
  eq(info.height, info.win_height)
  eq(info.focusable, false)
  eq(info.lines, info.win_height)
end

T["open twice reuses the minimap; toggle closes it"] = function()
  setup()
  local a = open()
  local b = open()
  eq(a, b)
  child.lua("require('purrview').toggle(0)")
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()) == nil"), true)
  eq(
    child.lua_get(
      "#vim.tbl_filter(function(w) return vim.api.nvim_win_get_config(w).relative ~= '' end, vim.api.nvim_list_wins())"
    ),
    0
  )
end

T[":Purrview command"] = function()
  setup()
  child.cmd("Purrview open")
  eq(child.lua_get("#require('purrview.editor').list()"), 1)
  child.cmd("Purrview close")
  eq(child.lua_get("#require('purrview.editor').list()"), 0)
end

T["skips excluded filetypes, buftypes and narrow windows"] = function()
  setup()
  child.cmd("help help")
  eq(open(), vim.NIL)
  child.cmd("close")
  child.cmd("enew | setlocal buftype=nofile")
  eq(open(), vim.NIL)
  child.cmd("enew!")
  child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, {'x'})")
  child.cmd("vsplit | vertical resize 30")
  local id = open()
  -- Eligible, but too narrow to place: the minimap exists with no window.
  eq(id ~= vim.NIL, true)
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()).win == nil"), true)
end

T["closing the window closes its minimap"] = function()
  setup()
  child.cmd("vsplit")
  open()
  eq(child.lua_get("#require('purrview.editor').list()"), 1)
  child.cmd("close")
  H.wait_for(child, "#require('purrview.editor').list() == 0")
  eq(child.lua_get("#require('purrview.editor').list()"), 0)
end

T["follows buffer switches in its window"] = function()
  setup()
  open()
  child.cmd("enew")
  child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, {'a', 'b'})")
  H.wait_for(
    child,
    "require('purrview.editor').get(vim.api.nvim_get_current_win()).source.bufnr == vim.api.nvim_get_current_buf()"
  )
  eq(
    child.lua_get(
      [[require('purrview.editor').get(vim.api.nvim_get_current_win()).source.bufnr == vim.api.nvim_get_current_buf()]]
    ),
    true
  )
  -- Switching to an excluded buffer closes it.
  child.cmd("setlocal filetype=help")
  child.cmd("doautocmd BufWinEnter")
  H.wait_for(child, "#require('purrview.editor').list() == 0")
  eq(child.lua_get("#require('purrview.editor').list()"), 0)
end

T["auto opens for eligible windows"] = function()
  child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, {'a'})")
  setup({ editor = { auto = true } })
  H.wait_for(child, "#require('purrview.editor').list() == 1")
  eq(child.lua_get("#require('purrview.editor').list()"), 1)
  child.cmd("vsplit")
  H.wait_for(child, "#require('purrview.editor').list() == 2")
  eq(child.lua_get("#require('purrview.editor').list()"), 2)
end

T["mouse"] = MiniTest.new_set()

T["mouse"]["a click jumps the target to the clicked row"] = function()
  setup({ renderer = "blocks" })
  open()
  child.lua([[
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    require('purrview.mouse').on_enter(mm.win, true, mm:state().height)
  ]])
  eq(child.lua_get("vim.api.nvim_win_get_cursor(0)[1] > 190"), true)
end

T["mouse"]["keyboard entry bounces focus back to the target"] = function()
  setup()
  open()
  child.lua([[
    _G.T.target = vim.api.nvim_get_current_win()
    local mm = require('purrview.editor').get(_G.T.target)
    vim.api.nvim_set_current_win(mm.win)
    vim.wait(2000, function() return vim.api.nvim_get_current_win() == _G.T.target end, 10)
  ]])
  eq(child.lua_get("vim.api.nvim_get_current_win() == _G.T.target"), true)
end

T["mouse"]["wheel over the strip scrolls the target"] = function()
  setup()
  open()
  child.lua([[
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    require('purrview.mouse').on_wheel(mm.win, 1)
  ]])
  eq(child.lua_get("vim.fn.line('w0')"), 4)
end

T["mouse"]["right-click on the strip toggles compact mode and returns focus"] = function()
  setup({ renderer = "braille" })
  open()
  child.lua([[
    _G.T.target = vim.api.nvim_get_current_win()
    local mm = require('purrview.editor').get(_G.T.target)
    require('purrview.mouse').on_right_click(mm.win)
  ]])
  eq(child.lua_get("require('purrview').is_compact()"), true)
  eq(child.lua_get("require('purrview').info(0).width"), 2)
  eq(child.lua_get("vim.api.nvim_get_current_win() == _G.T.target"), true)
end

T["compact"] = MiniTest.new_set()

T["compact"]["toggles wide minimap to tight scrollbar across tiers"] = function()
  setup({ renderer = "braille" })
  open()
  eq(child.lua_get("require('purrview').info(0).width"), 10)
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().geometry.code"), true)
  child.cmd("Purrview compact")
  eq(child.lua_get("require('purrview').is_compact()"), true)
  eq(child.lua_get("require('purrview').info(0).width"), 2)
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().geometry.code"), false)
  eq(
    child.lua_get("vim.api.nvim_win_get_width(require('purrview.editor').get(vim.api.nvim_get_current_win()).win)"),
    2
  )
  child.cmd("Purrview compact off")
  eq(child.lua_get("require('purrview').is_compact()"), false)
  eq(child.lua_get("require('purrview').info(0).width"), 10)
end

T["compact"]["gzm keymap toggles globally and respects keymaps.compact = false"] = function()
  setup({ renderer = "blocks" })
  open()
  eq(child.lua_get("require('purrview').info(0).width"), 2)
  child.type_keys("gzm")
  eq(child.lua_get("require('purrview').is_compact()"), true)
  eq(child.lua_get("require('purrview').info(0).width"), 1)
  child.lua("require('purrview').setup({ renderer = 'blocks', keymaps = { compact = false } })")
  eq(child.lua_get("vim.fn.maparg('gzm', 'n')"), "")
end

T["strip disables spellcheck and smooth-scroll chrome flags"] = function()
  child.o.spell = true
  setup({ renderer = "blocks" })
  open()
  local opts = child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    return {
      spell = vim.wo[mm.win].spell,
      list = vim.wo[mm.win].list,
      foldenable = vim.wo[mm.win].foldenable,
      snacks = vim.b[mm.buf].snacks_scroll,
      mini = vim.b[mm.buf].minianimate_disable,
    }
  end)()]])
  eq(opts, { spell = false, list = false, foldenable = false, snacks = false, mini = true })
end

return T
