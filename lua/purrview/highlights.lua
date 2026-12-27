-- Highlight groups and the derived palette shared by every tier.
--
-- Colours come from the theme (gitsigns / mini.diff sign groups, the
-- built-in Added/Changed/Removed groups, Diagnostic*, Search, Visual) and
-- are then pushed to a minimum contrast against the strip background so
-- marks never fade into the code shape (config.emphasis.min_contrast).
-- config.highlights overrides any group after derivation.
local M = {}

local function get(name)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  return ok and hl or {}
end

local function int_to_rgb(v)
  return { math.floor(v / 65536) % 256, math.floor(v / 256) % 256, v % 256 }
end

local function rgb_to_int(rgb)
  return math.floor(rgb[1] + 0.5) * 65536 + math.floor(rgb[2] + 0.5) * 256 + math.floor(rgb[3] + 0.5)
end

M.int_to_rgb = int_to_rgb
M.rgb_to_int = rgb_to_int

--- Blend integer colours: a*(1-t) + b*t.
function M.blend(a, b, t)
  local x, y = int_to_rgb(a), int_to_rgb(b)
  return rgb_to_int({
    x[1] + (y[1] - x[1]) * t,
    x[2] + (y[2] - x[2]) * t,
    x[3] + (y[3] - x[3]) * t,
  })
end

local function channel(c)
  c = c / 255
  return c <= 0.03928 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

--- WCAG relative luminance of an integer colour.
function M.luminance(v)
  local rgb = int_to_rgb(v)
  return 0.2126 * channel(rgb[1]) + 0.7152 * channel(rgb[2]) + 0.0722 * channel(rgb[3])
end

function M.contrast(a, b)
  local la, lb = M.luminance(a), M.luminance(b)
  if la < lb then
    la, lb = lb, la
  end
  return (la + 0.05) / (lb + 0.05)
end

--- `fg` moved toward white (dark bg) or black (light bg) until it reaches
--- `ratio` against `bg`.
function M.ensure_contrast(fg, bg, ratio)
  ratio = ratio or 3
  if M.contrast(fg, bg) >= ratio then
    return fg
  end
  local target = M.luminance(bg) < 0.4 and 0xFFFFFF or 0x000000
  for i = 1, 10 do
    local c = M.blend(fg, target, i / 10)
    if M.contrast(c, bg) >= ratio then
      return c
    end
  end
  return target
end

local function first_color(candidates, field, fallback)
  for _, name in ipairs(candidates) do
    local v = get(name)[field or "fg"]
    if type(v) == "number" then
      return v
    end
  end
  return fallback
end

local HUNKS = {
  add = { groups = { "GitSignsAdd", "MiniDiffSignAdd", "Added", "diffAdded" }, fallback = 0x98C379, cterm = 2 },
  change = {
    groups = { "GitSignsChange", "MiniDiffSignChange", "Changed", "diffChanged" },
    fallback = 0x61AFEF,
    cterm = 4,
  },
  delete = {
    groups = { "GitSignsDelete", "MiniDiffSignDelete", "Removed", "diffRemoved" },
    fallback = 0xE06C75,
    cterm = 1,
  },
}

M.KIND_GROUP = { add = "PurrviewAdd", change = "PurrviewChange", delete = "PurrviewDelete" }
M.KIND_ROW_GROUP = { add = "PurrviewAddRow", change = "PurrviewChangeRow", delete = "PurrviewDeleteRow" }
M.DIAGNOSTIC_GROUPS = { "PurrviewDiagError", "PurrviewDiagWarn", "PurrviewDiagInfo", "PurrviewDiagHint" }

local DIAGS = {
  { name = "DiagnosticError", fallback = 0xE06C75, cterm = 1 },
  { name = "DiagnosticWarn", fallback = 0xE5C07B, cterm = 3 },
  { name = "DiagnosticInfo", fallback = 0x61AFEF, cterm = 4 },
  { name = "DiagnosticHint", fallback = 0x56B6C2, cterm = 6 },
}

local palette = nil

--- Integer colours derived from the current theme (cached until apply()).
---@return table
function M.palette()
  return palette or M.apply()
end

--- (Re)define every Purrview* group from the theme and config.
function M.apply(cfg)
  cfg = cfg or require("purrview.config").get()
  local ratio = (cfg.emphasis or {}).min_contrast or 3
  local dark = vim.o.background ~= "light"
  local normal = get("Normal")
  local is_transparent = cfg.transparent == true or (cfg.transparent == nil and normal.bg == nil)
  local bg = normal.bg or (dark and 0x1E1E1E or 0xFAFAFA)
  local fg = normal.fg or (dark and 0xD0D0D0 or 0x303030)
  local strip = M.blend(bg, fg, 0.04)
  local paint_strip = is_transparent and "NONE" or strip

  local p = { bg = bg, fg = fg, strip = strip, strip_bg = is_transparent and nil or strip }
  for kind, spec in pairs(HUNKS) do
    p[kind] = M.ensure_contrast(first_color(spec.groups, "fg", spec.fallback), strip, ratio)
  end
  p.diagnostics = {}
  for sev, d in ipairs(DIAGS) do
    p.diagnostics[sev] = M.ensure_contrast(first_color({ d.name }, "fg", d.fallback), strip, ratio)
  end
  local search = get("Search")
  p.search = M.ensure_contrast(search.bg or 0xE5C07B, strip, ratio)
  p.viewport = M.blend(strip, fg, 0.12)
  p.cursor = M.blend(strip, fg, 0.30)
  p.selection = get("Visual").bg or M.blend(strip, fg, 0.22)
  p.outline = fg
  palette = p

  local groups = {
    PurrviewNormal = { fg = fg, bg = paint_strip, ctermbg = "NONE" },
    PurrviewViewport = { bg = p.viewport, ctermbg = 236 },
    PurrviewCursorRow = { bg = p.cursor, ctermbg = 239 },
    PurrviewSelection = { bg = p.selection, ctermbg = 238 },
    PurrviewSearch = { fg = p.search, bg = M.blend(strip, p.search, 0.35), ctermfg = 3 },
    PurrviewSearchRow = { bg = M.blend(strip, p.search, 0.30), ctermbg = 58 },
    PurrviewCurrentHunk = { fg = fg, bold = true, ctermfg = 15 },
  }
  for kind, spec in pairs(HUNKS) do
    groups[M.KIND_GROUP[kind]] = { fg = p[kind], ctermfg = spec.cterm }
    groups[M.KIND_ROW_GROUP[kind]] = { bg = M.blend(strip, p[kind], 0.28), ctermbg = spec.cterm }
  end
  for sev, d in ipairs(DIAGS) do
    groups[M.DIAGNOSTIC_GROUPS[sev]] = { fg = p.diagnostics[sev], ctermfg = d.cterm }
  end
  for name, spec in pairs(cfg.highlights or {}) do
    groups[name] = spec
  end
  for name, spec in pairs(groups) do
    vim.api.nvim_set_hl(0, name, spec)
  end
  -- Overrides (any form nvim_set_hl accepts: "#rrggbb", names, links) feed
  -- back into the palette the image and braille tiers read: read the
  -- resolved colours back from the groups.
  for kind in pairs(HUNKS) do
    p[kind] = get(M.KIND_GROUP[kind]).fg or p[kind]
  end
  for sev = 1, 4 do
    p.diagnostics[sev] = get(M.DIAGNOSTIC_GROUPS[sev]).fg or p.diagnostics[sev]
  end
  p.search = get("PurrviewSearch").fg or p.search
  p.viewport = get("PurrviewViewport").bg or p.viewport
  p.cursor = get("PurrviewCursorRow").bg or p.cursor
  p.selection = get("PurrviewSelection").bg or p.selection
  local norm = get("PurrviewNormal")
  p.strip_bg = norm.bg
  p.strip = norm.bg or p.strip
  M.generation = (M.generation or 0) + 1
  return p
end

local group
--- Re-derive on ColorScheme; `on_change` runs after.
function M.setup(on_change)
  group = vim.api.nvim_create_augroup("PurrviewHighlights", { clear = true })
  vim.api.nvim_create_autocmd({ "ColorScheme", "OptionSet" }, {
    group = group,
    callback = function(ev)
      if ev.event == "OptionSet" and ev.match ~= "background" then
        return
      end
      M.apply()
      if on_change then
        on_change()
      end
    end,
  })
  M.apply()
end

return M
