if vim.g.loaded_nvimsql then
  return
end
vim.g.loaded_nvimsql = true

vim.api.nvim_create_user_command("SqlRun", function()
  require("nvimsql").run()
end, { desc = "Run all SQL blocks in the buffer" })
