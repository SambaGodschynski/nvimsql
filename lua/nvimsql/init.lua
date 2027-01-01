local M = {}

local function run(selection)
  require("nvimsql.runner").run(vim.api.nvim_get_current_buf(), selection)
end

---@param options table? see lua/nvimsql/config.lua for the defaults
function M.setup(options)
  local config = require("nvimsql.config")
  config.setup(options)
  local keymaps = config.options.keymaps
  if keymaps.run_all then
    vim.keymap.set("n", keymaps.run_all, "<Plug>(nvimsql-run-all)", { desc = "Run all SQL blocks" })
  end
  if keymaps.run_block then
    vim.keymap.set("n", keymaps.run_block, "<Plug>(nvimsql-run-block)", { desc = "Run the SQL block under the cursor" })
  end
  if keymaps.run_selection then
    vim.keymap.set("x", keymaps.run_selection, "<Plug>(nvimsql-run-selection)", { desc = "Run the selected SQL" })
  end
end

--- Run all SQL blocks in the current buffer.
function M.run()
  run()
end

--- Run the SQL block under the cursor.
function M.run_block()
  run({ block_at = vim.api.nvim_win_get_cursor(0)[1] - 1 })
end

--- Run the SQL in a range of lines, 1-based and inclusive.
function M.run_lines(first, last)
  run({ start = { first - 1, 0 }, ["end"] = { last - 1, vim.NIL } })
end

--- Run the current visual selection and leave visual mode.
function M.run_selection()
  local selection = require("nvimsql.buffer").visual_selection()
  if not selection then
    return vim.notify("nvimsql: select text with v or V", vim.log.levels.WARN)
  end
  vim.cmd.normal({ "\27", bang = true })
  run(selection)
end

--- Cancel the run in the current buffer.
function M.cancel()
  require("nvimsql.runner").cancel(vim.api.nvim_get_current_buf())
end

--- Remove the result tables below all SQL blocks in the current buffer.
function M.clear()
  require("nvimsql.buffer").clear_tables(vim.api.nvim_get_current_buf())
end

--- Forget all table and column names. They are loaded again when needed.
function M.refresh()
  require("nvimsql.completion").invalidate()
end

return M
