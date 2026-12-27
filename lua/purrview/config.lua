-- purrview configuration: defaults, merge and validation.
local M = {}

M.defaults = {
  -- "auto": a Kitty-graphics image when the terminal answers the graphics
  -- probe, else braille dots (truecolor) or block cells. Force a tier with
  -- "kitty" | "braille" | "blocks". Overridable per session by
  -- vim.g.purrview_renderer or $PURRVIEW_RENDERER.
  renderer = "auto",
  -- Strip width in cells, per tier.
  width = { kitty = 12, braille = 10, blocks = 2 },
  -- Start collapsed to a tighter scrollbar (toggleable via :Purrview compact
  -- or keymaps.compact).
  compact = false,
  -- Strip width in cells when collapsed to compact scrollbar mode.
  compact_width = { kitty = 2, braille = 2, blocks = 1 },
  -- Draw the code's silhouette (syntax coloured) in the kitty and braille
  -- tiers. Off: hunk marks fill the strip as solid blocks.
  code_shape = true,
  -- Keep the strip background see-through on transparent colorschemes.
  -- nil: detect from Normal.bg; true/false forces transparent or opaque.
  transparent = nil,
  -- Default global keymaps (false or "" disables a mapping).
  -- <Plug>(PurrviewCompact) is always defined.
  keymaps = {
    compact = "gzm",
  },
  -- Source lines per row at least (nil: auto per tier).
  min_reduction = nil,
  viewport = true,
  cursor = true,
  search = true,
  selection = true,
  mouse = true,
  debounce_ms = 32,
  code_debounce_ms = 400,

  -- How strongly marks stand out from the code shape.
  emphasis = {
    hunk_tint = 0.28, -- alpha of the hunk colour behind code on hunk lines
    diag_tint = 0.22, -- alpha of the severity colour across diagnostic lines
    code_alpha = 0.55, -- code shape opacity (lower = marks pop more)
    search_alpha = 0.45,
    rail_px = nil, -- hunk rail width (px, kitty): default cell_w / 2
    diag_px = nil, -- diagnostic rail width (px, kitty): default rail_px
    min_mark_px = nil, -- minimum mark height (px, kitty): default cell_h / 3
    -- Mark colours are lightened/darkened until they reach this WCAG
    -- contrast ratio against the strip background.
    min_contrast = 3.0,
  },

  git = {
    -- "auto": gitsigns, then mini.diff, then purrview's own async diff
    -- against the git index. false disables hunks.
    source = "auto",
    debounce_ms = 300,
  },

  -- Diagnostics at least this severe ("error" | "warn" | "info" | "hint").
  diagnostics = { enabled = true, min_severity = "warn" },

  -- Minimaps on ordinary editor windows.
  editor = {
    enabled = true,
    -- Open for every eligible window automatically (else :Purrview).
    auto = false,
    -- Windows narrower than this get no minimap.
    min_window_width = 60,
    exclude_filetypes = { "help", "qf", "netrw", "gitcommit", "gitrebase" },
    -- Buffers with any other non-empty 'buftype' (e.g. acwrite) are mapped.
    exclude_buftypes = { "nofile", "nowrite", "prompt", "terminal", "quickfix", "help" },
    zindex = 20,
  },

  integrations = {
    -- diffbandit.nvim diff tabs: diff panes automatically get a purrview
    -- minimap showing the session's hunks, replacing diffbandit's built-in
    -- overview scrollbar. false: leave diffbandit tabs alone.
    diffbandit = { enabled = true, min_window_width = 20 },
  },

  -- Kitty graphics transport (ported from diffbandit.nvim).
  kitty = {
    cell_px = nil, -- { w, h } override for the cell size in pixels
    image_colorspace = "auto", -- "auto" | "srgb" | "display-p3"
    passthrough = "auto", -- "auto" | "tmux" | "none"
    probe_timeout_ms = 300,
    compress = true,
    max_image_px = 4e6,
  },

  -- Highlight overrides: { PurrviewAdd = { fg = "#..." }, ... }.
  highlights = {},
}

local current = vim.deepcopy(M.defaults)

local RENDERERS = { auto = true, kitty = true, braille = true, blocks = true }
local SOURCES = { auto = true, gitsigns = true, mini_diff = true, index = true }

local function validate(cfg)
  vim.validate("renderer", cfg.renderer, function(v)
    return RENDERERS[v] == true
  end, "auto|kitty|braille|blocks")
  vim.validate("width", cfg.width, "table")
  vim.validate("compact", cfg.compact, "boolean", true)
  vim.validate("compact_width", cfg.compact_width, "table", true)
  vim.validate("transparent", cfg.transparent, "boolean", true)
  vim.validate("keymaps", cfg.keymaps, "table", true)
  if type(cfg.keymaps) == "table" then
    vim.validate("keymaps.compact", cfg.keymaps.compact, function(v)
      return v == nil or v == false or type(v) == "string"
    end, "string|false|nil")
  end
  vim.validate("emphasis", cfg.emphasis, "table")
  vim.validate("git", cfg.git, "table")
  vim.validate("git.source", cfg.git.source, function(v)
    return v == false or SOURCES[v] == true
  end, "auto|gitsigns|mini_diff|index|false")
  vim.validate("editor", cfg.editor, "table")
  vim.validate("kitty", cfg.kitty, "table")
  vim.validate("integrations.diffbandit.enabled", ((cfg.integrations or {}).diffbandit or {}).enabled, "boolean", true)
  vim.validate(
    "integrations.diffbandit.min_window_width",
    ((cfg.integrations or {}).diffbandit or {}).min_window_width,
    "number",
    true
  )
  local diag = cfg.diagnostics
  if type(diag) ~= "table" then
    cfg.diagnostics = { enabled = diag ~= false, min_severity = "warn" }
  end
  local sev = cfg.diagnostics.min_severity
  vim.validate("diagnostics.min_severity", sev, function(v)
    if type(v) == "number" then
      return v >= 1 and v <= 4
    end
    return type(v) == "string" and vim.diagnostic.severity[v:upper()] ~= nil
  end, "error|warn|info|hint or 1..4")
  -- Numbers that painters use unguarded: fail at setup, not on every paint.
  local function number(path, v, optional)
    vim.validate(path, v, "number", optional)
  end
  for _, tier in ipairs({ "kitty", "braille", "blocks" }) do
    number("width." .. tier, cfg.width[tier], true)
    number("compact_width." .. tier, (cfg.compact_width or {})[tier], true)
  end
  local e = cfg.emphasis
  for _, k in ipairs({ "hunk_tint", "diag_tint", "code_alpha", "search_alpha", "min_contrast" }) do
    number("emphasis." .. k, e[k], true)
  end
  for _, k in ipairs({ "rail_px", "diag_px", "gap_px", "min_mark_px" }) do
    number("emphasis." .. k, e[k], true)
  end
  number("debounce_ms", cfg.debounce_ms, true)
  number("code_debounce_ms", cfg.code_debounce_ms, true)
  number("min_reduction", cfg.min_reduction, true)
  number("code_columns", cfg.code_columns, true)
  number("git.debounce_ms", cfg.git.debounce_ms, true)
  number("editor.min_window_width", cfg.editor.min_window_width, true)
  vim.validate("editor.exclude_filetypes", cfg.editor.exclude_filetypes, "table", true)
  vim.validate("editor.exclude_buftypes", cfg.editor.exclude_buftypes, "table", true)
  local cell = cfg.kitty.cell_px
  vim.validate("kitty.cell_px", cell, function(v)
    return v == nil or (type(v) == "table" and type(v[1]) == "number" and type(v[2]) == "number")
  end, "{ w, h } in pixels")
end

--- Merge user options over the defaults and make them current.
function M.setup(opts)
  local cfg = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  validate(cfg)
  current = cfg
  return cfg
end

function M.get()
  return current
end

--- Replace the current config (tests).
function M.set(cfg)
  current = cfg
end

--- Strip width in cells for a tier (wide or compact scrollbar).
function M.width(cfg, tier, compact)
  if compact then
    local w = (cfg.compact_width or {})[tier]
    return math.max(1, tonumber(w) or M.defaults.compact_width[tier] or 1)
  end
  local w = (cfg.width or {})[tier]
  return math.max(1, tonumber(w) or M.defaults.width[tier] or 2)
end

return M
