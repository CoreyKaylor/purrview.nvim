-- Inside tmux with allow-passthrough: detect asks tmux (not the terminal)
-- about the client, wraps graphics in DCS passthrough, and the strip is a
-- kitty placeholder grid as rendered by tmux into herdr.
return {
  tmux = {
    "set -g allow-passthrough on",
    "set -g status off",
    "set -g default-terminal tmux-256color",
    "set -as terminal-features ',*:RGB'",
    "set -g escape-time 0",
  },
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    require("purrview").setup({
      -- herdr is not in the default list of tmux client terminals.
      kitty = { tmux_terminals = { "herdr", "xterm", "ghostty", "kitty" }, probe_timeout_ms = 1500 },
    })
    common.decorate()
    common.open(ctx, "kitty", function()
      ctx.done({ passthrough = require("purrview.kitty.detect").passthrough() })
    end)
  end,
  expect = function(r)
    local lib = require("purrview_it_lib")
    r:eq(r.info.tier, "kitty", "tier")
    r:eq(r.extra.passthrough, "tmux", "transport")
    r:eq(
      r:count(function(c)
        return c.cp == lib.PLACEHOLDER and c.fg == r.info.image_id
      end),
      r.strip.width * r.strip.height,
      "placeholder cells through tmux"
    )
  end,
}
