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
| `:SqlInstall` | install or update the Python packages |

Running a block again replaces the tables directly below it, including hand-written ones.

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

## Tests

```sh
python3 -m pytest
nvim --clean --headless -l tests/lua/run.lua
```

Set `NVIMSQL_TEST_POSTGRES="host=localhost user=postgres password=test"` to include the Postgres tests.
