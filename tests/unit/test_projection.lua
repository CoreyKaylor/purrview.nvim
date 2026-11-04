local H = dofile("tests/helpers.lua")
local projection = require("purrview.model.projection")
local eq = H.eq

local T = MiniTest.new_set()

T["row_for_line maps proportionally and clamps"] = function()
  eq(projection.row_for_line(1, 100, 10), 1)
  eq(projection.row_for_line(10, 100, 10), 1)
  eq(projection.row_for_line(11, 100, 10), 2)
  eq(projection.row_for_line(100, 100, 10), 10)
  eq(projection.row_for_line(500, 100, 10), 10)
end

T["line_for_row is the row's middle line"] = function()
  eq(projection.line_for_row(1, 100, 100, 10), 6)
  eq(projection.line_for_row(10, 100, 100, 10), 96)
  -- A short file at a fixed scale: rows past its end clamp to the last line.
  eq(projection.line_for_row(10, 20, 100, 10), 20)
end

T["min_reduction per tier"] = function()
  eq(projection.min_reduction(3, nil), 3)
  eq(projection.min_reduction(nil, nil), 0)
  eq(projection.min_reduction(nil, { cell = { w = 10, h = 20 }, char_px = 1 }), 10)
  eq(projection.min_reduction(nil, { dots_per_row = 4 }), 4)
end

T["map_lines keeps short files from stretching"] = function()
  eq(projection.map_lines(50, 10, 0), 50)
  eq(projection.map_lines(50, 10, 10), 100)
  eq(projection.map_lines(500, 10, 10), 500)
end

T["project_marks: current wins, then kind priority"] = function()
  local rows = projection.project_marks({
    { line = 1, kind = "add" },
    { line = 2, kind = "change" },
    { line = 11, kind = "change" },
    { line = 12, kind = "delete", current = true },
  }, 100, 10)
  eq(rows[1], { kind = "change", current = false })
  eq(rows[2], { kind = "delete", current = true })
end

T["row_overlays"] = function()
  local ov = projection.row_overlays({
    line_count = 100,
    height = 10,
    viewport = { first = 21, last = 40 },
    selection = { first = 60, last = 55 },
    cursor_line = 95,
    search_lines = { 5, 7 },
    diagnostics = { { line = 33, severity = 2 }, { line = 31, severity = 1 } },
  })
  eq(ov.band, { first = 3, last = 4 })
  eq(ov.selection, { first = 6, last = 6 })
  eq(ov.cursor_row, 10)
  eq(ov.search_rows, { [1] = true })
  eq(ov.diagnostic_rows, { [4] = 1 })
  local off = projection.row_overlays(
    { line_count = 10, height = 10, viewport = { first = 1, last = 2 }, cursor_line = 1 },
    {
      viewport = false,
      cursor = false,
    }
  )
  eq(off.band, nil)
  eq(off.cursor_row, nil)
end

T["search_lines honours ignorecase and smartcase"] = function()
  local lines = { "Foo", "foo", "bar" }
  vim.o.ignorecase, vim.o.smartcase = false, false
  eq(projection.search_lines(lines, "foo"), { 2 })
  vim.o.ignorecase = true
  eq(projection.search_lines(lines, "foo"), { 1, 2 })
  vim.o.smartcase = true
  eq(projection.search_lines(lines, "Foo"), { 1 })
  eq(projection.search_lines(lines, "\\Cfoo"), { 2 })
  eq(projection.search_lines(lines, "\\("), {})
  vim.o.ignorecase, vim.o.smartcase = false, false
end

return T
