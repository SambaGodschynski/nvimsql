if vim.g.loaded_nvimsql then
  return
end
vim.g.loaded_nvimsql = true

vim.api.nvim_create_user_command("SqlRun", function(args)
  if args.range == 0 then
    require("nvimsql").run()
  else
    require("nvimsql").run_lines(args.line1, args.line2)
  end
end, { range = true, desc = "Run the SQL blocks in the buffer or in the given lines" })

vim.api.nvim_create_user_command("SqlCancel", function()
  require("nvimsql").cancel()
end, { desc = "Cancel the running SQL in the buffer" })

vim.api.nvim_create_user_command("SqlClear", function()
  require("nvimsql").clear()
end, { desc = "Remove all SQL result tables in the buffer" })

vim.api.nvim_create_user_command("SqlInstall", function()
  require("nvimsql.install").run()
end, { desc = "Set up or update the Python environment of nvimsql" })

vim.api.nvim_create_user_command("SqlRefresh", function()
  require("nvimsql").refresh()
end, { desc = "Reload table and column names for completion" })

vim.api.nvim_create_autocmd("InsertEnter", {
  group = vim.api.nvim_create_augroup("nvimsql_completion", {}),
  desc = "Set 'omnifunc' for SQL blocks",
  callback = function(args)
    require("nvimsql.completion").attach(args.buf)
  end,
})

vim.keymap.set("n", "<Plug>(nvimsql-run-all)", function()
  require("nvimsql").run()
end, { desc = "Run all SQL blocks" })

vim.keymap.set("n", "<Plug>(nvimsql-run-block)", function()
  require("nvimsql").run_block()
end, { desc = "Run the SQL block under the cursor" })

vim.keymap.set("x", "<Plug>(nvimsql-run-selection)", function()
  require("nvimsql").run_selection()
end, { desc = "Run the selected SQL" })
