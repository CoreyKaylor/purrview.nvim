-- The auto probe resolves to kitty inside herdr, and the strip is a grid of
-- U+10EEEE placeholders whose foreground encodes our image id.
return {
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    require("purrview").setup({ kitty = { probe_timeout_ms = 1500 } })
    common.decorate()
    common.open(ctx, "kitty", function()
      ctx.done()
    end)
  end,
  expect = function(r)
    local lib = require("purrview_it_lib")
    r:eq(r.info.tier, "kitty", "tier")
    r:eq(r.info.reason, "probe", "tier reason")
    r:eq(r.info.transmits, 1, "transmits")
    r:expect(r.strip ~= nil, "strip geometry")
    local id = r.info.image_id
    local placeholders = r:count(function(c)
      return c.cp == lib.PLACEHOLDER
    end)
    r:eq(placeholders, r.strip.width * r.strip.height, "placeholder cells")
    local ours = r:count(function(c)
      return c.cp == lib.PLACEHOLDER and c.fg == id
    end)
    r:eq(ours, placeholders, "placeholders carrying our image id as fg")
    -- Row r of the strip addresses image row r-1 (first diacritic).
    local rows = r:strip_rows()
    local protocol = require("purrview.kitty.protocol")
    r:eq(rows[3][1].marks[1], protocol.DIACRITICS[3], "row diacritic")
    r:eq(rows[3][5].marks[2], protocol.DIACRITICS[5], "column diacritic")
  end,
}
