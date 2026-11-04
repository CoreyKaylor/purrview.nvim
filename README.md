# purrview.nvim

A minimap for Neovim. It draws the code's shape in syntax colours, along with
git hunks, diagnostics, search matches, the visual selection, the viewport
and the cursor row. How it draws depends on what the terminal supports:

| tier      | when                                               | looks like                         |
|-----------|----------------------------------------------------|------------------------------------|
| `kitty`   | Kitty graphics protocol (Ghostty, Kitty, other libghostty terminals, tmux with passthrough) | a pixel image |
| `braille` | truecolor, no Kitty graphics                       | 2×4 dots per cell                   |
| `blocks`  | no truecolor                                       | coloured rails and rows, no code shape |

The default `renderer = "auto"` starts on a cell tier and probes the terminal.
If the terminal answers, the minimap switches to the image. If the terminal
later rejects an image, it falls back again.

Hunks and diagnostics appear on separate **rails**: hunks on the left edge,
diagnostics on the right. The code shape is drawn dimmer than the rails and
never covers them, so marks stay visible on dense code.

## Requirements

- Neovim **0.12+**
- For the image tier: a terminal with Kitty graphics and Unicode placeholders,
  plus `termguicolors`

## Install

```lua
-- lazy.nvim
{ "CoreyKaylor/purrview.nvim", opts = {} }
```

`setup()` is optional. Without it, `:Purrview` uses the defaults.

## Usage

- `:Purrview` toggles the minimap on the current window.
- `:Purrview open|close|refresh|info` do what they say.
- `:checkhealth purrview` reports which tier is in use and why.
- With the mouse, click or drag on the strip to jump, or scroll over it.

```lua
require("purrview").setup({
  editor = { auto = true },                 -- a minimap on every eligible window
  git = { source = "auto" },                -- gitsigns → mini.diff → builtin index diff
  emphasis = { code_alpha = 0.5 },          -- lower: marks pop more
  integrations = { diffbandit = { enabled = true } },  -- false: skip diff tabs
})
```

The full option list is in [`:help purrview-config`](doc/purrview.txt).

## Integrations

- **gitsigns.nvim / mini.diff:** when either plugin is attached to a buffer,
  purrview uses its hunks. Otherwise purrview diffs the buffer against the
  git index itself, asynchronously.
- **diffbandit.nvim:** diff panes get a minimap fed by the diff session's own
  hunks (set `integrations.diffbandit.enabled = false` to skip them). Hosts that manage their own layout can call
  `require("purrview").attach{ target, placement, source }` with
  `placement.managed(...)`.

## Development

```sh
make deps              # mini.test into deps/
make test              # unit + functional specs (child Neovim per case)
make test-integration  # real terminal scenarios through herdr
make test-visual       # Ghostty screenshots vs goldens (macOS, local)
make lint              # stylua + selene
```

The tests come in three layers:

- **`tests/unit`**: pure modules (raster layout and z-order, braille and block
  grids, projection, protocol encoding, hunk normalisation, contrast).
- **`tests/functional`**: a child Neovim per case. Covers the editor
  lifecycle, the Kitty transport through a capture sink, the
  probe/fallback/rejection paths, search and selection in every tier, the
  git index source and real mini.diff in temp repos, the diffbandit
  integration, and reference screenshots of the cell tiers.
- **`tests/integration/herdr`**: each scenario runs Neovim in a pane of an
  isolated, headless [herdr](https://herdr.dev) session. herdr is a real
  terminal emulator that answers the Kitty graphics probe. The screen is read
  back as ANSI and checked: placeholder cells carry the image id, braille and
  rail cells use the right colours, and the scenarios include tmux with and
  without passthrough and live git edits.

The Kitty transport (probe, tmux passthrough, image ids) and the original
minimap come from [diffbandit.nvim](https://github.com/CoreyKaylor/diffbandit.nvim).
