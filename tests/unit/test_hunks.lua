local H = dofile("tests/helpers.lua")
local gitsigns = require("purrview.sources.gitsigns")
local hunks = require("purrview.sources.hunks")
local mini_diff = require("purrview.sources.mini_diff")
local eq = H.eq

local T = MiniTest.new_set()

T["line_hunks: change, add, delete"] = function()
  eq(hunks.line_hunks({ "a", "b", "c" }, { "a", "B", "c" }), { { start = 2, count = 1, kind = "change" } })
  eq(hunks.line_hunks({ "a", "c" }, { "a", "b", "c" }), { { start = 2, count = 1, kind = "add" } })
  eq(hunks.line_hunks({ "a", "b", "c" }, { "a", "c" }), { { start = 1, count = 0, kind = "delete" } })
  eq(hunks.line_hunks({ "a", "b" }, { "b" }), { { start = 1, count = 0, kind = "delete" } })
end

T["hunk_marks and current"] = function()
  local hs = { { start = 2, count = 2, kind = "add" }, { start = 6, count = 0, kind = "delete" } }
  eq(hunks.current_index(hs, 3), 1)
  eq(hunks.current_index(hs, 6), 2)
  eq(hunks.current_index(hs, 5), 0)
  eq(hunks.hunk_marks(hs, 2), {
    { line = 2, kind = "add", current = false },
    { line = 3, kind = "add", current = false },
    { line = 6, kind = "delete", current = true },
  })
  eq(hunks.signature(hs), "2:2a,6:0d")
end

T["gitsigns hunks normalise"] = function()
  eq(
    gitsigns.normalize({
      { type = "add", added = { start = 3, count = 2 }, removed = { start = 2, count = 0 } },
      { type = "delete", added = { start = 0, count = 0 }, removed = { start = 1, count = 1 } },
      { type = "change", added = { start = 9, count = 1 }, removed = { start = 9, count = 1 } },
    }),
    {
      { start = 3, count = 2, kind = "add" },
      { start = 1, count = 0, kind = "delete" },
      { start = 9, count = 1, kind = "change" },
    }
  )
end

T["mini.diff hunks normalise"] = function()
  eq(
    mini_diff.normalize({
      { type = "change", buf_start = 9, buf_count = 2, ref_start = 9, ref_count = 2 },
      { type = "add", buf_start = 3, buf_count = 1, ref_start = 2, ref_count = 0 },
      { type = "delete", buf_start = 0, buf_count = 0, ref_start = 1, ref_count = 1 },
    }),
    {
      { start = 1, count = 0, kind = "delete" },
      { start = 3, count = 1, kind = "add" },
      { start = 9, count = 2, kind = "change" },
    }
  )
end

return T
