--- Finds and replaces result tables and keeps track of SQL blocks while the
--- user is typing. All line numbers are 0-based.
local M = {}

local namespace = vim.api.nvim_create_namespace("nvimsql")

--- Mark every line that may be a closing fence, before the text is sent away.
--- This way no position gets lost, no matter when the answer arrives.
---@return table<integer, integer> marks extmark id by line
function M.mark_fences(bufnr)
  local marks = {}
  for index, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    if line:match("^%s*```") or line:match("^%s*~~~") then
      marks[index - 1] = vim.api.nvim_buf_set_extmark(bufnr, namespace, index - 1, 0, {
        end_col = #line,
        invalidate = true,
        undo_restore = false,
      })
    end
  end
  return marks
end

function M.clear_marks(bufnr, marks)
  for _, mark in pairs(marks) do
    vim.api.nvim_buf_del_extmark(bufnr, namespace, mark)
  end
end

--- Current line of a marked fence, or nil if the fence was deleted.
function M.mark_line(bufnr, mark)
  local position = vim.api.nvim_buf_get_extmark_by_id(bufnr, namespace, mark, { details = true })
  if position[1] and not position[3].invalid then
    return position[1]
  end
end

--- The visual selection in the form the Python side expects, or nil if the
--- selection is blockwise. Only works in visual mode.
function M.visual_selection()
  local mode = vim.fn.mode()
  local first, last = vim.fn.getpos("v"), vim.fn.getpos(".")
  if first[2] > last[2] or (first[2] == last[2] and first[3] > last[3]) then
    first, last = last, first
  end
  if mode == "V" then
    return { start = { first[2] - 1, 0 }, ["end"] = { last[2] - 1, vim.NIL } }
  elseif mode ~= "v" then
    return nil
  end
  local end_column = last[3] - 1
  if vim.o.selection ~= "exclusive" then
    local line = vim.fn.getline(last[2])
    if last[3] <= #line then -- include all bytes of the last character
      end_column = last[3] + vim.str_utf_end(line, last[3])
    end
  end
  return { start = { first[2] - 1, first[3] - 1 }, ["end"] = { last[2] - 1, end_column } }
end

local function is_row(line)
  return line ~= nil and line:match("^%s*|") ~= nil
end

local function is_separator(line)
  return is_row(line) and line:match("^[%s:|-]+$") ~= nil and line:find("-", 1, true) ~= nil
end

--- End (exclusive) of the tables directly below a fence. Returns the line
--- after the fence if there are none.
function M.tables_end(bufnr, fence_line)
  local function get(line)
    return vim.api.nvim_buf_get_lines(bufnr, line, line + 1, false)[1]
  end
  local result = fence_line + 1
  local line = result
  while true do
    while get(line) and get(line):match("^%s*$") do
      line = line + 1
    end
    if not (is_row(get(line)) and is_separator(get(line + 1))) then
      return result
    end
    while is_row(get(line)) do
      line = line + 1
    end
    result = line
  end
end

--- Replace the tables below a fence.
---@param tables string[][]
function M.set_tables(bufnr, fence_line, tables)
  local first, last = fence_line + 1, M.tables_end(bufnr, fence_line)
  local lines = {}
  for _, table_lines in ipairs(tables) do
    lines[#lines + 1] = ""
    vim.list_extend(lines, table_lines)
  end
  local following = vim.api.nvim_buf_get_lines(bufnr, last, last + 1, false)[1]
  if following and not following:match("^%s*$") then
    lines[#lines + 1] = "" -- otherwise the text would become a table row
  end
  if not vim.deep_equal(lines, vim.api.nvim_buf_get_lines(bufnr, first, last, false)) then
    vim.api.nvim_buf_set_lines(bufnr, first, last, false, lines)
  end
end

--- Lines with the fences of all SQL blocks. Follows the same rules as
--- find_blocks in python/nvimsql/markdown.py, but the last block may be open.
---@return { first: integer, last: integer? }[]
function M.sql_blocks(bufnr)
  local result = {}
  local fence, is_sql
  for index, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    local text = vim.trim(line)
    local marker = text:match("^```+") or text:match("^~~~+")
    if fence then
      if marker == text and marker:sub(1, 1) == fence:sub(1, 1) and #marker >= #fence then
        if is_sql then
          result[#result].last = index - 1
        end
        fence = nil
      end
    elseif marker then
      local info = text:sub(#marker + 1)
      if marker:sub(1, 1) == "~" or not info:find("`", 1, true) then
        fence = marker
        is_sql = (info:match("%S+") or ""):lower() == "sql"
        if is_sql then
          result[#result + 1] = { first = index - 1 }
        end
      end
    end
  end
  return result
end

function M.clear_tables(bufnr)
  local blocks = M.sql_blocks(bufnr)
  for index = #blocks, 1, -1 do -- from the bottom, so that the other lines stay valid
    local last = blocks[index].last
    if last and M.tables_end(bufnr, last) > last + 1 then
      M.set_tables(bufnr, last, {})
    end
  end
end

return M
