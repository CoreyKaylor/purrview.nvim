# Changelog

## Unreleased

- Initial release, derived from diffbandit.nvim's `minimap-kitty` branch.
- Three renderer tiers: Kitty graphics image (Unicode placeholders, tmux
  passthrough), braille dots, block cells; `auto` probes the terminal.
- Hunk rail, diagnostic rail, hunk-row tint and dimmed code shape so marks
  stay visible over the code silhouette.
- Hunk sources: gitsigns, mini.diff, builtin async git index diff.
- diffbandit.nvim awareness: diff panes get a minimap from the session's
  hunks (`integrations.diffbandit.enabled`), and a public `attach()` API for
  host-managed placements.
