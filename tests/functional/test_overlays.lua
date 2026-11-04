-- Search matches and the visual selection, end to end in every tier.
local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child({ lines = 30, columns = 100 })
local T = MiniTest.new_set({ hooks = H.hooks(child) })

-- 300 lines; "needle" on every 50th. With a 28-row strip and no minimum
-- reduction in blocks, the matches fall on distinct rows.
local function setup(opts)
  child.lua("require('purrview').setup(...)", {
    vim.tbl_deep_extend("force", { kitty = { cell_px = { 10, 20 } }, debounce_ms = 1 }, opts or {}),
  })
  child.lua([[
    local l = {}
    for i = 1, 300 do l[i] = (i % 50 == 0) and ('needle ' .. i) or ('line ' .. i) end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, l)
    vim.o.hlsearch = true
    vim.o.ignorecase = false
  ]])
  child.lua("require('purrview').open(0)")
end

local MM = "require('purrview.editor').get(vim.api.nvim_get_current_win())"

local function search(pattern)
  child.type_keys("/" .. pattern .. "<CR>")
  H.wait_for(child, MM .. ":state().search_lines[1] ~= nil")
end

-- Strip rows (1-based) whose row background is `group`.
local function rows_with_line_hl(group)
  return child.lua_get([[(function(group)
      local mm = ]] .. MM .. [[
      local rows = {}
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(mm.buf, mm.ns, 0, -1, { details = true })) do
        if m[4].line_hl_group == group then rows[#rows + 1] = m[2] + 1 end
      end
      table.sort(rows)
      return rows
    end)(...)]], { group })
end

-- Strip rows whose content has a `group` highlight in the last cell.
local function rows_with_mark(group)
  return child.lua_get([[(function(group)
      local mm = ]] .. MM .. [[
      local ns = require('purrview.render.cells').content_ns
      local rows = {}
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(mm.buf, ns, 0, -1, { details = true })) do
        if m[4].hl_group == group then rows[#rows + 1] = m[2] + 1 end
      end
      table.sort(rows)
      return rows
    end)(...)]], { group })
end

local function expected_rows(lines)
  return child.lua_get([[(function(lines)
      local s = ]] .. MM .. [[:state()
      local p = require('purrview.model.projection')
      local rows, seen = {}, {}
      for _, l in ipairs(lines) do
        local r = p.row_for_line(l, s.map_lines, s.rows)
        if not seen[r] then seen[r] = true; rows[#rows + 1] = r end
      end
      table.sort(rows)
      return rows
    end)(...)]], { lines })
end

T["search"] = MiniTest.new_set()

T["search"]["blocks: a mark on every match row, gone after :nohlsearch"] = function()
  setup({ renderer = "blocks" })
  search("needle")
  eq(child.lua_get(MM .. ":state().search_lines"), { 50, 100, 150, 200, 250, 300 })
  H.wait_for(
    child,
    "#("
      .. MM
      .. ".buf and vim.api.nvim_buf_get_extmarks("
      .. MM
      .. ".buf, require('purrview.render.cells').content_ns, 0, -1, {}) or {}) > 0"
  )
  eq(rows_with_mark("PurrviewSearch"), expected_rows({ 50, 100, 150, 200, 250, 300 }))
  child.cmd("nohlsearch")
  child.lua(MM .. ":render()")
  eq(rows_with_mark("PurrviewSearch"), {})
end

T["search"]["braille: match rows get the search band"] = function()
  setup({ renderer = "braille" })
  search("needle")
  child.lua(MM .. ":render()")
  local rows = rows_with_line_hl("PurrviewSearchRow")
  -- The cursor row (on the first match after the search) shows the cursor
  -- band instead; every other match row shows the search band.
  local cursor_row = child.lua_get(MM .. ":state().overlays.cursor_row")
  local want = vim.tbl_filter(function(r)
    return r ~= cursor_row
  end, expected_rows({ 50, 100, 150, 200, 250, 300 }))
  eq(rows, want)
end

T["search"]["kitty: a new search re-sends once, scrolling does not"] = function()
  setup({ renderer = "kitty" })
  local before = child.lua_get(MM .. ":info().transmits")
  search("needle")
  child.lua(MM .. ":render()")
  eq(child.lua_get(MM .. ":info().transmits"), before + 1)
  child.type_keys("n")
  child.lua(MM .. ":render()")
  eq(child.lua_get(MM .. ":info().transmits"), before + 1)
  child.cmd("nohlsearch")
  child.lua(MM .. ":render()")
  eq(child.lua_get(MM .. ":info().transmits"), before + 2)
end

T["search"]["search = false ignores matches"] = function()
  setup({ renderer = "blocks", search = false })
  child.type_keys("/needle<CR>")
  child.lua(MM .. ":render()")
  eq(child.lua_get(MM .. ":state().search_lines"), {})
  eq(rows_with_mark("PurrviewSearch"), {})
end

T["selection"] = MiniTest.new_set()

T["selection"]["visual mode paints the selected rows, leaving clears them"] = function()
  setup({ renderer = "blocks" })
  child.type_keys("100G", "V", "60j")
  child.lua(MM .. ":render()")
  eq(child.lua_get("vim.fn.mode()"), "V")
  local sel = child.lua_get(MM .. ":state().overlays.selection")
  local cursor_row = child.lua_get(MM .. ":state().overlays.cursor_row")
  local want = {}
  for r = sel.first, sel.last do
    if r ~= cursor_row then
      want[#want + 1] = r
    end
  end
  eq(#want >= 4, true)
  eq(rows_with_line_hl("PurrviewSelection"), want)
  child.type_keys("<Esc>")
  child.lua(MM .. ":render()")
  eq(rows_with_line_hl("PurrviewSelection"), {})
end

T["selection"]["selecting upwards covers the same rows"] = function()
  setup({ renderer = "blocks" })
  child.type_keys("160G", "V", "60k")
  child.lua(MM .. ":render()")
  local sel = child.lua_get(MM .. ":state().overlays.selection")
  eq(sel, { first = expected_rows({ 100 })[1], last = expected_rows({ 160 })[1] })
end

T["selection"]["kitty: a selection swaps row highlights without re-sending"] = function()
  setup({ renderer = "kitty" })
  local before = child.lua_get(MM .. ":info().transmits")
  child.type_keys("100G", "v", "60j")
  child.lua(MM .. ":render()")
  local id = child.lua_get(MM .. ":image_state().id")
  local rows = rows_with_line_hl("PurrviewKittyImage" .. id .. "Selection")
  eq(#rows >= 4, true)
  eq(child.lua_get(MM .. ":info().transmits"), before)
  -- The selection group keeps the image id as fg (placeholders stay ours).
  eq(child.lua_get("vim.api.nvim_get_hl(0, { name = 'PurrviewKittyImage" .. id .. "Selection' }).fg"), id)
end

T["selection"]["selection = false ignores visual mode"] = function()
  setup({ renderer = "blocks", selection = false })
  child.type_keys("100G", "V", "60j")
  child.lua(MM .. ":render()")
  eq(child.lua_get(MM .. ":state().selection"), vim.NIL)
  eq(rows_with_line_hl("PurrviewSelection"), {})
end

T["selection"]["only the target window's selection counts"] = function()
  setup({ renderer = "blocks" })
  child.cmd("vsplit")
  child.type_keys("100G", "V", "60j")
  -- The minimap belongs to the other (right) window.
  local other = child.lua_get("vim.fn.win_getid(vim.fn.winnr('l'))")
  child.lua("require('purrview.editor').get(...):render()", { other })
  eq(child.lua_get("require('purrview.editor').get(...):state().selection", { other }), vim.NIL)
end

T["screenshot: braille with search and selection"] = function()
  setup({ renderer = "braille" })
  child.cmd("colorscheme default")
  search("needle")
  child.type_keys("120G", "V", "40j")
  child.lua(MM .. ":render()")
  MiniTest.expect.reference_screenshot(H.strip_screenshot(child))
end

return T
