local M = {}

local defaults = {
  python = "python3",
  default_connection = nil, -- name of an entry in connections
  connections = {},
  max_rows = 100,
  max_cell_width = 80,
  stop_on_error = true,
}

local CONNECTION_COMMENT_LINES = 5

M.options = vim.deepcopy(defaults)

function M.setup(options)
  M.options = vim.tbl_deep_extend("force", defaults, options or {})
end

--- Find the connection for a buffer.
---@return table? connection, string? error
function M.connection(bufnr)
  local name = M.options.default_connection
  for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, CONNECTION_COMMENT_LINES, false)) do
    local match = line:match("^%s*<!%-%-%s*nvimsql:%s*(.-)%s*%-%->")
    if match then
      name = match
      break
    end
  end
  if not name then
    return nil, "no connection: add <!-- nvimsql: name --> at the top or set default_connection"
  end
  local connection = M.options.connections[name]
  if not connection then
    return nil, "unknown connection: " .. name
  end
  return connection
end

return M
