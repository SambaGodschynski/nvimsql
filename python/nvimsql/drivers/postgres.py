import json
import os

import psycopg
from psycopg.pq import TransactionStatus
from psycopg.types.string import TextLoader

from nvimsql.drivers.base import Driver, Function, Result, Schema, Table

PATH_OPTIONS = ("sslrootcert", "sslcert", "sslkey", "sslcrl", "sslcrldir", "passfile")
DEFAULTS = {"application_name": "nvimsql", "client_encoding": "utf8", "connect_timeout": 10}
TABLES = """
SELECT c.relname, quote_ident(c.relname), n.nspname, quote_ident(n.nspname), pg_table_is_visible(c.oid),
       CASE WHEN c.relkind IN ('v', 'm') THEN 'view' ELSE 'table' END,
       (SELECT coalesce(json_agg(json_build_object('name', a.attname, 'word', quote_ident(a.attname),
                                 'type', format_type(a.atttypid, a.atttypmod)) ORDER BY a.attnum), '[]')
        FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped)
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
ORDER BY c.relname, n.nspname
"""
FUNCTIONS = """
SELECT p.proname, quote_ident(p.proname), n.nspname, quote_ident(n.nspname), pg_function_is_visible(p.oid),
       '(' || pg_get_function_arguments(p.oid) || ')'
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema' AND p.prorettype <> 'trigger'::regtype
ORDER BY p.proname, n.nspname
"""
COUNTED = ("INSERT", "UPDATE", "DELETE", "MERGE", "COPY")


class PostgresDriver(Driver):
    name = "postgres"
    dialect = "postgres"

    def __init__(self):
        self._connection = None

    def connect(self, options: dict) -> None:
        connection = psycopg.connect(
            **connection_parameters(options),
            autocommit=True,  # BEGIN and COMMIT are up to the user
            prepare_threshold=None,
        )
        # Show values the way the server prints them. Converting them to Python
        # objects would fail for some, e.g. for the date 'infinity'.
        for info in psycopg.adapters.types:
            if info.name not in ("bytea", "bool"):
                connection.adapters.register_loader(info.oid, TextLoader)
            if info.array_oid:
                connection.adapters.register_loader(info.array_oid, TextLoader)
        self._connection = connection

    def execute(self, sql: str, max_rows: int) -> Result:
        try:
            with self._connection.cursor() as cursor:
                cursor.execute(sql)
                if cursor.description:
                    rows = cursor.fetchmany(max_rows + 1)
                    return Result(
                        columns=[column.name for column in cursor.description],
                        rows=rows[:max_rows],
                        truncated=len(rows) > max_rows,
                    )
                if (cursor.statusmessage or "").startswith(COUNTED):
                    return Result(affected=cursor.rowcount)
                return Result()
        except psycopg.Error as error:
            message = _describe(error)
            if self._connection.info.transaction_status == TransactionStatus.ACTIVE:
                # Happens with COPY ... FROM STDIN and TO STDOUT, which wait for
                # a data transfer. The next run opens a new connection.
                self._connection.close()
                message += "\nThe connection was closed."
            raise RuntimeError(message) from error

    def schema(self) -> Schema:
        with self._connection.cursor() as cursor:
            # Connections return JSON as text, see connect()
            tables = [Table(*row, json.loads(columns)) for *row, columns in cursor.execute(TABLES)]
            functions = [Function(*row) for row in cursor.execute(FUNCTIONS)]
        return Schema(tables, functions)

    def is_usable(self) -> bool:
        return self._connection is not None and not self._connection.closed

    def cancel(self) -> None:
        if self._connection is not None:
            self._connection.cancel_safe(timeout=5)

    def close(self) -> None:
        if self._connection is not None:
            self._connection.close()
            self._connection = None


def connection_parameters(options: dict) -> dict:
    """Everything that is not handled here goes to the Postgres client library."""
    parameters = {**DEFAULTS, **options}
    parameters.pop("driver", None)
    parameters.pop("create", None)  # only for SQLite
    if variable := parameters.pop("password_env", None):
        if variable not in os.environ:
            raise ValueError(f"environment variable {variable} is not set")
        parameters["password"] = os.environ[variable]
    for name in PATH_OPTIONS:
        if name in parameters:
            parameters[name] = os.path.expanduser(parameters[name])
    return parameters


def _describe(error: psycopg.Error) -> str:
    """Leave out the position marker, which only makes sense in a terminal."""
    if not error.diag.message_primary:
        return str(error).strip()
    parts = [error.diag.message_primary]
    if error.diag.message_detail:
        parts.append("Detail: " + error.diag.message_detail)
    if error.diag.message_hint:
        parts.append("Hint: " + error.diag.message_hint)
    return "\n".join(parts)
