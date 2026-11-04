if vim.g.loaded_purrview then
  return
end
vim.g.loaded_purrview = true

if vim.fn.has("nvim-0.12") ~= 1 then
  vim.api.nvim_echo({ { "purrview.nvim requires Neovim 0.12+", "WarningMsg" } }, true, {})
  return
end

local actions = { "toggle", "open", "close", "refresh", "info" }

vim.api.nvim_create_user_command("Purrview", function(args)
  local purrview = require("purrview")
  local action = args.fargs[1] or "toggle"
  if action == "info" then
    print(vim.inspect(purrview.info(0) or purrview.info()))
  elseif purrview[action] then
    purrview[action](0)
  else
    vim.notify("purrview: unknown action " .. action, vim.log.levels.ERROR)
  end
end, {
  nargs = "?",
  desc = "purrview minimap: toggle | open | close | refresh | info",
  complete = function(lead)
    return vim.tbl_filter(function(a)
      return a:find(lead, 1, true) == 1
    end, actions)
  end,
})
