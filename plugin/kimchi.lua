if vim.fn.has("nvim-0.8.0") ~= 1 then
  vim.api.nvim_err_writeln("kimchi.nvim requires Neovim >= 0.8.0")
  return
end

if vim.g.loaded_kimchi then
  return
end
vim.g.loaded_kimchi = 1

if vim.g.kimchi_auto_setup then
  vim.defer_fn(function()
    require("kimchi").setup(vim.g.kimchi_auto_setup)
  end, 0)
end
