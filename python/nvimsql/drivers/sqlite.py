import os
import re
import sqlite3

from nvimsql.drivers.base import Driver, Result, Schema, Table

_PLAIN_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_$]*")
# Keywords that SQLite does not accept as a name without quotes.
_RESERVED = frozenset(
    """ADD ALL ALTER AND AS AUTOINCREMENT BETWEEN CASE CHECK COLLATE COMMIT CONSTRAINT CREATE DEFAULT
    DEFERRABLE DELETE DISTINCT DROP ELSE ESCAPE EXCEPT EXISTS FOREIGN FROM GROUP HAVING IN INDEX INSERT
    INTERSECT INTO IS ISNULL JOIN LIMIT NOT NOTHING NOTNULL NULL ON OR ORDER PRIMARY REFERENCES RETURNING
    SELECT SET TABLE THEN TO TRANSACTION UNION UNIQUE UPDATE USING VALUES WHEN WHERE""".split()
)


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

    def schema(self) -> Schema:
        tables = []
        query = self._connection.execute
        for _, database, _ in query("PRAGMA database_list").fetchall():
            names = query(
                f"SELECT name, type FROM {_quote(database)}.sqlite_master"
                " WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY name"
            ).fetchall()
            for name, kind in names:
                try:
                    columns = query(
                        "SELECT name, type FROM pragma_table_xinfo(?, ?) WHERE hidden <> 1", (name, database)
                    ).fetchall()
                except sqlite3.Error:  # a view on a table that no longer exists
                    columns = []
                tables.append(
                    Table(
                        name=name,
                        word=_word(name),
                        schema=database,
                        schema_word=_word(database),
                        visible=True,
                        kind=kind,
                        columns=[{"name": c, "word": _word(c), "type": t.lower()} for c, t in columns],
                    )
                )
        return Schema(tables=tables)

    def cancel(self) -> None:
        if self._connection is not None:
            self._connection.interrupt()

    def close(self) -> None:
        if self._connection is not None:
            self._connection.close()
            self._connection = None


def _quote(name: str) -> str:
    return '"' + name.replace('"', '""') + '"'


def _word(name: str) -> str:
    if _PLAIN_NAME.fullmatch(name) and name.upper() not in _RESERVED:
        return name
    return _quote(name)
