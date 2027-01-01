local M = {}

local defaults = {
  python = nil, -- default: the venv from :SqlInstall, otherwise python3
  connections = {}, -- list of { name = ..., driver = ..., ... }, the first one is the default
  keymaps = { run_all = nil, run_block = nil, run_selection = nil },
  max_rows = 100,
  max_cell_width = 80,
  stop_on_error = true,
  completion = true, -- set 'omnifunc' for SQL blocks
}

-- Listed separately, because options without a default do not show up above.
local option_names = vim.list_extend({ "python" }, vim.tbl_keys(defaults))
local keymap_names = { "run_all", "run_block", "run_selection" }

M.options = vim.deepcopy(defaults)

local function check_names(given, allowed, prefix)
  for name in pairs(given) do
    if not vim.list_contains(allowed, name) then
      error(("nvimsql: unknown option: %s%s"):format(prefix, name), 0)
    end
  end
end

local function check_connections(connections)
  if not vim.islist(connections) then
    error("nvimsql: connections must be a list: { { name = ..., driver = ... }, ... }", 0)
  end
  local seen = {}
  for index, connection in ipairs(connections) do
    local name = connection.name
    if type(name) ~= "string" or name == "" or name ~= vim.trim(name) then
      error(("nvimsql: connection %d needs a name"):format(index), 0)
    elseif seen[name] then
      error("nvimsql: duplicate connection name: " .. name, 0)
    end
    seen[name] = true
  end
end

function M.setup(options)
  options = options or {}
  check_names(options, option_names, "")
  check_names(options.keymaps or {}, keymap_names, "keymaps.")
  check_connections(options.connections or {})
  M.options = vim.tbl_deep_extend("force", defaults, options)
end

function M.python()
  if M.options.python then
    return vim.fn.expand(M.options.python)
  end
  local venv_python = require("nvimsql.install").venv_python()
  return vim.fn.executable(venv_python) == 1 and venv_python or "python3"
end

return M
