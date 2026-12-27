if vim.g.loaded_purrview then
  return
end
vim.g.loaded_purrview = true

if vim.fn.has("nvim-0.12") ~= 1 then
  vim.api.nvim_echo({ { "purrview.nvim requires Neovim 0.12+", "WarningMsg" } }, true, {})
  return
end

local actions = { "toggle", "open", "close", "compact", "refresh", "info" }
local compact_args = { "toggle", "on", "off" }

vim.keymap.set("n", "<Plug>(PurrviewCompact)", function()
  require("purrview").compact()
end, { silent = true, desc = "Purrview: toggle compact scrollbar" })

if vim.fn.maparg("gzm", "n") == "" then
  vim.keymap.set("n", "gzm", "<Plug>(PurrviewCompact)", {
    remap = true,
    silent = true,
    desc = "Purrview: toggle compact scrollbar",
  })
  vim.g._purrview_default_compact_lhs = "gzm"
end

vim.api.nvim_create_autocmd("User", {
  group = vim.api.nvim_create_augroup("PurrviewDiffBanditBootstrap", { clear = true }),
  pattern = "DiffBanditSessionOpen",
  callback = function(ev)
    local tab = type(ev.data) == "table" and ev.data.tabpage or nil
    vim.schedule(function()
      require("purrview")._on_diffbandit_open(tab)
    end)
  end,
})

vim.api.nvim_create_user_command("Purrview", function(args)
  local purrview = require("purrview")
  local action = args.fargs[1] or "toggle"
  if action == "info" then
    print(vim.inspect(purrview.info(0) or purrview.info()))
  elseif action == "compact" then
    local mode = args.fargs[2]
    if mode == nil or mode == "toggle" then
      purrview.compact()
    elseif mode == "on" or mode == "true" then
      purrview.compact(true)
    elseif mode == "off" or mode == "false" then
      purrview.compact(false)
    else
      vim.notify("purrview: unknown compact mode " .. mode, vim.log.levels.ERROR)
    end
  elseif purrview[action] then
    purrview[action](0)
  else
    vim.notify("purrview: unknown action " .. action, vim.log.levels.ERROR)
  end
end, {
  nargs = "*",
  desc = "purrview minimap: toggle | open | close | compact | refresh | info",
  complete = function(lead, cmdline)
    local parts = vim.split(cmdline:sub(1, cmdline:len()), "%s+", { trimempty = true })
    if #parts >= 2 and parts[2] == "compact" and (cmdline:match("%s$") or #parts >= 3) then
      return vim.tbl_filter(function(a)
        return a:find(lead, 1, true) == 1
      end, compact_args)
    end
    return vim.tbl_filter(function(a)
      return a:find(lead, 1, true) == 1
    end, actions)
  end,
})
