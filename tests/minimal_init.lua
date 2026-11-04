-- Minimal init for tests and manual runs. Start Neovim with --clean so no
-- user config or plugins load:  nvim --clean -u tests/minimal_init.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)
vim.opt.runtimepath:append(root .. "/deps/mini.nvim")
vim.o.swapfile = false
vim.o.shada = ""
vim.o.termguicolors = true
vim.cmd("runtime plugin/purrview.lua")
-- Extra per-run setup (integration scenarios, visual stills).
if vim.env.PURRVIEW_TEST_SETUP and vim.env.PURRVIEW_TEST_SETUP ~= "" then
  dofile(vim.env.PURRVIEW_TEST_SETUP)
end
