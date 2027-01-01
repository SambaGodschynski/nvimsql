local M = {}

---@param options table? see lua/nvimsql/config.lua for the defaults
function M.setup(options)
  require("nvimsql.config").setup(options)
end

--- Run all SQL blocks in the current buffer.
function M.run()
  require("nvimsql.runner").run(vim.api.nvim_get_current_buf())
end

return M
