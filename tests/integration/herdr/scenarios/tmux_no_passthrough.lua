-- tmux without allow-passthrough: graphics cannot reach the terminal, so
-- auto falls back to braille and says why.
return {
  tmux = {
    "set -g allow-passthrough off",
    "set -g status off",
    "set -g default-terminal tmux-256color",
    "set -as terminal-features ',*:RGB'",
    "set -g escape-time 0",
  },
  setup = function(ctx)
    local common = dofile(ctx.root .. "/tests/integration/herdr/common.lua")
    require("purrview").setup({ kitty = { tmux_terminals = { "herdr", "xterm" } } })
    common.decorate()
    require("purrview").open(0)
    ctx.wait(
      function()
        return (ctx.info().detect or {})[1] == "cells"
      end,
      4000,
      function()
        require("purrview").open(0):render()
        ctx.done()
      end
    )
  end,
  expect = function(r)
    local lib = require("purrview_it_lib")
    r:eq(r.info.tier, "braille", "tier")
    r:expect(
      tostring(r.info.reason):find("allow%-passthrough") ~= nil,
      "reason names allow-passthrough: " .. tostring(r.info.reason)
    )
    r:expect(r:count(function(c)
      return lib.BRAILLE(c.cp) and c.cp ~= 0x2800
    end) > 50, "braille dots")
  end,
}
