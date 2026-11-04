-- Forced braille: code shape as braille dots, hunk rail in the hunk colour,
-- diagnostic rail in the severity colour.
return {
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    require("purrview").setup({ renderer = "braille" })
    common.decorate()
    common.open(ctx, "braille", function()
      ctx.done({
        add = ctx.color("PurrviewAdd"),
        change = ctx.color("PurrviewChange"),
        error = ctx.color("PurrviewDiagError"),
      })
    end)
  end,
  expect = function(r)
    local lib = require("purrview_it_lib")
    r:eq(r.info.tier, "braille", "tier")
    r:expect(r:count(function(c)
      return lib.BRAILLE(c.cp) and c.cp ~= 0x2800
    end) > 50, "braille dots in the strip")
    local rows = r:strip_rows()
    local add_rail, error_rail = 0, 0
    for _, row in ipairs(rows) do
      if row[1] and row[1].ch == "▌" and row[1].fg == r.extra.add then
        add_rail = add_rail + 1
      end
      local last = row[#row]
      if last and last.ch == "▐" and last.fg == r.extra.error then
        error_rail = error_rail + 1
      end
    end
    r:expect(add_rail >= 1, "add hunk rail cells in PurrviewAdd")
    r:expect(error_rail >= 1, "error rail cell in PurrviewDiagError")
  end,
}
