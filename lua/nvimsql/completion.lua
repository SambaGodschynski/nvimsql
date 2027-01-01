--- Omni completion for table, view, function and column names in SQL blocks.
local buffer = require("nvimsql.buffer")
local client = require("nvimsql.client")
local config = require("nvimsql.config")

local M = {}

local OMNIFUNC = "v:lua.require'nvimsql.completion'.omnifunc"
local WORD = "[%w_$\128-\255]" -- includes all bytes of non-ASCII characters

-- Words that may follow a table name but are not an alias.
local NOT_AN_ALIAS = {}
for word in
  ([[WHERE ON USING JOIN INNER LEFT RIGHT FULL OUTER CROSS NATURAL LATERAL SET VALUES SELECT DEFAULT GROUP ORDER
  HAVING LIMIT OFFSET FETCH FOR WINDOW UNION INTERSECT EXCEPT RETURNING FROM AND OR NOT IN IS LIKE ILIKE BETWEEN
  CASE WHEN THEN ELSE END ASC DESC ADD DROP ALTER RENAME TO CASCADE RESTRICT INDEXED TABLESAMPLE WITH]]):gmatch("%S+")
do
  NOT_AN_ALIAS[word] = true
end

local BEFORE_TABLE = { FROM = true, JOIN = true, INTO = true, UPDATE = true, TABLE = true }

local schemas = {} ---@type table<string, { connection: table, schema: table? }>
local previous = {} ---@type table<integer, string> original omnifunc by buffer
local context ---@type table? set by the first call of omnifunc for the second one

local function notify(message, level)
  vim.notify("nvimsql: " .. message, level)
end

--- Forget the schema of a connection, or of all connections.
function M.invalidate(name)
  if name then
    schemas[name] = nil
  else
    schemas = {}
  end
end

--- Return the schema, or load it in the background and then call on_loaded.
local function get_schema(connection, on_loaded)
  local entry = schemas[connection.name]
  if entry and entry.connection == connection then
    return entry.schema
  end
  entry = { connection = connection }
  schemas[connection.name] = entry
  client.request("schema", { connection = connection }, function(event)
    if event.event == "done" then
      entry.schema = event.schema
      on_loaded()
    else
      if schemas[connection.name] == entry then
        schemas[connection.name] = nil
      end
      notify(event.message, vim.log.levels.ERROR)
    end
  end)
end

--- Split SQL into names and single symbols. Strings and comments are dropped.
---@return { name: string?, word: string?, symbol: string? }[]
local function tokenize(sql)
  local tokens = {}
  local position = 1
  while position <= #sql do
    local function take(pattern)
      local _, last, capture = sql:find("^" .. pattern, position)
      if last then
        position = last + 1
        return capture or true
      end
    end
    if take("%s+") or take("%-%-[^\n]*") or take("/%*.-%*/") or take("'[^']*'?") then
      -- skipped
    else
      local quoted = take('"([^"]*)"')
      local word = not quoted and take("(" .. WORD .. "+)")
      if quoted or word then
        tokens[#tokens + 1] = { name = (quoted or word):lower(), word = word and word:upper() }
      else
        tokens[#tokens + 1] = { symbol = sql:sub(position, position) }
        position = position + 1
      end
    end
  end
  return tokens
end

local function find_table(schema, name, schema_name)
  local found
  for _, item in ipairs(schema.tables) do
    if item.name:lower() == name and (not schema_name or item.schema:lower() == schema_name) then
      if schema_name or item.visible then
        return item
      end
      found = found or item
    end
  end
  return found
end

--- Tables mentioned in the SQL, in order and by name or alias.
local function used_tables(schema, sql)
  local tokens = tokenize(sql)
  local list, by_name = {}, {}
  local index = 1
  while index <= #tokens do
    local token, after = tokens[index], index + 1
    local item
    if token.name and (tokens[after] or {}).symbol == "." and (tokens[after + 1] or {}).name then
      item = find_table(schema, tokens[after + 1].name, token.name)
      after = after + 2
    elseif token.name and (tokens[index - 1] or {}).symbol ~= "." then
      item = find_table(schema, token.name)
    end
    if item then
      if not vim.list_contains(list, item) then
        list[#list + 1] = item
      end
      by_name[item.name:lower()] = by_name[item.name:lower()] or item
      if (tokens[after] or {}).word == "AS" then
        after = after + 1
      end
      local alias = tokens[after]
      if alias and alias.name and not NOT_AN_ALIAS[alias.word or ""] then
        by_name[alias.name] = item
      end
    end
    index = index + 1
  end
  return list, by_name
end

--- The statement around the cursor. Semicolons in strings are not recognized.
local function current_statement(before, after)
  return (before:match("[^;]*$")) .. (after:match("^[^;]*"))
end

local function connection_for(lines)
  local connections = config.options.connections
  local name
  for _, line in ipairs(lines) do
    name = line:match("^%s*%-%-%s*[dD][bB]:%s*(.-)%s*$")
    if name or (line:find("%S") and not line:find("^%s*%-%-")) then
      break
    end
  end
  if not name then
    return connections[1], "no connections configured"
  end
  for _, connection in ipairs(connections) do
    if connection.name == name then
      return connection
    end
  end
  return nil, "unknown connection: " .. name
end

--- All names that fit the position, not yet filtered by the typed prefix.
local function collect(schema, before, after)
  local items, seen = {}, {}
  local function add(object, kind, menu, word)
    word = word or object.word
    if not seen[word] then
      seen[word] = true
      items[#items + 1] = { name = object.name, word = word, kind = kind, menu = menu }
    end
  end
  local function add_columns(item)
    for _, column in ipairs(item.columns) do
      add(column, "c", item.name .. " " .. column.type)
    end
  end
  local function add_objects(schema_name)
    for _, list in ipairs({ schema.tables, schema.functions }) do
      for _, object in ipairs(list) do
        if not schema_name or object.schema:lower() == schema_name then
          local word = (schema_name or object.visible) and object.word or (object.schema_word .. "." .. object.word)
          add(object, object.kind:sub(1, 1), object.kind .. " " .. (object.arguments or ""), word)
        end
      end
    end
  end

  local used, by_name = used_tables(schema, current_statement(before, after))
  local qualifier = before:match('"([^"]*)"%.$') or before:match("(" .. WORD .. "+)%.$")
  if qualifier then
    qualifier = qualifier:lower()
    local item = by_name[qualifier] or find_table(schema, qualifier)
    if item then
      add_columns(item)
    else
      add_objects(qualifier)
    end
    return items
  end

  local tokens = tokenize(before)
  if #tokens > 0 and BEFORE_TABLE[tokens[#tokens].word or ""] then
    add_objects()
    return items
  end
  vim.iter(used):each(add_columns)
  add_objects()
  vim.iter(schema.tables):each(add_columns)
  return items
end

--- Call omni completion again if the user is still waiting at the same place.
local function retry_at(bufnr, position)
  return function()
    if
      vim.api.nvim_get_current_buf() == bufnr
      and vim.fn.mode() == "i"
      and vim.deep_equal(vim.api.nvim_win_get_cursor(0), position)
    then
      vim.api.nvim_feedkeys(vim.keycode("<C-x><C-o>"), "n", false)
    end
  end
end

--- First call: find the start of the word and collect what fits there.
local function prepare(bufnr, block)
  local position = vim.api.nvim_win_get_cursor(0)
  local row, column = position[1] - 1, position[2]
  local lines = vim.api.nvim_buf_get_lines(bufnr, block.first + 1, block.last or -1, false)
  local connection, problem = connection_for(lines)
  if not connection then
    notify(problem, vim.log.levels.ERROR)
    return -3
  end
  local schema = get_schema(connection, retry_at(bufnr, position))
  if not schema then
    return -3
  end

  local index = row - block.first
  local line = lines[index]
  local start = line:sub(1, column):find('"?' .. WORD .. "*$") - 1
  local before = table.concat(vim.list_slice(lines, 1, index - 1), "\n") .. "\n" .. line:sub(1, start)
  local after = line:sub(start + 1) .. "\n" .. table.concat(vim.list_slice(lines, index + 1), "\n")
  context = { items = collect(schema, before, after) }
  return start
end

--- Second call: filter by the typed prefix.
local function matches(base)
  local quoted = base:sub(1, 1) == '"'
  local prefix = (quoted and base:sub(2) or base):lower()
  local result = {}
  for _, item in ipairs(context.items) do
    local name_matches = vim.startswith(item.name:lower(), prefix)
    if name_matches or vim.startswith(item.word:lower(), prefix) then
      local word = item.word
      if quoted and not word:find('"', 1, true) then
        word = '"' .. word .. '"'
      end
      result[#result + 1] = { word = word, kind = item.kind, menu = item.menu, icase = 1 }
    end
  end
  return result
end

local function block_at_cursor(bufnr)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  for _, block in ipairs(buffer.sql_blocks(bufnr)) do
    if row > block.first and (not block.last or row < block.last) then
      return block
    end
  end
end

function M.omnifunc(findstart, base)
  local bufnr = vim.api.nvim_get_current_buf()
  if findstart == 1 then
    context = nil
    local block = block_at_cursor(bufnr)
    if block then
      return prepare(bufnr, block)
    end
  elseif context then
    return matches(base)
  end
  -- Outside of SQL blocks the original function is used.
  local original = previous[bufnr]
  if not original or original == "" then
    return findstart == 1 and -3 or {}
  end
  return vim.api.nvim_eval(("%s(%d, %s)"):format(original, findstart, vim.fn.string(base)))
end

--- Set 'omnifunc' in buffers that are likely to contain SQL blocks. Called when
--- insert mode starts, because filetype plugins have set theirs by then.
function M.attach(bufnr)
  local options = vim.bo[bufnr]
  if not config.options.completion or options.buftype ~= "" or options.omnifunc == OMNIFUNC then
    return
  end
  if options.filetype == "" or options.filetype == "markdown" or #buffer.sql_blocks(bufnr) > 0 then
    previous[bufnr] = options.omnifunc
    options.omnifunc = OMNIFUNC
  end
end

return M
