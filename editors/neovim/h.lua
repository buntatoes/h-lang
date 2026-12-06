-- Neovim integration for H (.hln): filetype detection, hl-lsp, and hlfmt.
-- Drop into ~/.config/nvim/after/plugin/h.lua or require() from init.lua.

vim.filetype.add({
  extension = {
    hln = "h",
  },
})

vim.api.nvim_create_autocmd("FileType", {
  pattern = "h",
  callback = function(args)
    vim.bo[args.buf].commentstring = "# %s"
    vim.bo[args.buf].shiftwidth = 2
    vim.bo[args.buf].tabstop = 2
    vim.bo[args.buf].expandtab = true

    if vim.fn.executable("hl-lsp") == 1 then
      vim.lsp.start({
        name = "hl-lsp",
        cmd = { "hl-lsp" },
        root_dir = vim.fs.root(args.buf, { "h.toml", ".git" }) or vim.fn.getcwd(),
      })
    end
  end,
})

vim.api.nvim_create_user_command("HFormat", function()
  if vim.fn.executable("hlfmt") ~= 1 then
    vim.notify("hlfmt not found in PATH", vim.log.levels.ERROR)
    return
  end
  local path = vim.api.nvim_buf_get_name(0)
  if path == "" then
    return
  end
  vim.cmd("write")
  vim.fn.system({ "hlfmt", "--write", path })
  vim.cmd("edit!")
end, {})
