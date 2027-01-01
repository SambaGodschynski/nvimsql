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
    default_connection = "memory",
    connections = {
      memory = { driver = "sqlite", path = ":memory:" },
      missing = { driver = "sqlite", path = "/missing.db" },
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

  document("<!-- nvimsql: missing -->\n```sql\nSELECT 1;\n```")
  run()
  assert(messages[1]:find("database not found"), messages[1])
  equal(4, #lines())

  document("<!-- nvimsql: nope -->\n```sql\nSELECT 1;\n```")
  run()
  equal({ "nvimsql: unknown connection: nope" }, messages)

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
