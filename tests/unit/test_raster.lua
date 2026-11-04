local H = dofile("tests/helpers.lua")
local raster = require("purrview.render.raster")
local eq = H.eq

local T = MiniTest.new_set()

local RED, GREEN, BLUE, WHITE, YELLOW = { 255, 0, 0 }, { 0, 255, 0 }, { 0, 0, 255 }, { 255, 255, 255 }, { 255, 255, 0 }

local function palette()
  return {
    add = { fill = GREEN },
    change = { fill = BLUE },
    delete = { fill = RED },
    outline = WHITE,
    search = YELLOW,
    diagnostics = { RED, YELLOW, BLUE, GREEN },
  }
end

local function spec(over)
  return vim.tbl_extend("force", {
    line_count = 100,
    cols = 12,
    rows = 10,
    cell_w = 10,
    cell_h = 20,
    palette = palette(),
  }, over or {})
end

-- Pixel (x, y) of rendered bytes as { r, g, b, a }.
local function pixel(bytes, w, x, y)
  local i = (y * w + x) * 4 + 1
  return { bytes:byte(i, i + 3) }
end

-- Code on every line, full width.
local function dense_code(lines, columns)
  local runs = {}
  for l = 1, lines do
    runs[l] = { { 0, columns, WHITE } }
  end
  return { runs = runs, columns = columns, key = "dense" }
end

T["spans"] = MiniTest.new_set()

T["spans"]["merges contiguous marks of one kind"] = function()
  local spans = raster.spans({
    { line = 3, kind = "add" },
    { line = 4, kind = "add" },
    { line = 5, kind = "change" },
    { line = 9, kind = "add", current = true },
    { line = 10, kind = "add", current = true },
  })
  eq(#spans, 3)
  eq(spans[1], { first = 3, last = 4, kind = "add", current = false })
  eq(spans[2], { first = 5, last = 5, kind = "change", current = false })
  eq(spans[3], { first = 9, last = 10, kind = "add", current = true })
end

T["spans"]["key changes with marks and line count"] = function()
  local a = raster.spans({ { line = 3, kind = "add" } })
  eq(raster.spans_key(a, 10) == raster.spans_key(a, 11), false)
  eq(raster.spans_key(a, 10), raster.spans_key(raster.spans({ { line = 3, kind = "add" } }), 10))
end

T["metrics"] = MiniTest.new_set()

T["metrics"]["lays out rails around the code area"] = function()
  local m = raster.metrics(spec())
  eq(m.width, 120)
  eq(m.height, 200)
  eq(m.rail, 5) -- cell_w / 2
  eq(m.gap, 1)
  eq(m.code_x0, 6)
  eq(m.diag_x0, 115)
  eq(m.code_x1, 114)
  eq(m.min_px >= 6, true) -- cell_h / 3
end

T["metrics"]["honours emphasis overrides"] = function()
  local m = raster.metrics(spec({ emphasis = { rail_px = 4, diag_px = 3, gap_px = 2, min_mark_px = 9 } }))
  eq({ m.rail, m.code_x0, m.diag_x0, m.code_x1, m.min_px }, { 4, 6, 117, 115, 9 })
end

T["metrics"]["squeezes a code layer wider than the area"] = function()
  local m = raster.metrics(spec({ code = { runs = {}, columns = 228 } }))
  eq(m.char_px, (114 - 6) / 228)
end

T["at_least"] = function()
  eq({ raster.at_least(10.2, 10.6, 6, 200) }, { 8, 14 }) -- centred on [10, 11)
  eq({ raster.at_least(0, 0.5, 6, 200) }, { 0, 6 })
  eq({ raster.at_least(199.5, 200, 6, 200) }, { 194, 200 })
  eq({ raster.at_least(10, 30, 6, 200) }, { 10, 30 })
end

T["render"] = MiniTest.new_set()

T["render"]["returns w*h RGBA, transparent where nothing is drawn"] = function()
  local bytes, w, h = raster.render({}, spec())
  eq({ w, h, #bytes }, { 120, 200, 120 * 200 * 4 })
  eq(pixel(bytes, w, 60, 100), { 0, 0, 0, 0 })
end

T["render"]["hunk rail is opaque hunk colour even under dense code"] = function()
  local s = spec({ code = dense_code(100, 108) })
  local spans = raster.spans({ { line = 50, kind = "add" } })
  local bytes, w = raster.render(spans, s)
  -- Line 50 of 100 on a 200px strip: y in [98, 100), widened to min_px.
  for x = 0, 4 do
    eq(pixel(bytes, w, x, 99), { 0, 255, 0, 255 })
  end
  -- Code area on that line: tinted green under dimmed white code, so green
  -- dominates over red/blue.
  local px = pixel(bytes, w, 40, 98)
  eq(px[2] > px[1] and px[2] > px[3], true)
  -- Code area off the hunk: dimmed white code only (alpha < 1).
  local plain = pixel(bytes, w, 40, 20)
  eq(plain[4] < 255 and plain[4] > 0, true)
end

T["render"]["diagnostic rail wins over everything on its column"] = function()
  local s = spec({ code = dense_code(100, 108), diagnostics = { { line = 50, severity = 1 } } })
  local spans = raster.spans({ { line = 50, kind = "change" } })
  local bytes, w = raster.render(spans, s)
  for x = 115, 119 do
    eq(pixel(bytes, w, x, 99), { 255, 0, 0, 255 })
  end
end

T["render"]["errors are drawn over warnings on the same pixels"] = function()
  local s = spec({ diagnostics = { { line = 50, severity = 1 }, { line = 50, severity = 2 } } })
  local bytes, w = raster.render({}, s)
  eq(pixel(bytes, w, 119, 99), { 255, 0, 0, 255 })
end

T["render"]["marks are at least min_mark_px tall on long files"] = function()
  local s = spec({ line_count = 100000, map_lines = 100000 })
  local spans = raster.spans({ { line = 50000, kind = "delete" } })
  local rows = raster.layers(spans, s)
  local covered = 0
  for y = 0, 199 do
    for _, run in ipairs(rows[y] or {}) do
      if run[1] == 0 and run[3] == RED then
        covered = covered + 1
      end
    end
  end
  eq(covered >= raster.metrics(s).min_px, true)
end

T["render"]["paint order: tints < search < code < outline < rails"] = function()
  local s = spec({
    code = dense_code(100, 108),
    search_lines = { 50 },
    diagnostics = { { line = 50, severity = 1 } },
  })
  local spans = raster.spans({ { line = 50, kind = "add", current = true } })
  local rows = raster.layers(spans, s)
  local order = {}
  for _, run in ipairs(rows[98]) do
    order[#order + 1] = { run[3], run[4] < 1 }
  end
  -- hunk tint (green, translucent), diagnostic tint (red, translucent),
  -- search (yellow), code (white), hunk rail (green), diagnostic rail (red).
  eq(order[1], { GREEN, true })
  eq(order[2], { RED, true })
  eq(order[3], { YELLOW, true })
  eq(order[4], { WHITE, true })
  eq(order[#order - 1], { GREEN, false })
  eq(order[#order], { RED, false })
end

T["render"]["diagnostic lines are tinted across the code area"] = function()
  local s = spec({ code = { runs = {}, columns = 108 }, diagnostics = { { line = 50, severity = 1 } } })
  local bytes, w = raster.render({}, s)
  local px = pixel(bytes, w, 60, 99)
  eq(px[1] == 255 and px[2] == 0 and px[4] > 0 and px[4] < 255, true)
  local off = raster.render({}, vim.tbl_extend("force", s, { emphasis = { diag_tint = 0 } }))
  eq(pixel(off, w, 60, 99), { 0, 0, 0, 0 })
end

T["render"]["without code shape hunks fill the code area solidly"] = function()
  local spans = raster.spans({ { line = 50, kind = "change" } })
  local bytes, w = raster.render(spans, spec())
  eq(pixel(bytes, w, 60, 99), { 0, 0, 255, 255 })
end

T["render"]["current hunk gets outline lines"] = function()
  local spans = raster.spans({ { line = 50, kind = "add", current = true } })
  local rows = raster.layers(spans, spec())
  local y0 = raster.at_least(98, 100, raster.metrics(spec()).min_px, 200)
  local found = false
  for _, run in ipairs(rows[y0 - 1] or {}) do
    found = found or run[3] == WHITE
  end
  eq(found, true)
end

T["code_columns"] = function()
  eq(raster.code_columns(spec()), 108)
  eq(raster.code_columns(spec({ cell_w = 20, cell_h = 40 })), math.floor((240 - 10 - 2 - 10 - 2) / 2))
end

return T
