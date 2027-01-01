import os

import psycopg
from psycopg.pq import TransactionStatus
from psycopg.types.string import TextLoader

from nvimsql.drivers.base import Driver, Result

PATH_OPTIONS = ("sslrootcert", "sslcert", "sslkey", "sslcrl", "sslcrldir", "passfile")
DEFAULTS = {"application_name": "nvimsql", "client_encoding": "utf8", "connect_timeout": 10}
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
