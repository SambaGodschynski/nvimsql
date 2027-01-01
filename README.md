# nvimsql

Run SQL from ` ```sql ` blocks in Neovim. Results are inserted as Markdown tables below the block. Supports SQLite and Postgres.

## Requirements

- Neovim 0.10+
- Python 3.10+ with `venv` (`python3-venv` on Debian/Ubuntu)

## Installation

[lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "SambaGodschynski/nvimsql",
  opts = {
    connections = {
      { name = "dev", driver = "sqlite", path = "~/data/dev.db" },
    },
    keymaps = {
      run_all = "<leader>sa",
      run_block = "<leader>sb",
      run_selection = "<leader>ss",
    },
  },
}
```

Python packages are installed automatically. With other plugin managers, call `require("nvimsql").setup({ ... })` and run `:SqlInstall` once.

Check your setup with `:checkhealth nvimsql`.

## Configuration

```lua
{
  connections = {
    -- the first one is the default
    { name = "dev", driver = "sqlite", path = "~/data/dev.db", create = true },
    {
      name = "shop",
      driver = "postgres",
      host = "db.example.com",
      port = 5432,
      dbname = "shop",
      user = "app",
      password_env = "SHOP_DB_PASSWORD", -- environment variable
      sslmode = "verify-full",
      sslrootcert = "~/certs/ca.crt",
      sslcert = "~/certs/client.crt",
      sslkey = "~/certs/client.key",
    },
  },
  keymaps = {},          -- run_all, run_block, run_selection; none by default
  max_rows = 100,
  max_cell_width = 80,
  stop_on_error = true,
  completion = true,     -- set 'omnifunc' for SQL blocks
  python = nil,          -- path to a Python interpreter
}
```

Postgres accepts all [libpq connection parameters](https://www.postgresql.org/docs/current/libpq-connect.html#LIBPQ-PARAMKEYWORDS). `create = true` creates a missing SQLite file.

## Usage

| Command | |
|---|---|
| `:SqlRun` | run all SQL blocks |
| `:'<,'>SqlRun` | run the SQL in the given lines |
| `:SqlCancel` | cancel the current run |
| `:SqlClear` | remove all result tables |
| `:SqlRefresh` | reload table and column names for completion |
| `:SqlInstall` | install or update the Python packages |

Running a block again replaces the tables directly below it, including hand-written ones.

Inside SQL blocks, `<C-x><C-o>` completes tables, views, functions and columns of the block's connection.

## Examples

Default connection:

````markdown
```sql
SELECT id, name FROM users;
```

| id  | name  |
|-----|-------|
| 1   | Alice |
| 2   | NULL  |
````

Other connection:

````markdown
```sql
-- db: shop
SELECT count(*) AS orders FROM orders;
```
````

Several statements:

````markdown
```sql
BEGIN;
UPDATE users SET name = 'Bob' WHERE id = 2;
COMMIT;
```
````

## Alternatives

nvimsql keeps queries, results and notes in one plain Markdown file. It has no schema browser or editable results, and completes names only, not SQL syntax.

| Plugin | Difference |
|---|---|
| [vim-dadbod](https://github.com/tpope/vim-dadbod), [vim-dadbod-ui](https://github.com/kristijanhusak/vim-dadbod-ui) | many databases, database browser; results in a separate window |
| [nvim-dbee](https://github.com/kndndrj/nvim-dbee) | database client with its own UI; paged results in a separate buffer |
| [dadbod-grip.nvim](https://github.com/joryeugene/dadbod-grip.nvim) | also runs SQL blocks in Markdown files; results in an editable grid |
| [querybook](https://github.com/jd4n14/querybook) | results below each statement in `.sql` files, as virtual lines that are not part of the file |
| [mdeval.nvim](https://github.com/jubnzv/mdeval.nvim), [markexec-nvim](https://github.com/asd-noor/markexec-nvim) | write output below code blocks in any language; no database connections or result tables |

## Tests

```sh
python3 -m pytest
nvim --clean --headless -l tests/lua/run.lua
```

Set `NVIMSQL_TEST_POSTGRES="host=localhost user=postgres password=test"` to include the Postgres tests.
