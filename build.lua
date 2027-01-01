-- Started by lazy.nvim after installs and updates. The plugin may not be on
-- the runtimepath yet, so install.lua is loaded by its path.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local finished = false
dofile(root .. "/lua/nvimsql/install.lua").run(function()
  finished = true
end)
vim.wait(5 * 60 * 1000, function()
  return finished
end, 50)
