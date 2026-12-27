local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child()
local T = MiniTest.new_set({ hooks = H.hooks(child) })

local function setup(opts)
  child.lua(
    "require('purrview').setup(...)",
    { vim.tbl_deep_extend("force", { kitty = { cell_px = { 10, 20 } } }, opts or {}) }
  )
  child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", { H.code_lines(300) })
  child.bo.filetype = "lua"
end

local function info()
  return child.lua_get("require('purrview').info(0)")
end

local function count_sent(pattern)
  return child.lua_get(
    [[(function(p) local n = 0; for _, d in ipairs(_G.T.sent) do for _ in d:gmatch(p) do n = n + 1 end end; return n end)(...)]],
    { pattern }
  )
end

-- A terminal UI for detect.resolve (the child is headless).
local TTY_ENV =
  [[require('purrview.kitty.detect')._set_env({ has_ui_send = true, has_tty_ui = true, termguicolors = true, tmux = false })]]

local function term_response(seq)
  child.lua("vim.api.nvim_exec_autocmds('TermResponse', { data = { sequence = ... } })", { seq })
end

T["kitty"] = MiniTest.new_set()

T["kitty"]["forced kitty transmits once and lays placeholder rows"] = function()
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  local i = info()
  eq(i.tier, "kitty")
  eq(i.width, 12)
  eq(i.transmits, 1)
  eq(count_sent("\27_Ga=T,U=1,f=32"), 1)
  local first = child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    return vim.api.nvim_buf_get_lines(mm.buf, 0, 1, false)[1] == require('purrview.kitty.protocol').placeholder_run(0, 0, 12)
  end)()]])
  eq(first, true)
end

T["kitty"]["scrolling and cursor moves do not re-send"] = function()
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  child.type_keys("150G")
  child.lua("vim.wait(80)")
  child.type_keys("<C-e><C-e>")
  child.lua("vim.wait(80)")
  local i = info()
  eq(i.transmits, 1)
  eq(i.paints > 1, true)
end

T["kitty"]["refresh re-sends exactly once; close deletes the image"] = function()
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  child.lua("require('purrview').refresh()")
  eq(info().transmits, 2)
  local id = info().image_id
  child.lua("require('purrview').close(0)")
  eq(count_sent("a=d,d=I,i=" .. id), 1)
end

T["kitty"]["an edit re-sends after the code debounce"] = function()
  setup({ renderer = "kitty", code_debounce_ms = 30, debounce_ms = 1 })
  child.lua("require('purrview').open(0)")
  child.type_keys("ggOnew line here<Esc>")
  H.wait_for(child, "require('purrview').info(0).code_builds >= 2 and require('purrview').info(0).transmits >= 2")
  eq(info().transmits >= 2, true)
  eq(info().code_builds, 2)
end

T["kitty"]["highlights keep the image id as fg on every row"] = function()
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  local ok = child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    local id = mm:image_state().id
    local marks = vim.api.nvim_buf_get_extmarks(mm.buf, mm.ns, 0, -1, { details = true })
    if #marks ~= vim.api.nvim_buf_line_count(mm.buf) then return false end
    for _, m in ipairs(marks) do
      local hl = vim.api.nvim_get_hl(0, { name = m[4].line_hl_group, link = false })
      if hl.fg ~= id then return false end
    end
    return true
  end)()]])
  eq(ok, true)
end

T["kitty"]["changing grid size deletes old placement before re-transmitting"] = function()
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  local id = info().image_id
  eq(count_sent("a=d,d=I,i=" .. id), 0)
  child.lua("require('purrview').compact(true)")
  eq(info().width, 2)
  eq(info().compact, true)
  eq(info().transmits, 2)
  eq(count_sent("a=d,d=I,i=" .. id), 1)
end

T["auto"] = MiniTest.new_set()

T["auto"]["starts on braille and flips to kitty when the probe answers"] = function()
  child.lua(TTY_ENV)
  setup()
  child.lua("require('purrview').open(0)")
  eq(info().tier, "braille")
  eq(count_sent("a=q"), 2) -- direct + temp-file queries
  local qid = child.lua_get("require('purrview.kitty.detect').QUERY_ID")
  term_response("\27_Gi=" .. qid .. ";OK\27\\")
  term_response("\27[?62;22c")
  H.wait_for(child, "require('purrview').info(0).transmits >= 1")
  local i = info()
  eq(i.tier, "kitty")
  eq(i.transmits, 1)
end

T["auto"]["no graphics reply before DA1 stays on braille"] = function()
  child.lua(TTY_ENV)
  setup()
  child.lua("require('purrview').open(0)")
  term_response("\27[?62;22c")
  H.wait_for(child, "require('purrview.kitty.detect').status() == 'cells'")
  local i = info()
  eq(i.tier, "braille")
  eq(i.detect[1], "cells")
end

T["auto"]["a late graphics OK after probe timeout still flips to kitty"] = function()
  child.lua(TTY_ENV)
  setup({ kitty = { probe_timeout_ms = 20 } })
  child.lua("require('purrview').open(0)")
  H.wait_for(child, "require('purrview.kitty.detect').status() == 'cells'")
  eq(info().tier, "braille")
  eq(info().detect[2], "probe timed out")
  local qid = child.lua_get("require('purrview.kitty.detect').QUERY_ID")
  term_response("\27_Gi=" .. qid .. ";OK\27\\")
  term_response("\27[?62;22c")
  H.wait_for(child, "require('purrview').info(0).transmits >= 1")
  eq(info().tier, "kitty")
  eq(info().transmits, 1)
end

T["auto"]["a rejected image drops back to braille"] = function()
  child.lua(TTY_ENV)
  setup()
  child.lua("require('purrview').open(0)")
  local qid = child.lua_get("require('purrview.kitty.detect').QUERY_ID")
  term_response("\27_Gi=" .. qid .. ";OK\27\\")
  term_response("\27[?62;22c")
  H.wait_for(child, "require('purrview').info(0).transmits >= 1")
  local id = info().image_id
  term_response("\27_Gi=" .. id .. ";ENOSPC:out of memory\27\\")
  H.wait_for(child, "require('purrview').info(0).painted_tier == 'braille'")
  eq(info().tier, "braille")
  eq(count_sent("a=d,d=I,i=" .. id), 1)
end

T["auto"]["without termguicolors the cell tier is blocks"] = function()
  setup()
  child.o.termguicolors = false
  child.lua("require('purrview').open(0)")
  eq(info().tier, "blocks")
  eq(info().width, 2)
end

T["auto"]["vim.g.purrview_renderer overrides config"] = function()
  setup({ renderer = "kitty" })
  child.g.purrview_renderer = "blocks"
  child.lua("require('purrview').open(0)")
  eq(info().tier, "blocks")
end

T["auto"]["a strip too tall for placeholders falls back to cells"] = function()
  child.o.lines = 400
  setup({ renderer = "kitty" })
  child.lua("require('purrview').open(0)")
  eq(info().painted_tier, "braille")
end

T["cells"] = MiniTest.new_set()

T["cells"]["scrolling only repaints row backgrounds"] = function()
  setup({ renderer = "braille", debounce_ms = 1 })
  child.lua("require('purrview').open(0)")
  child.type_keys("200G")
  child.lua("vim.wait(50)")
  child.type_keys("10k")
  child.lua("vim.wait(50)")
  eq(info().cell_builds, 1)
end

return T
