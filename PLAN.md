# nvimsql – Plan

Neovim plugin that runs SQL from Markdown documents. Statements live in ` ```sql ` blocks, and the result appears as a Markdown table below the block. The document always remains valid Markdown.

Status: version 1 is complete.

## 1. Requirements

| # | Requirement | Implementation |
|---|---|---|
| 1 | Type and run SQL in ` ```sql ` blocks | `:SqlRun`, Lua API, `<Plug>` mappings |
| 2 | Key bindings set in the config | `keymaps` in `setup()`; nothing is bound by default |
| 3 | Run all statements in the document | `:SqlRun` / `<Plug>(nvimsql-run-all)` |
| 4 | Run only the visual selection | `<Plug>(nvimsql-run-selection)` |
| – | Run only the block under the cursor | `<Plug>(nvimsql-run-block)` |
| 5 | Result as an MD table below the statement | table directly below the SQL block, see section 4 |
| 6 | Connect through Python modules | Python process with drivers, see sections 3 and 6 |
| 7 | SQLite and Postgres first, extensible | one module per database with a shared interface |

Not in version 1: plain `.sql` files, completion of SQL syntax, schema browser, editable results, export.

## 2. Usage

````markdown
# Check users

All existing users:

```sql
SELECT id, name FROM users;
```

| id | name  |
|----|-------|
| 1  | Alice |
| 2  | NULL  |

Fill in the missing name:

```sql
UPDATE users SET name = 'Bob' WHERE id = 2;
```

| rows affected |
|---------------|
| 1             |

Query another database:

```sql
-- db: shop
SELECT count(*) AS orders FROM orders;
```

| orders |
|--------|
| 42     |
````

| Command | Effect |
|---|---|
| `:SqlRun` | run all ` ```sql ` blocks in the buffer |
| `:'<,'>SqlRun` | run the SQL in the selected lines |
| `:SqlCancel` | cancel the current run |
| `:SqlInstall` | set up or rebuild the Python environment |
| `:SqlClear` | remove all tables directly below ` ```sql ` blocks |

Ex commands only work on whole lines. The visual mapping therefore reads the selection directly and also works characterwise. Blockwise selections are not supported.

### Configuration

```lua
require("nvimsql").setup({
  -- python = "/path/to/python", -- optional, see section 7
  connections = {
    { name = "dev", driver = "sqlite", path = "~/data/dev.db" },
    {
      name = "shop",
      driver = "postgres",
      host = "localhost", port = 5432,
      dbname = "shop", user = "app",
      password_env = "SHOP_DB_PASSWORD",
    },
  },
  keymaps = { run_all = "<leader>sa", run_block = "<leader>sb", run_selection = "<leader>ss" },
  max_rows = 100,
  max_cell_width = 80,
  stop_on_error = true,
})
```

Connections are a list, because Lua does not keep the order of named entries. Each SQL block chooses its connection:

- `-- db: <name>` as the first comment of the block selects a connection by name. Other comment lines may come before it, but no SQL.
- Without this comment, the first connection in the config is used.
- A `-- db:` line further down in the block is an error, because the SQL above it would run on the wrong database.
- An unknown name is an error, and nothing is run. The same goes for a run in which one of the databases cannot be reached.
- The comment also applies if only a part of the block without the comment is selected.

Passwords come from an environment variable or from `~/.pgpass`. The comment only contains the name of a configured connection, never credentials.

## 3. Architecture

```text
Neovim (Lua)                               Python process
commands, mappings, selection   one JSON   find SQL blocks, split them
insert results                 <- per ->   drivers: sqlite, postgres
extmarks                       line/stdio  format tables
```

- **A separate Python process instead of a `pynvim` remote plugin.** This needs neither `:UpdateRemotePlugins` nor `pynvim`, and the Python side can be tested without Neovim.
- **Asynchronous.** Neovim stays usable during long queries.
- **The process stays alive**, with separate connections per buffer. Temporary tables and open transactions survive across runs, and buffers do not affect each other.
- **Reading Markdown, splitting SQL and formatting tables all happen in Python**, which keeps the Lua side small.

### Protocol

```json
{"id": 1, "method": "run", "params": {"session": 3, "connections": [{"name": "dev", "driver": "sqlite", "path": "..."}], "text": "...", "selection": null}}
{"id": 1, "event": "plan", "blocks": [{"block": 0, "end_line": 8, "statements": 1}]}
{"id": 1, "event": "result", "block": 0, "statement": 0, "ok": true, "lines": ["| id | name |", "..."], "rows": 2, "affected": null, "truncated": false, "duration_ms": 3}
{"id": 1, "event": "done", "failed": false, "cancelled": false}
```

Other methods: `cancel`, `close_session`. Every request ends with exactly one `done` or `error` event; `error` means the request itself failed, e.g. no connection. Lines and columns are 0-based, and columns count bytes. A selection is `{"start": [line, column], "end": [line, column]}` with an exclusive end, or `{"block_at": line}` for the block under the cursor. `end_line` is the line with the closing fence. Lua marks all fence lines with extmarks before sending the text and uses `end_line` to pick the right one, so results land in the right place even if the user keeps typing.

Queries run in one worker thread per session so that the main thread can receive `cancel`. Only the protocol writes to stdout; logs go to stderr.

### Files

```text
plugin/nvimsql.lua            commands and <Plug> mappings
lua/nvimsql/init.lua          setup() and public API
lua/nvimsql/config.lua        defaults, validation
lua/nvimsql/client.lua        process and protocol
lua/nvimsql/runner.lua        runs a buffer, writes results, notifications
lua/nvimsql/buffer.lua        extmarks, result tables
lua/nvimsql/completion.lua    omnifunc for SQL blocks
lua/nvimsql/health.lua        :checkhealth nvimsql
lua/nvimsql/install.lua       set up the venv (:SqlInstall)
build.lua                     calls install.lua, started by lazy.nvim
pyproject.toml                pytest settings
requirements.txt              Python packages for the venv
python/nvimsql/__main__.py    entry point
python/nvimsql/server.py      protocol, sessions, worker
python/nvimsql/check.py       connection check for :checkhealth
python/nvimsql/markdown.py    find ```sql blocks
python/nvimsql/splitter.py    split SQL into statements
python/nvimsql/formatter.py   Markdown tables
python/nvimsql/drivers/       base.py, sqlite.py, postgres.py
tests/python/, tests/lua/
doc/nvimsql.txt, README.md
```

## 4. SQL blocks and results

**SQL blocks**

- Only the contents of ` ```sql ` blocks are run. Text and code blocks in other languages are left alone.
- Blocks may be indented by any amount, e.g. in nested lists. The result table gets the same indentation as the opening fence.
- A block may contain several statements. Their results appear below the block in the same order, because a table inside the block would not be rendered.
- To get each table directly below its statement, write one statement per block.
- A statement cannot span several blocks. If a closing fence is missing, an error is shown and nothing is run.

**Result tables**

- **Rule:** A table directly below an SQL block belongs to that block. Only blank lines may come between them. There are no markers.
- Running the block again **replaces** this table. If several tables follow each other, separated only by blank lines, they all belong to the block and are replaced together.
- This also applies to hand-written tables in that position. Once there is text or a heading in between, a table is left alone.
- For this rule to be enough, **every** result is a table:
  - query with no matches: header row only
  - `INSERT` / `UPDATE` / `DELETE`: a `rows affected` column
  - statements without a result, e.g. `CREATE TABLE`: a `status` column with `OK`
  - errors: an `error` column with the message
- Row count and duration appear as a Neovim message, not in the document.
- There is a blank line before and after each table; otherwise the text that follows would be read as a table row.
- In cells, `|`, `\`, `` ` ``, `*` and `<` are escaped, and line breaks become `<br>`. This way, data cannot break the table.
- `NULL` is shown as `NULL`, binary data as `12 bytes`.
- If there are more than `max_rows` rows, the last table row says `… truncated`, and so does the message.
- Ideally, a single undo reverts all results of a run. If the user typed in the meantime, it takes several steps.

## 5. Execution

**Splitting.** Each block is split into statements on its own. Splitting at every `;` is not enough. The splitter handles:

- strings, quoted identifiers and comments
- Postgres: dollar quoting (`$$ ... $$`), `E'...'`, nested comments
- SQLite: `CREATE TRIGGER ... BEGIN ... END`, checked with `sqlite3.complete_statement`
- a final statement without `;`

**Selection.** Exactly the selected text is run, as far as it lies inside ` ```sql ` blocks. The selection may span several blocks; text and fences in between are skipped. The result replaces all result tables of the block, even if only part of the block was run.

**Transactions.** Autocommit is the default; `BEGIN` / `COMMIT` in the document work.

**Errors.** By default, the run stops at the first error, including all blocks that follow. Statements that have already run stay in effect.

**Concurrent runs.** Only one run per buffer at a time; a second start is rejected with a message.

**Completion.** `omnifunc` offers tables, views, functions and columns inside SQL blocks. Lua finds the block, its connection, and the tables and aliases in the current statement. The names come from the `schema` method of the protocol, which uses a separate short-lived connection, so that it works during a run. They are cached per connection and dropped after `CREATE`, `ALTER`, `DROP` and `COMMIT`.

## 6. Drivers

```python
class Driver(ABC):
    name: str
    dialect: str                       # rules for the splitter

    def connect(self, options: dict) -> None: ...
    def execute(self, sql: str, max_rows: int) -> Result: ...
    def schema(self) -> Schema: ...    # names for the completion
    def is_usable(self) -> bool: ...   # False if the connection was lost
    def cancel(self) -> None: ...      # called from another thread
    def close(self) -> None: ...

@dataclass
class Result:
    columns: list[str] | None          # None: no result set
    rows: list[tuple]
    affected: int | None
    truncated: bool
```

| Database | Module | Cancel |
|---|---|---|
| SQLite | `sqlite3` (standard library) | `Connection.interrupt()` |
| Postgres | `psycopg` 3 | `Connection.cancel_safe()` |

A new database needs a module in `drivers/` and an entry in the registry, plus splitter rules if its dialect differs. Modules are only loaded when needed: anyone who only uses SQLite does not need `psycopg`. Drivers from third-party packages (Python entry points) are possible later.

**SQLite file must exist.** A missing file is an error, because SQLite would otherwise silently create an empty database after a typo in the path. `create = true` in the connection allows creating it.

**Postgres options.** Apart from `name`, `driver` and `password_env`, all connection options go to `psycopg` unchanged. This includes certificates:

```lua
{
  name = "shop",
  driver = "postgres",
  -- host, dbname, user ...
  sslmode = "verify-full",
  sslrootcert = "~/certs/ca.crt",      -- verifies the server
  sslcert = "~/certs/client.crt",      -- login with a client certificate
  sslkey = "~/certs/client.key",
}
```

The plugin only expands `~` in the certificate paths. The private key must be readable only by its owner (`chmod 600`), otherwise the Postgres client library rejects it. Certificates are never stored in the document.

Values are shown the way the server prints them. `COPY ... FROM STDIN` and `COPY ... TO STDOUT` are not supported and close the connection; the next run opens a new one.

`max_rows` limits the output, not the query. By default, `psycopg` loads the full result into memory; for large tables, use `LIMIT` for now.

## 7. Installation and environment

### Installation with lazy.nvim

```lua
{
  "<github-name>/nvimsql",
  opts = {
    connections = {
      { name = "dev", driver = "sqlite", path = "~/data/dev.db" },
    },
  },
}
```

- The plugin works in any buffer, regardless of filetype. Loading it at startup is cheap, because Python only starts with the first run.
- lazy.nvim clones the repo and runs `build.lua` automatically after installs and updates. With other plugin managers, `:SqlInstall` does this.
- `build.lua` creates a venv in `stdpath("data")/nvimsql/venv` and installs `requirements.txt` (`psycopg[binary]`) there. The system Python is not changed.
- The plugin's Python code is not installed but started directly from the plugin folder, so it always matches the Lua version.
- Choice of interpreter: `python` from the config, otherwise the venv, otherwise `python3`.
- If setup fails, e.g. without internet access, SQLite still works. For Postgres, the error message points to `:SqlInstall`.
- Prerequisites: `git`, `python3` and the venv module (the `python3-venv` package on Debian/Ubuntu).
- After a system Python update, the venv may stop working. `:checkhealth` detects this, and `:SqlInstall` rebuilds it.

During development, `dir = "~/workspace/nvimsql"` can be used instead of the repo name. lazy.nvim does not run `build.lua` for local folders, so `:SqlInstall` has to be run once by hand.

### Environment

Checked on this machine: Neovim 0.11.6, Python 3.14.4, SQLite 3.46.1. `psycopg` is missing from the system Python.

- Minimum versions (proposed): Neovim 0.10, Python 3.10
- In a test, `psycopg[binary]` 3.3.11 could be installed and imported in a venv under Python 3.14 without a compiler. The driver has been tested against Postgres 13, including login with a client certificate.
- SQL highlighting in the blocks: through Treesitter (`markdown` and `sql` parsers) or `vim.g.markdown_fenced_languages = { "sql" }`. The plugin does not provide highlighting itself.
- `:checkhealth nvimsql` checks Python, modules and configuration.

## 8. Implementation steps

1. **Python core with SQLite (done):** Markdown reader, splitter, formatter, driver, protocol.
   Done when the process can be driven with JSON on stdin and the tests pass.
2. **Neovim integration (done):** `setup()`, `:SqlRun`, inserting and replacing result tables.
   Done when running a document twice does not produce duplicate results.
3. **Visual selection and mappings (done):** characterwise and linewise selection, `keymaps`.
   Done when only the selected statements are run.
4. **Postgres and installation (done):** driver, passwords, dialect rules, `build.lua`, `:SqlInstall`.
   Done when lazy.nvim sets up the plugin including the venv, and tests pass against a local Postgres instance.
5. **Convenience and docs (done):** `:SqlCancel`, `:SqlClear`, `:checkhealth`, help, README.

Tests: `python3 -m pytest` for Python, `nvim --clean --headless -l tests/lua/run.lua` for Lua. The Postgres tests are skipped unless `NVIMSQL_TEST_POSTGRES` contains a connection string such as `host=localhost user=postgres password=test`.

## 9. Decisions

**Decided:** The document is Markdown, SQL lives in ` ```sql ` blocks, and results are real Markdown tables. The table below a block belongs to that block, without markers. Connections are a named list, and each block chooses one with `-- db: name`.

**Ideas for after version 1:**

- Confirmation for `DELETE` / `UPDATE` without `WHERE`, `DROP`, `TRUNCATE`, can be enabled per connection (`confirm = true`)
