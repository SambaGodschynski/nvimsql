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

vim.api.nvim_create_user_command("SqlInstall", function()
  require("nvimsql.install").run()
end, { desc = "Set up or update the Python environment of nvimsql" })

vim.keymap.set("n", "<Plug>(nvimsql-run-all)", function()
  require("nvimsql").run()
end, { desc = "Run all SQL blocks" })

vim.keymap.set("x", "<Plug>(nvimsql-run-selection)", function()
  require("nvimsql").run_selection()
end, { desc = "Run the selected SQL" })
