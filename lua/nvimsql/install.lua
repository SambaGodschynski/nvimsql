--- Sets up the Python environment. Must not require other nvimsql modules at
--- load time, see build.lua.
local M = {}

local ROOT = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")

local function venv_dir()
  return vim.fn.stdpath("data") .. "/nvimsql/venv"
end

function M.venv_python()
  return venv_dir() .. "/bin/python"
end

--- Run the commands one after another and stop at the first failure.
local function run_all(commands, callback, index)
  index = index or 1
  if not commands[index] then
    return callback()
  end
  local ok, message = pcall(vim.system, commands[index], { text = true }, function(result)
    vim.schedule(function()
      if result.code == 0 then
        return run_all(commands, callback, index + 1)
      end
      -- python -m venv prints its errors to stdout
      local output = vim.trim(result.stderr) ~= "" and result.stderr or result.stdout
      callback(vim.trim(output))
    end)
  end)
  if not ok then
    callback(message)
  end
end

---@param callback fun(success: boolean)?
function M.run(callback)
  local create = { "python3", "-m", "venv", venv_dir() }
  if vim.fn.executable(M.venv_python()) == 0 then
    table.insert(create, 4, "--clear") -- missing, or broken by a Python update
  end
  vim.notify("nvimsql: installing Python packages ...")
  run_all({
    create,
    { M.venv_python(), "-m", "pip", "install", "--disable-pip-version-check", "-r", ROOT .. "/requirements.txt" },
  }, function(message)
    if message then
      vim.notify("nvimsql: installation failed, only SQLite is available\n" .. message, vim.log.levels.ERROR)
    else
      vim.notify("nvimsql: Python packages installed")
      if package.loaded["nvimsql.client"] then
        package.loaded["nvimsql.client"].stop() -- the next run uses the new packages
      end
    end
    if callback then
      callback(message == nil)
    end
  end)
end

return M
