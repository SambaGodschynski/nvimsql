-- Run with: nvim --clean --headless -l tests/lua/run.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.runtimepath:prepend(root)
vim.cmd.runtime("plugin/nvimsql.lua")

local nvimsql = require("nvimsql")
local runner = require("nvimsql.runner")
local messages = {}
vim.notify = function(message)
  messages[#messages + 1] = message
end

local SLOW = "WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n LIMIT 2000000)"
  .. " SELECT count(*) AS slow FROM n;"

local function equal(expected, actual)
  if not vim.deep_equal(expected, actual) then
    error(("expected %s\ngot %s"):format(vim.inspect(expected), vim.inspect(actual)), 2)
  end
end

local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function document(text)
  vim.cmd("enew!")
  vim.bo.undolevels = -1 -- loading the document is not part of the undo history
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, "\n"))
  vim.bo.undolevels = 1000
end

local function wait()
  local buffer = vim.api.nvim_get_current_buf()
  assert(vim.wait(10000, function()
    return not runner.is_running(buffer)
  end, 5), "timeout")
end

local function run()
  messages = {}
  vim.cmd.SqlRun()
  wait()
end

local function setup(options)
  nvimsql.setup(vim.tbl_extend("force", {
    connections = {
      { name = "memory", driver = "sqlite", path = ":memory:" },
      { name = "other", driver = "sqlite", path = ":memory:" },
      { name = "missing", driver = "sqlite", path = "/missing.db" },
    },
  }, options or {}))
end

local tests = {}

function tests.inserts_and_replaces_tables()
  document("# T\n```sql\nSELECT 1 AS a; SELECT 2 AS b;\n```\ntext\n```sql\nSELECT 3 AS c;\n```")
  run()
  local expected = vim.split(
    "# T\n```sql\nSELECT 1 AS a; SELECT 2 AS b;\n```\n\n| a   |\n|-----|\n| 1   |\n\n| b   |\n|-----|\n| 2   |\n\n"
      .. "text\n```sql\nSELECT 3 AS c;\n```\n\n| c   |\n|-----|\n| 3   |",
    "\n"
  )
  equal(expected, lines())
  assert(messages[1]:match("^nvimsql: 3 statements, 3 rows, %d+ ms$"), messages[1])
  run()
  equal(expected, lines())
end

function tests.replaces_only_tables_directly_below()
  document("```sql\nSELECT 1 AS a;\n```\n\n\n| old |\n|---|\n| x |\n\n| old |\n|---|\n\nmine:\n\n| b |\n|---|")
  run()
  equal(
    vim.split("```sql\nSELECT 1 AS a;\n```\n\n| a   |\n|-----|\n| 1   |\n\nmine:\n\n| b |\n|---|", "\n"),
    lines()
  )
end

function tests.indented_block()
  document("- x\n    ```sql\n    SELECT 1 AS a;\n    ```\n- y")
  run()
  local expected =
    vim.split("- x\n    ```sql\n    SELECT 1 AS a;\n    ```\n\n    | a   |\n    |-----|\n    | 1   |\n\n- y", "\n")
  equal(expected, lines())
  run()
  equal(expected, lines())
end

function tests.one_undo_for_the_whole_run()
  local text = "```sql\nSELECT 1;\n```\n\n```sql\nSELECT 2;\n```\n\n```sql\nSELECT 3;\n```"
  document(text)
  run()
  assert(#lines() > 20)
  vim.cmd("silent undo")
  equal(vim.split(text, "\n"), lines())
end

function tests.typing_during_a_run()
  document("```sql\n" .. SLOW .. "\n```\nend")
  vim.cmd.SqlRun()
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "new", "lines" })
  messages = {}
  vim.cmd.SqlRun()
  equal({ "nvimsql: a run is already in progress" }, messages)
  wait()
  equal({ "new", "lines", "```sql", SLOW, "```", "", "| slow    |" }, vim.list_slice(lines(), 1, 7))
end

function tests.block_deleted_during_a_run()
  document("```sql\n" .. SLOW .. "\n```\nend")
  messages = {}
  vim.cmd.SqlRun()
  vim.api.nvim_buf_set_lines(0, 0, 3, false, {})
  wait()
  equal({ "end" }, lines())
  assert(messages[2]:find("dropped"), messages[2])
end

function tests.writes_to_hidden_buffer_and_survives_wipeout()
  document("```sql\n" .. SLOW .. "\n```")
  local buffer = vim.api.nvim_get_current_buf()
  vim.cmd.SqlRun()
  vim.bo.bufhidden = "hide"
  vim.cmd("enew!")
  assert(vim.wait(10000, function()
    return not runner.is_running(buffer)
  end, 5))
  equal("| slow    |", vim.api.nvim_buf_get_lines(buffer, 4, 5, false)[1])
  equal({ "" }, lines())

  document("```sql\n" .. SLOW .. "\n```")
  buffer = vim.api.nvim_get_current_buf()
  vim.cmd.SqlRun()
  vim.cmd("bwipeout!")
  assert(vim.wait(10000, function()
    return not runner.is_running(buffer)
  end, 5))
end

function tests.errors()
  document("```sql\nSELECT 1; SELECT * FROM nope; SELECT 2;\n```")
  run()
  equal({ "nvimsql: no such table: nope" }, messages)
  equal("| no such table: nope |", lines()[#lines()])

  document("```sql\n-- db: missing\nSELECT 1;\n```")
  run()
  assert(messages[1]:find("missing: database not found"), messages[1])
  equal(4, #lines())

  document("```sql\n-- db: nope\nSELECT 1;\n```")
  run()
  equal({ "nvimsql: unknown connection: nope (available: memory, other, missing)" }, messages)

  document("```sql\nSELECT 1;")
  run()
  assert(messages[1]:find("no closing fence"), messages[1])

  document("just text")
  run()
  equal({ "nvimsql: no SQL to run" }, messages)
end

function tests.connection_state_is_kept_per_buffer()
  document("```sql\nCREATE TABLE t (x);\n```")
  run()
  vim.api.nvim_buf_set_lines(0, 1, 2, false, { "SELECT * FROM t;" })
  run()
  equal({ "nvimsql: 1 statement, " }, { (messages[1]:gsub("%d+ ms$", "")) })
  document("```sql\nSELECT * FROM t;\n```")
  run()
  equal({ "nvimsql: no such table: t" }, messages)
end

local function keys(text)
  messages = {}
  vim.api.nvim_feedkeys(vim.keycode(text), "xt", false)
  wait()
end

local function results()
  return vim.tbl_filter(function(line)
    return line:match("^%s*| %S") ~= nil
  end, lines())
end

local TWO_BLOCKS = "```sql\nSELECT 1 AS a; SELECT 'ä' AS b;\n```\ntext\n```sql\nSELECT 3 AS c;\nSELECT 4 AS d;\n```"

function tests.characterwise_selection()
  setup({ keymaps = { run_all = "<Space>a", run_selection = "<Space>s" } })
  document(TWO_BLOCKS)
  keys("2G0vt;<Space>s")
  equal({ "| a   |", "| 1   |" }, results())
  equal("n", vim.fn.mode())

  -- Backwards, ending on a character with two bytes.
  document(TWO_BLOCKS)
  keys("2G0fävF;l<Space>s")
  assert(messages[1]:find("unrecognized token"), messages[1]) -- SELECT 'ä without the quote

  document(TWO_BLOCKS)
  keys("2G0f;lv6G$<Space>s")
  equal({ "| b   |", "| ä   |", "| c   |", "| 3   |" }, results())

  keys("<Space>a")
  equal(8, #results())
  setup()
end

function tests.exclusive_selection()
  setup({ keymaps = { run_selection = "<Space>s" } })
  vim.o.selection = "exclusive"
  document(TWO_BLOCKS)
  keys("2G0vf;<Space>s")
  vim.o.selection = "inclusive"
  equal({ "| a   |", "| 1   |" }, results())
  setup()
end

function tests.linewise_and_blockwise_selection()
  setup({ keymaps = { run_selection = "<Space>s" } })
  document(TWO_BLOCKS)
  keys("7GV<Space>s")
  equal({ "| d   |", "| 4   |" }, results())
  document(TWO_BLOCKS)
  keys("2G<C-v>l<Space>s<Esc>")
  equal({ "nvimsql: select text with v or V" }, messages)
  equal({}, results())
  setup()
end

function tests.range_command()
  document(TWO_BLOCKS)
  messages = {}
  vim.cmd("6,7SqlRun")
  wait()
  equal({ "| c   |", "| 3   |", "| d   |", "| 4   |" }, results())
  -- A partial run replaces all tables of the block.
  vim.cmd("6SqlRun")
  wait()
  equal({ "| c   |", "| 3   |" }, results())
end

function tests.python_interpreter()
  local config = require("nvimsql.config")
  local data_home = vim.env.XDG_DATA_HOME
  vim.env.XDG_DATA_HOME = vim.fn.tempname()
  equal("python3", config.python())
  local venv_python = require("nvimsql.install").venv_python()
  vim.fn.mkdir(vim.fs.dirname(venv_python), "p")
  vim.uv.fs_symlink(vim.fn.exepath("python3"), venv_python)
  equal(venv_python, config.python())
  setup({ python = "~/py" })
  equal(vim.fn.expand("~/py"), config.python())
  setup()
  vim.env.XDG_DATA_HOME = data_home
end

function tests.restarts_after_stop()
  document("```sql\nSELECT 1 AS a;\n```")
  require("nvimsql.client").stop()
  run()
  assert(messages[1]:find("1 statement"), messages[1])
end

function tests.connection_per_block()
  document("```sql\nCREATE TABLE t (x);\n```\n```sql\n-- db: other\nSELECT * FROM t;\n```")
  run()
  equal({ "nvimsql: no such table: t" }, messages)
  equal({ "| status |", "| OK     |", "| error            |", "| no such table: t |" }, results())
end

function tests.invalid_connections_are_rejected()
  local function message(connections)
    return select(2, pcall(nvimsql.setup, { connections = connections }))
  end
  assert(message({ dev = { driver = "sqlite" } }):find("must be a list"))
  equal("nvimsql: connection 1 needs a name", message({ { driver = "sqlite" } }))
  equal("nvimsql: duplicate connection name: a", message({ { name = "a" }, { name = "a" } }))
  nvimsql.setup()
  document("```sql\nSELECT 1;\n```")
  run()
  equal({ "nvimsql: no connections configured" }, messages)
  setup()
end

function tests.block_under_the_cursor()
  setup({ keymaps = { run_block = "<Space>b" } })
  for _, line in ipairs({ 5, 7, 8 }) do
    document(TWO_BLOCKS)
    keys(line .. "G<Space>b")
    equal({ "| c   |", "| 3   |", "| d   |", "| 4   |" }, results())
  end
  document(TWO_BLOCKS)
  keys("4G<Space>b")
  equal({ "nvimsql: no SQL to run" }, messages)
  setup()
end

function tests.cancel()
  document("```sql\n" .. SLOW:gsub("2000000", "2000000000") .. "\n```")
  messages = {}
  vim.cmd.SqlCancel()
  equal({ "nvimsql: nothing is running" }, messages)
  messages = {}
  vim.cmd.SqlRun()
  vim.wait(200)
  vim.cmd.SqlCancel()
  wait()
  equal({ "nvimsql: cancelled" }, messages)
end

function tests.clear()
  local text = "```sql\nSELECT 1;\n```\ntext\n~~~sql\nSELECT 2;\n~~~\n\nmine:\n\n| a |\n|---|\n\n"
    .. "````md\n```sql\n```\n\n| b |\n|---|\n````\n```lua\n```\n\n| c |\n|---|"
  document(text)
  run()
  assert(#lines() > #vim.split(text, "\n"))
  vim.cmd.SqlClear()
  -- The blank line that separated the first table from the text stays.
  equal(vim.split((text:gsub("```\ntext", "```\n\ntext")), "\n"), lines())
  local tick = vim.b.changedtick
  vim.cmd.SqlClear()
  equal(tick, vim.b.changedtick)
end

function tests.health()
  setup()
  vim.cmd("checkhealth nvimsql")
  local report = table.concat(lines(), "\n")
  vim.cmd("bwipeout!")
  for _, expected in ipairs({ "Python 3", "memory (default): connected", "missing: database not found" }) do
    assert(report:find(expected, 1, true), report)
  end
end

--- Complete at the "|" in the SQL and return the offered words.
local function complete(sql, fence)
  local completion = require("nvimsql.completion")
  document((fence or "```sql") .. "\n" .. sql .. "\n```")
  vim.o.virtualedit = "all"
  for index, line in ipairs(lines()) do
    local column = line:find("|", 1, true)
    if column then
      vim.api.nvim_buf_set_lines(0, index - 1, index, false, { (line:gsub("|", "", 1)) })
      vim.api.nvim_win_set_cursor(0, { index, column - 1 })
    end
  end
  local start = completion.omnifunc(1, "")
  if start < 0 then
    return start
  end
  local cursor = vim.api.nvim_win_get_cursor(0)
  local base = vim.api.nvim_get_current_line():sub(start + 1, cursor[2])
  return vim.tbl_map(function(item)
    return item.word
  end, completion.omnifunc(0, base))
end

function tests.completion()
  local path = vim.fn.tempname()
  local file = { name = "file", driver = "sqlite", path = path, create = true }
  nvimsql.setup({ connections = { file, { name = "gone", driver = "sqlite", path = "/gone.db" } } })
  document("```sql\nCREATE TABLE orders (id int, total int, \"order\" int);\n"
    .. "CREATE TABLE users (id int, name text);\nCREATE VIEW old_orders AS SELECT id AS old_id FROM orders;\n```")
  run()

  equal(-3, complete("SELECT |")) -- starts loading
  assert(vim.wait(5000, function()
    return complete("SELECT |") ~= -3
  end, 20))
  equal({ "old_orders", "orders", "users" }, complete("SELECT * FROM |"))
  equal({ "orders" }, complete("SELECT * FROM OR|"))
  equal({ "id", "total", '"order"' }, complete("SELECT orders.|"))
  equal({ "total" }, complete("SELECT o.t| FROM orders AS o"))
  equal({ "id", "name" }, complete("SELECT *\nFROM orders o, users u\nWHERE u.|"))
  equal({ "id", "name" }, complete("SELECT 1 FROM orders x; SELECT x.| FROM main.users x; SELECT 1"))
  equal({ "id", "name", "old_orders", "orders", "users", "old_id", "total", '"order"' }, complete("SELECT | FROM users -- orders"))
  equal({ '"orders"' }, complete('SELECT * FROM "ord|'))
  equal({}, complete("SELECT nothing.|"))
  equal({ "orders" }, complete("  SELECT * FROM ord|", "  ~~~ sql"))

  -- Changes made with the plugin are noticed.
  document("```sql\nCREATE TABLE later (x);\n```")
  run()
  equal(-3, complete("SELECT * FROM lat|"))
  assert(vim.wait(5000, function()
    return vim.deep_equal(complete("SELECT * FROM lat|"), { "later" })
  end, 20))

  messages = {}
  equal(-3, complete("-- db: nope\nSELECT |"))
  equal({ "nvimsql: unknown connection: nope" }, messages)
  messages = {}
  equal(-3, complete("-- db: gone\nSELECT |"))
  assert(vim.wait(5000, function()
    return #messages > 0
  end, 20))
  assert(messages[1]:find("gone: database not found"), messages[1])
  setup()
end

function tests.completion_outside_of_sql_blocks()
  local completion = require("nvimsql.completion")
  document("text\n```sql\n```")
  vim.cmd([[
    function! Original(findstart, base)
      return a:findstart ? 2 : [a:base . "!"]
    endfunction
  ]])
  vim.bo.omnifunc = "Original"

  completion.attach(vim.api.nvim_get_current_buf())
  equal(2, completion.omnifunc(1, ""))
  equal({ "it's!" }, completion.omnifunc(0, "it's"))

  vim.cmd("enew!")
  vim.bo.filetype = "lua"
  vim.bo.omnifunc = "Original"
  completion.attach(vim.api.nvim_get_current_buf())
  equal("Original", vim.bo.omnifunc)
end

function tests.unknown_options_are_rejected()
  equal({ false, "nvimsql: unknown option: max_row" }, { pcall(nvimsql.setup, { max_row = 1 }) })
  equal({ false, "nvimsql: unknown option: keymaps.run" }, { pcall(nvimsql.setup, { keymaps = { run = "x" } }) })
end

-- Runs first, while no Python process exists yet.
local function python_problems()
  document("```sql\nSELECT 1;\n```")
  setup({ python = "/missing/python" })
  run()
  assert(messages[1]:find("cannot start Python"), messages[1])
  setup({ python = "false" })
  run()
  assert(messages[1]:find("Python process ended with code 1"), messages[1])
  setup()
  run()
  assert(messages[1]:find("1 statement"), messages[1])
end

local failed = 0
local function check(name, test)
  local ok, message = xpcall(test, debug.traceback)
  failed = failed + (ok and 0 or 1)
  io.write(ok and "ok   " or "FAIL ", name, "\n", ok and "" or message .. "\n")
end

check("python_problems", python_problems)
setup()
for name, test in vim.spairs(tests) do
  check(name, test)
end
os.exit(failed == 0 and 0 or 1)
