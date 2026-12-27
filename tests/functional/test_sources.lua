local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child()
local T = MiniTest.new_set({ hooks = H.hooks(child) })

local function marks()
  return child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    local out = {}
    for _, m in ipairs(mm:state().marks) do out[#out + 1] = m.line .. m.kind:sub(1, 1) end
    return table.concat(out, ",")
  end)()]])
end

local function source_name()
  return child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()).source.hunk_source")
end

T["git index"] = MiniTest.new_set()

T["git index"]["edits show as hunks; staging clears them"] = function()
  local lines = H.code_lines(50)
  local dir = H.git_repo("a.lua", lines)
  child.lua("require('purrview').setup({ renderer = 'blocks', git = { debounce_ms = 10 }, debounce_ms = 1 })")
  child.cmd("edit " .. dir .. "/a.lua")
  child.lua("require('purrview').open(0)")
  child.lua(
    "vim.wait(1000, function() return require('purrview.editor').get(vim.api.nvim_get_current_win()).source._index().loaded end)"
  )
  eq(marks(), "")
  child.lua("vim.api.nvim_buf_set_lines(0, 4, 5, false, { 'changed' })")
  child.lua("vim.api.nvim_buf_set_lines(0, 20, 20, false, { 'added a', 'added b' })")
  child.cmd("doautocmd TextChanged")
  child.lua(
    "vim.wait(500, function() return #require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks > 0 end)"
  )
  eq(marks(), "5c,21a,22a")
  eq(source_name(), "index")
  -- The strip shows the hunk rail in the hunk colour.
  child.lua("require('purrview.editor').get(vim.api.nvim_get_current_win()):render()")
  local groups = child.lua_get([[(function()
    local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
    local seen = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(mm.buf, require('purrview.render.cells').content_ns, 0, -1, { details = true })) do
      seen[m[4].hl_group] = true
    end
    return seen
  end)()]])
  eq(groups.PurrviewChange, true)
  eq(groups.PurrviewAdd, true)
  child.cmd("write")
  vim.system({ "git", "-C", dir, "add", "a.lua" }):wait()
  child.cmd("doautocmd FocusGained")
  child.lua(
    "vim.wait(1000, function() return #require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks == 0 end)"
  )
  eq(marks(), "")
end

T["git index"]["untracked files have no hunks"] = function()
  local dir = H.git_repo("a.lua", { "x" })
  vim.fn.writefile({ "new" }, dir .. "/b.lua")
  child.lua("require('purrview').setup({ renderer = 'blocks' })")
  child.cmd("edit " .. dir .. "/b.lua")
  child.lua("require('purrview').open(0)")
  -- The index read must have finished (and found nothing), not merely be
  -- pending: a broken source would also show no marks.
  child.lua([[vim.wait(1000, function()
    local i = require('purrview.editor').get(vim.api.nvim_get_current_win()).source._index()
    return i and i.loaded
  end)]])
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()).source._index().loaded"), true)
  eq(
    child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()).source._index().index_lines"),
    vim.NIL
  )
  eq(marks(), "")
end

T["external"] = MiniTest.new_set()

T["external"]["gitsigns wins when attached"] = function()
  child.lua([[
    package.loaded.gitsigns = { get_hunks = function() return {
      { type = 'add', added = { start = 2, count = 1 }, removed = { start = 1, count = 0 } },
    } end }
    vim.b.gitsigns_status_dict = { head = 'main' }
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', 'b', 'c' })
    require('purrview').setup({ renderer = 'blocks' })
    require('purrview').open(0)
  ]])
  eq(marks(), "2a")
  eq(source_name(), "gitsigns")
end

-- Real mini.diff (deps/mini.nvim), diffing against the git index of a temp
-- repo: purrview must take its hunks, follow its updates and not start its
-- own index reader.
local function mini_diff_repo(opts)
  local dir = H.git_repo("a.lua", H.code_lines(60))
  child.lua("require('mini.diff').setup({ delay = { text_change = 10 } })")
  child.lua("require('purrview').setup(...)", {
    vim.tbl_deep_extend("force", { renderer = "blocks", debounce_ms = 1 }, opts or {}),
  })
  child.cmd("edit " .. dir .. "/a.lua")
  child.lua("require('purrview').open(0)")
  return dir
end

local MINI_HAS_DATA = "(MiniDiff.get_buf_data(0) or {}).hunks ~= nil"

T["mini.diff"] = MiniTest.new_set()

T["mini.diff"]["hunks come from mini.diff, not purrview's index reader"] = function()
  mini_diff_repo()
  H.wait_for(child, MINI_HAS_DATA)
  child.lua("vim.api.nvim_buf_set_lines(0, 4, 5, false, { 'changed' })")
  child.lua("vim.api.nvim_buf_set_lines(0, 20, 20, false, { 'added a', 'added b' })")
  H.wait_for(child, "#require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks == 3")
  eq(marks(), "5c,21a,22a")
  eq(source_name(), "mini_diff")
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()).source._index() == nil"), true)
end

T["mini.diff"]["its update event repaints the strip"] = function()
  mini_diff_repo()
  H.wait_for(child, MINI_HAS_DATA)
  child.lua("_G.T.paints = require('purrview').info(0).paints")
  -- nvim_buf_set_lines fires no TextChanged here: mini.diff (attached to
  -- the buffer) sees the edit, and its MiniDiffUpdated must be what
  -- triggers purrview's repaint.
  child.lua("vim.api.nvim_buf_set_lines(0, 0, 1, false, { 'first line changed' })")
  H.wait_for(child, "#(MiniDiff.get_buf_data(0).hunks or {}) > 0")
  H.wait_for(child, "require('purrview').info(0).paints > _G.T.paints")
  eq(child.lua_get("require('purrview').info(0).paints > _G.T.paints"), true)
  -- The repaint drew the hunk: the current-hunk rail on the first row.
  eq(
    child.lua_get([[(function()
      local mm = require('purrview.editor').get(vim.api.nvim_get_current_win())
      return vim.api.nvim_buf_get_lines(mm.buf, 0, 1, false)[1]:sub(1, 3)
    end)()]]),
    "█"
  )
end

T["mini.diff"]["staging the file clears the hunks"] = function()
  local dir = mini_diff_repo()
  H.wait_for(child, MINI_HAS_DATA)
  child.lua("vim.api.nvim_buf_set_lines(0, 9, 10, false, { 'changed' })")
  H.wait_for(child, "#require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks > 0")
  eq(marks(), "10c")
  child.cmd("write")
  vim.system({ "git", "-C", dir, "add", "a.lua" }):wait()
  -- mini.diff watches the index; give it time to re-read and re-diff.
  H.wait_for(child, "#require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks == 0", 5000)
  eq(marks(), "")
end

T["mini.diff"]["git.source = 'index' ignores an attached mini.diff"] = function()
  mini_diff_repo({ git = { source = "index", debounce_ms = 10 } })
  H.wait_for(child, MINI_HAS_DATA)
  child.lua("vim.api.nvim_buf_set_lines(0, 4, 5, false, { 'changed' })")
  child.lua("vim.api.nvim_exec_autocmds('TextChanged', { buffer = 0, modeline = false })")
  H.wait_for(child, "#require('purrview.editor').get(vim.api.nvim_get_current_win()):state().marks > 0")
  eq(source_name(), "index")
  eq(marks(), "5c")
end

T["mini.diff"]["git.source = false shows no hunks"] = function()
  mini_diff_repo({ git = { source = false } })
  H.wait_for(child, MINI_HAS_DATA)
  child.lua("vim.api.nvim_buf_set_lines(0, 4, 5, false, { 'changed' })")
  H.wait_for(child, "#(MiniDiff.get_buf_data(0).hunks or {}) > 0")
  eq(marks(), "")
end

T["diagnostics"] = function()
  child.lua([[
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', 'b', 'c', 'd' })
    require('purrview').setup({ renderer = 'blocks', debounce_ms = 1 })
    require('purrview').open(0)
    local ns = vim.api.nvim_create_namespace('test')
    vim.diagnostic.set(ns, 0, {
      { lnum = 1, col = 0, message = 'e', severity = vim.diagnostic.severity.ERROR },
      { lnum = 2, col = 0, message = 'h', severity = vim.diagnostic.severity.HINT },
    })
  ]])
  local d = child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()):state().diagnostics")
  eq(d, { { line = 2, severity = 1 } })
end

T["diffbandit"] = MiniTest.new_set()

local FAKE = [[
  local left = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(left, 0, -1, false, { 'a', 'b', 'c', 'd' })
  local session = {
    left_buf = left, left_win = vim.api.nvim_get_current_win(),
    overview_marks = function(self, side) return { { line = 2, kind = 'delete', current = true } } end,
  }
  package.loaded['diffbandit.state'] = {
    sessions = { [vim.api.nvim_get_current_tabpage()] = session }, panels = {},
  }
]]

T["diffbandit"]["enabled = false leaves diffbandit tabs alone"] = function()
  child.lua(FAKE)
  child.lua("require('purrview').setup({ renderer = 'blocks', integrations = { diffbandit = { enabled = false } } })")
  eq(child.lua_get("require('purrview').open(0) == nil"), true)
end

T["diffbandit"]["panels are left alone"] = function()
  child.lua(FAKE)
  child.lua([[
    local st = require('diffbandit.state')
    st.panels[vim.api.nvim_get_current_tabpage()] = st.sessions[vim.api.nvim_get_current_tabpage()]
    st.sessions[vim.api.nvim_get_current_tabpage()] = nil
    require('purrview').setup({ renderer = 'blocks' })
  ]])
  eq(child.lua_get("require('purrview').open(0) == nil"), true)
end

T["diffbandit"]["by default a pane maps the session's hunks"] = function()
  child.lua(FAKE)
  child.lua("require('purrview').setup({ renderer = 'blocks' })")
  child.lua("require('purrview').open(0)")
  eq(child.lua_get("require('purrview.editor').get(vim.api.nvim_get_current_win()).kind"), "session")
  eq(marks(), "2d")
end

T["diffbandit"]["attach() with a managed placement"] = function()
  child.lua(FAKE)
  child.lua([[
    require('purrview').setup({ renderer = 'braille' })
    local placement = require('purrview.placement')
    vim.cmd('botright vsplit | vertical resize 10')
    local side_win = vim.api.nvim_get_current_win()
    local side_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(side_win, side_buf)
    vim.cmd('wincmd p')
    local session = require('diffbandit.state').sessions[vim.api.nvim_get_current_tabpage()]
    _G.T.mm = require('purrview').attach({
      target = function() return session.left_win end,
      placement = placement.managed(function() return side_win end, function() return side_buf end),
      source = require('purrview.sources.diffbandit').session_side(session, 'left'),
    })
    _G.T.side_buf = side_buf
  ]])
  eq(child.lua_get("_G.T.mm.buf == _G.T.side_buf"), true)
  eq(child.lua_get("_G.T.mm:info().painted_tier"), "braille")
  -- 4 lines at one line per dot row: line 2 is on the first strip row.
  eq(child.lua_get("vim.api.nvim_buf_get_lines(_G.T.side_buf, 0, 1, false)[1]:sub(1, 3)"), "█")
end

T["diffbandit"]["lifecycle events auto-attach, refresh, and close both panes"] = function()
  child.lua([[
    local left_win = vim.api.nvim_get_current_win()
    local left_buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, { 'a', 'b', 'c', 'd' })
    vim.cmd('vsplit')
    local right_win = vim.api.nvim_get_current_win()
    local right_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(right_win, right_buf)
    vim.api.nvim_buf_set_lines(right_buf, 0, -1, false, { 'a', 'B', 'c', 'd' })
    local mark_line = 2
    local session = {
      kind = 'diff',
      tabpage = vim.api.nvim_get_current_tabpage(),
      left_buf = left_buf,
      left_win = left_win,
      right_buf = right_buf,
      right_win = right_win,
      overview_marks = function(_, side)
        return { { line = mark_line, kind = side == 'left' and 'delete' or 'add', current = true } }
      end,
    }
    _G.T.set_mark_line = function(n) mark_line = n end
    _G.T.session = session
    package.loaded['diffbandit.state'] = {
      sessions = { [session.tabpage] = session },
      panels = {},
    }
    -- editor.auto is false by default; diffbandit panes must still attach.
    require('purrview').setup({ renderer = 'blocks', editor = { auto = false } })
    vim.api.nvim_exec_autocmds('User', { pattern = 'DiffBanditSessionOpen', data = { tabpage = session.tabpage } })
  ]])
  H.wait_for(child, "#require('purrview.editor').list() == 2")
  eq(child.lua_get("#require('purrview.editor').list()"), 2)
  eq(child.lua_get("require('purrview.integrations.diffbandit').replaces_overview()"), true)
  -- File switch refreshes both panes.
  child.lua([[
    _G.T.set_mark_line(4)
    vim.api.nvim_exec_autocmds('User', { pattern = 'DiffBanditFileChanged', data = { tabpage = _G.T.session.tabpage } })
  ]])
  H.wait_for(
    child,
    "require('purrview.editor').get(_G.T.session.left_win):state().marks[1].line == 4"
  )
  eq(child.lua_get("require('purrview.editor').get(_G.T.session.left_win):state().marks[1].line"), 4)
  -- Session close tears down both minimaps.
  child.lua([[
    vim.api.nvim_exec_autocmds('User', { pattern = 'DiffBanditSessionClose', data = { tabpage = _G.T.session.tabpage } })
  ]])
  H.wait_for(child, "#require('purrview.editor').list() == 0")
  eq(child.lua_get("#require('purrview.editor').list()"), 0)
end

T["diffbandit"]["skips folder and merge sessions"] = function()
  child.lua(FAKE)
  child.lua([[
    local st = require('diffbandit.state')
    local tab = vim.api.nvim_get_current_tabpage()
    st.sessions[tab].kind = 'folder'
    require('purrview').setup({ renderer = 'blocks' })
  ]])
  eq(child.lua_get("require('purrview').open(0) == nil"), true)
  child.lua([[
    require('diffbandit.state').sessions[vim.api.nvim_get_current_tabpage()].kind = 'merge'
  ]])
  eq(child.lua_get("require('purrview').open(0) == nil"), true)
end

return T
