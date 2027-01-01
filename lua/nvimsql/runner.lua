--- Runs the SQL of a buffer and writes the results into it.
local buffer = require("nvimsql.buffer")
local client = require("nvimsql.client")
local config = require("nvimsql.config")

local M = {}

local running = {} ---@type table<integer, boolean>

local function notify(message, level)
  vim.notify("nvimsql: " .. message, level or vim.log.levels.INFO)
end

local function count(number, noun)
  return ("%d %s%s"):format(number, noun, number == 1 and "" or "s")
end

local function summary(stats)
  local parts = { count(stats.statements, "statement") }
  if stats.rows > 0 then
    parts[#parts + 1] = count(stats.rows, "row") .. (stats.truncated and " (truncated)" or "")
  end
  parts[#parts + 1] = stats.duration_ms .. " ms"
  return table.concat(parts, ", ")
end

---@param selection table? part of the text to run, see python/nvimsql/server.py
function M.run(bufnr, selection)
  if running[bufnr] then
    return notify("a run is already in progress", vim.log.levels.WARN)
  end
  if not vim.bo[bufnr].modifiable then
    return notify("buffer is not modifiable", vim.log.levels.ERROR)
  end
  if #config.options.connections == 0 then
    return notify("no connections configured", vim.log.levels.ERROR)
  end

  local marks = buffer.mark_fences(bufnr)
  local blocks = {} -- by block number: { mark, statements, tables }
  local stats = { statements = 0, rows = 0, duration_ms = 0, truncated = false }
  local last_error, lost_results
  local changed_schemas = {} -- by connection name
  local own_tick -- changedtick after our last edit

  local function write(block)
    if block.written or #block.tables == 0 then
      return
    end
    block.written = true
    local line = buffer.mark_line(bufnr, block.mark)
    if not line then
      lost_results = true
      return
    end
    vim.api.nvim_buf_call(bufnr, function()
      -- One undo for the whole run, unless the user changed something meanwhile.
      if own_tick == vim.b[bufnr].changedtick then
        pcall(vim.cmd.undojoin)
      end
      buffer.set_tables(bufnr, line, block.tables)
    end)
    own_tick = vim.b[bufnr].changedtick
  end

  local function finish(event)
    running[bufnr] = nil
    for name in pairs(changed_schemas) do
      require("nvimsql.completion").invalidate(name)
    end
    if vim.api.nvim_buf_is_loaded(bufnr) then
      for _, block in pairs(blocks) do
        write(block) -- blocks that were stopped halfway
      end
      buffer.clear_marks(bufnr, marks)
    end
    if event.event == "error" then
      notify(event.message, vim.log.levels.ERROR)
    elseif event.cancelled then
      notify("cancelled", vim.log.levels.WARN)
    elseif last_error then
      notify(last_error, vim.log.levels.ERROR)
    elseif stats.statements == 0 then
      notify("no SQL to run", vim.log.levels.WARN)
    else
      notify(summary(stats))
    end
    if lost_results then
      notify("some results were dropped because their SQL block was deleted", vim.log.levels.WARN)
    end
  end

  local function on_event(event)
    if event.event == "plan" then
      for _, block in ipairs(event.blocks) do
        blocks[block.block] = {
          mark = marks[block.end_line],
          statements = block.statements,
          connection = block.connection,
          tables = {},
        }
      end
    elseif event.event == "result" then
      stats.statements = stats.statements + 1
      stats.rows = stats.rows + (event.rows or 0)
      stats.duration_ms = stats.duration_ms + event.duration_ms
      stats.truncated = stats.truncated or event.truncated or false
      last_error = last_error or event.message
      local block = blocks[event.block]
      table.insert(block.tables, event.lines)
      if event.schema_changed then
        changed_schemas[block.connection] = true
      end
      if #block.tables == block.statements and vim.api.nvim_buf_is_loaded(bufnr) then
        write(block)
      end
    else
      finish(event)
    end
  end

  running[bufnr] = true
  client.request("run", {
    session = bufnr,
    connections = config.options.connections,
    text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n"),
    selection = selection,
    max_rows = config.options.max_rows,
    max_cell_width = config.options.max_cell_width,
    stop_on_error = config.options.stop_on_error,
  }, on_event)
end

function M.cancel(bufnr)
  if not running[bufnr] then
    return notify("nothing is running", vim.log.levels.WARN)
  end
  client.request("cancel", { session = bufnr })
end

function M.is_running(bufnr)
  return running[bufnr] == true
end

vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = vim.api.nvim_create_augroup("nvimsql", {}),
  desc = "Close the database connection of the buffer",
  callback = function(args)
    if client.is_running() then
      client.request("close_session", { session = args.buf })
    end
  end,
})

return M
