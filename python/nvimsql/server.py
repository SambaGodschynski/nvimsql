"""JSON protocol on stdin and stdout, one message per line.

Requests: {"id": 1, "method": "run" | "cancel" | "close_session" | "schema", "params": {...}}

Every request ends with exactly one "done" or "error" event. A run sends one
"plan" event first and one "result" event per executed statement. Lines and
columns are 0-based. Columns count bytes, and the end of a selection is
exclusive; a column of null means the end of the line.
A selection is {"start": [line, column], "end": [line, column]}, or
{"block_at": line} for the block that contains the line.

A run gets the list of all configured connections. Each SQL block chooses one
by name with a "-- db: name" comment; without it, the first one is used.
"""

import json
import queue
import re
import sys
import threading
import time
from dataclasses import asdict

from nvimsql.drivers import create_driver
from nvimsql.formatter import format_error, format_result
from nvimsql.markdown import connection_name, find_blocks, position_to_offset
from nvimsql.splitter import split

EXIT_GRACE_SECONDS = 1

# Statements after which table or column names may be different. COMMIT is
# included, as other connections do not see the changes before.
_CHANGES_SCHEMA = re.compile(
    r"(?:\s|--[^\n]*\n|/\*.*?\*/)*(?:CREATE|ALTER|DROP|COMMIT|END)\b", re.IGNORECASE | re.DOTALL
)


class Run:
    def __init__(self, request_id, params: dict):
        self.id = request_id
        self.params = params
        self.cancelled = threading.Event()
        self.finished = threading.Event()


class Session:
    """The database connections of one buffer, with a worker thread."""

    def __init__(self, send):
        self._send = send
        self._queue = queue.Queue()
        self._lock = threading.Lock()
        self._run = None
        self._active = None  # driver of the current block
        self._open = {}  # (driver, options) by connection name
        self._thread = threading.Thread(target=self._work, daemon=True)
        self._thread.start()

    def start(self, run: Run) -> None:
        with self._lock:
            if self._run is not None:
                raise RuntimeError("a run is already in progress")
            self._run = run
        self._queue.put(run)

    def cancel(self) -> None:
        with self._lock:
            run = self._run
        if run is not None and not run.cancelled.is_set():
            run.cancelled.set()
            threading.Thread(target=self._interrupt, args=(run,), daemon=True).start()

    def close(self) -> None:
        """Close the connections once the current run is over."""
        self._queue.put(None)

    def join(self, timeout: float) -> None:
        self._thread.join(timeout)

    def _interrupt(self, run: Run) -> None:
        # Repeated, because an interrupt just before a statement starts is lost.
        # The lock makes sure that it never hits the next run.
        pause = 0.05
        while True:
            with self._lock:
                if run.finished.is_set():
                    return
                if self._active is not None:
                    try:
                        self._active.cancel()
                    except Exception as error:
                        print(f"cancel failed: {error}", file=sys.stderr)
            run.finished.wait(pause)
            pause = min(pause * 2, 2)

    def _work(self) -> None:
        while (run := self._queue.get()) is not None:
            try:
                final = self._execute(run)
            except Exception as error:
                final = {"event": "error", "message": _message(error)}
            with self._lock:
                run.finished.set()
                self._run = self._active = None
            self._send({"id": run.id, **final})
        for name in list(self._open):
            self._disconnect(name)

    def _execute(self, run: Run) -> dict:
        params = run.params
        connections = {options["name"]: options for options in params["connections"]}
        drivers = {}  # new driver objects by connection name, not yet connected
        plan = _plan(params["text"], params.get("selection"), connections, drivers)
        # Sent before connecting, so that positions are marked without delay.
        self._send(
            {
                "id": run.id,
                "event": "plan",
                "blocks": [
                    {
                        "block": number,
                        "end_line": block.end_line,
                        "statements": len(statements),
                        "connection": name,
                    }
                    for number, (block, name, statements) in enumerate(plan)
                ],
            }
        )
        failed = False
        # Connect to all databases first. If one fails, nothing has been run yet.
        for name, driver in drivers.items():
            self._connect(name, driver, connections[name])
        for number, (block, name, statements) in enumerate(plan):
            with self._lock:
                self._active = self._open[name][0]
            for index, sql in enumerate(statements):
                if run.cancelled.is_set() or (failed and params.get("stop_on_error", True)):
                    break
                outcome = self._run_statement(run, sql)
                outcome["lines"] = [block.indent + line for line in outcome["lines"]]
                failed = failed or not outcome["ok"]
                self._send(
                    {
                        "id": run.id,
                        "event": "result",
                        "block": number,
                        "statement": index,
                        **outcome,
                    }
                )
        return {"event": "done", "failed": failed, "cancelled": run.cancelled.is_set()}

    def _run_statement(self, run: Run, sql: str) -> dict:
        start = time.monotonic()
        try:
            result = self._active.execute(sql, run.params.get("max_rows", 100))
            lines = format_result(result, run.params.get("max_cell_width", 80))
            outcome = {
                "ok": True,
                "lines": lines,
                "rows": None if result.columns is None else len(result.rows),
                "affected": result.affected,
                "truncated": result.truncated,
                "schema_changed": bool(_CHANGES_SCHEMA.match(sql)),
            }
        except Exception as error:
            message = "cancelled" if run.cancelled.is_set() else _message(error)
            outcome = {"ok": False, "lines": format_error(message), "message": message}
        outcome["duration_ms"] = round((time.monotonic() - start) * 1000)
        return outcome

    def _connect(self, name: str, driver, options: dict) -> None:
        """Connect with the new driver, unless the current connection still fits."""
        if name in self._open:
            current, current_options = self._open[name]
            if current_options == options and current.is_usable():
                return
            self._disconnect(name)
        try:
            driver.connect(_driver_options(options))
        except Exception as error:
            raise RuntimeError(f"{name}: {_message(error)}") from error
        self._open[name] = driver, options

    def _disconnect(self, name: str) -> None:
        driver, _ = self._open.pop(name)
        try:
            driver.close()
        except Exception as error:
            print(f"closing {name} failed: {error}", file=sys.stderr)


class Server:
    def __init__(self, output):
        self._output = output
        self._output_lock = threading.Lock()
        self._sessions = {}

    def serve(self, lines) -> None:
        for line in lines:
            if line.strip():
                self._handle(line)
        for session in self._sessions.values():
            session.close()
        deadline = time.monotonic() + EXIT_GRACE_SECONDS
        for session in self._sessions.values():
            session.join(max(0, deadline - time.monotonic()))
        for session in self._sessions.values():
            session.cancel()
        for session in self._sessions.values():
            session.join(EXIT_GRACE_SECONDS)

    def _handle(self, line) -> None:
        request_id = None
        try:
            request = json.loads(line)
            request_id = request["id"]
            method, params = request["method"], request["params"]
            if method == "schema":
                # Uses its own connection, so that it works during a run.
                arguments = (request_id, params["connection"])
                threading.Thread(target=self._load_schema, args=arguments, daemon=True).start()
                return
            key = params["session"]
            if method == "run":
                if key not in self._sessions:
                    self._sessions[key] = Session(self._send)
                self._sessions[key].start(Run(request_id, params))
                return  # the session sends the final event
            if method == "cancel":
                if key in self._sessions:
                    self._sessions[key].cancel()
            elif method == "close_session":
                if session := self._sessions.pop(key, None):
                    session.cancel()
                    session.close()
            else:
                raise ValueError(f"unknown method: {method}")
            self._send({"id": request_id, "event": "done"})
        except Exception as error:
            self._send({"id": request_id, "event": "error", "message": _message(error)})

    def _load_schema(self, request_id, options: dict) -> None:
        try:
            driver = create_driver(options.get("driver"))
            driver.connect({**_driver_options(options), "create": False})
            try:
                event = {"event": "done", "schema": asdict(driver.schema())}
            finally:
                driver.close()
        except Exception as error:
            event = {"event": "error", "message": f"{options.get('name')}: {_message(error)}"}
        self._send({"id": request_id, **event})

    def _send(self, message: dict) -> None:
        data = json.dumps(message).encode() + b"\n"
        with self._output_lock:
            self._output.write(data)
            self._output.flush()


def _plan(text: str, selection: dict | None, connections: dict, drivers: dict) -> list:
    """Return (block, connection name, statements) for all blocks with something
    to run. Adds a driver to drivers for every connection that is used."""
    start, end = 0, len(text)
    block_at = (selection or {}).get("block_at")
    if selection is not None and block_at is None:
        start = position_to_offset(text, *selection["start"])
        end = position_to_offset(text, *selection["end"])
    plan = []
    for block in find_blocks(text):
        if block_at is not None and not block.start_line <= block_at <= block.end_line:
            continue
        sql = text[max(start, block.start) : max(0, min(end, block.end))]
        if not sql.strip():
            continue
        # From the whole block, as the comment may not be part of the selection.
        name = connection_name(text[block.start : block.end])
        if name is None:
            name = next(iter(connections))
        elif name not in connections:
            raise ValueError(f"unknown connection: {name} (available: {', '.join(connections)})")
        if name not in drivers:
            drivers[name] = create_driver(connections[name].get("driver"))
        if statements := split(sql, drivers[name].dialect):
            plan.append((block, name, statements))
    return plan


def _driver_options(connection: dict) -> dict:
    return {key: value for key, value in connection.items() if key != "name"}


def _message(error: Exception) -> str:
    if isinstance(error, KeyError):
        return f"missing field: {error.args[0]}"
    return str(error) or type(error).__name__


def main() -> None:
    output = sys.stdout.buffer
    sys.stdout = sys.stderr  # stray prints must not break the protocol
    Server(output).serve(sys.stdin.buffer)
