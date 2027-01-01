--- Starts the Python process and talks to it, one JSON message per line.
local config = require("nvimsql.config")

local M = {}

local PYTHON_DIR = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h") .. "/python"

local process ---@type vim.SystemObj?
local handlers = {} ---@type table<integer, fun(event: table)>
local next_id = 0

local function fail_all(message)
  local pending = handlers
  handlers = {}
  for _, handler in pairs(pending) do
    handler({ event = "error", message = message })
  end
end

local function dispatch(line)
  local ok, event = pcall(vim.json.decode, line, { luanil = { object = true } })
  if not ok then
    return fail_all("invalid message from Python: " .. line)
  end
  if not event.id then -- the request could not be read at all
    return fail_all(event.message)
  end
  local handler = handlers[event.id]
  if event.event == "done" or event.event == "error" then
    handlers[event.id] = nil
  end
  if handler then
    handler(event)
  end
end

--- Environment in which Python finds the nvimsql package.
function M.environment()
  local inherited = vim.env.PYTHONPATH
  if inherited and inherited ~= "" then
    return { PYTHONPATH = PYTHON_DIR .. ":" .. inherited }
  end
  return { PYTHONPATH = PYTHON_DIR }
end

local function start()
  local this ---@type vim.SystemObj
  local stdout, stderr = "", ""
  this = vim.system({ config.python(), "-m", "nvimsql" }, {
    stdin = true,
    env = M.environment(),
    stdout = function(_, data)
      stdout = stdout .. (data or "")
      local lines = vim.split(stdout, "\n", { plain = true })
      stdout = table.remove(lines)
      if #lines > 0 then
        vim.schedule(function()
          vim.iter(lines):each(dispatch)
        end)
      end
    end,
    stderr = function(_, data)
      stderr = (stderr .. (data or "")):sub(-2000)
    end,
  }, function(result)
    vim.schedule(function()
      if process == this then
        process = nil
        local reason = vim.trim(stderr):match("[^\n]*$")
        fail_all(("Python process ended with code %d: %s"):format(result.code, reason))
      end
    end)
  end)
  process = this
end

--- Send a request. The handler gets every event; the last one is "done" or "error".
---@param handler fun(event: table)?
function M.request(method, params, handler)
  if not process then
    local ok, message = pcall(start)
    if not ok then
      if handler then
        handler({ event = "error", message = "cannot start Python: " .. message })
      end
      return
    end
  end
  next_id = next_id + 1
  handlers[next_id] = handler
  process:write(vim.json.encode({ id = next_id, method = method, params = params }) .. "\n")
end

--- Stop the process. It is started again with the next request.
function M.stop()
  local old = process
  if old then
    process = nil
    fail_all("Python was restarted")
    old:write(nil) -- end of input, the process closes its connections and exits
  end
end

function M.is_running()
  return process ~= nil
end

return M
