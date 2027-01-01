import os
import sqlite3

from nvimsql.drivers.base import Driver, Result


class SqliteDriver(Driver):
    name = "sqlite"
    dialect = "sqlite"

    def __init__(self):
        self._connection = None

    def connect(self, options: dict) -> None:
        path = options.get("path")
        if not path:
            raise ValueError("sqlite connection needs a path")
        path = os.path.expanduser(path)
        # SQLite would silently create an empty database if the path is mistyped
        if path != ":memory:" and not options.get("create") and not os.path.exists(path):
            raise FileNotFoundError(
                f"database not found: {path} (set create = true to create it)"
            )
        # isolation_level=None: autocommit, BEGIN and COMMIT are up to the user
        connection = sqlite3.connect(path, isolation_level=None)
        connection.text_factory = lambda data: data.decode(errors="replace")
        self._connection = connection

    def execute(self, sql: str, max_rows: int) -> Result:
        changes_before = self._connection.total_changes
        cursor = self._connection.execute(sql)
        try:
            if cursor.description is not None:
                rows = cursor.fetchmany(max_rows + 1)
                return Result(
                    columns=[column[0] for column in cursor.description],
                    rows=rows[:max_rows],
                    truncated=len(rows) > max_rows,
                )
            affected = cursor.rowcount
        finally:
            cursor.close()
        if affected < 0:
            # sqlite3 does not count rows for statements like WITH ... UPDATE
            if self._connection.total_changes == changes_before:
                return Result()
            affected = self._connection.execute("SELECT changes()").fetchone()[0]
        return Result(affected=affected)

    def cancel(self) -> None:
        if self._connection is not None:
            self._connection.interrupt()

    def close(self) -> None:
        if self._connection is not None:
            self._connection.close()
            self._connection = None
