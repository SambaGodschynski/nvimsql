local M = {}

local function run(command, options)
  local ok, result = pcall(function()
    return vim.system(command, options):wait(30000)
  end)
  if not ok then
    return nil, result
  elseif result.code ~= 0 then
    return nil, vim.trim(result.stderr or "")
  end
  return result.stdout
end

function M.check()
  local health = vim.health
  local config = require("nvimsql.config")
  local connections = config.options.connections

  health.start("nvimsql")
  if vim.fn.has("nvim-0.10") == 1 then
    health.ok("Neovim " .. tostring(vim.version()))
  else
    health.error("Neovim 0.10 or later is required")
  end

  local python = config.python()
  local version, python_error = run({ python, "-c", "import sys; print('%d.%d.%d' % sys.version_info[:3])" })
  if not version then
    return health.error(("cannot run %s: %s"):format(python, python_error))
  end
  version = vim.trim(version)
  if vim.version.lt(version, "3.10") then
    return health.error(("Python 3.10 or later is required, %s is %s"):format(python, version))
  end
  health.ok(("Python %s (%s)"):format(version, python))

  local output, check_error = run({ python, "-m", "nvimsql.check" }, {
    env = require("nvimsql.client").environment(),
    stdin = #connections > 0 and vim.json.encode(connections) or "[]",
  })
  if not output then
    return health.error("the connection check failed: " .. check_error)
  end
  local result = vim.json.decode(output, { luanil = { object = true } })
  if result.psycopg then
    health.ok("psycopg " .. result.psycopg)
  else
    health.warn("psycopg is not installed, Postgres is not available", "Run :SqlInstall")
  end

  health.start("nvimsql: connections")
  if #connections == 0 then
    health.warn("no connections configured", "Call require('nvimsql').setup(), see :help nvimsql-setup")
  end
  for index, connection in ipairs(result.connections) do
    local message = connection.name .. (index == 1 and " (default)" or "") .. ": " .. connection.message
    if connection.ok then
      health.ok(message)
    else
      health.error(message)
    end
  end
end

return M
