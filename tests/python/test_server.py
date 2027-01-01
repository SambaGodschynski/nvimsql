"""Tests against the real process, the way Neovim will use it."""

import json
import os
import queue
import subprocess
import sys
import threading
import time
from pathlib import Path

import pytest

PYTHON_DIR = Path(__file__).parents[2] / "python"
ENDLESS = "WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n) SELECT max(x) FROM n;"


class Client:
    def __init__(self, database):
        self.connections = [
            {"name": "main", "driver": "sqlite", "path": str(database), "create": True},
            {"name": "shop", "driver": "sqlite", "path": ":memory:"},
        ]
        self.process = subprocess.Popen(
            [sys.executable, "-m", "nvimsql"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            env={**os.environ, "PYTHONPATH": str(PYTHON_DIR)},
        )
        self.messages = queue.Queue()
        self.next_id = 0
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            self.messages.put(json.loads(line))

    def send(self, method, **params):
        self.next_id += 1
        request = {"id": self.next_id, "method": method, "params": {"session": 1, **params}}
        self.write(json.dumps(request))
        return self.next_id

    def write(self, line):
        self.process.stdin.write(line.encode() + b"\n")
        self.process.stdin.flush()

    def receive(self):
        return self.messages.get(timeout=10)

    def start(self, text, **params):
        return self.send("run", **{"connections": self.connections, "text": text, **params})

    def run(self, text, **params):
        self.start(text, **params)
        events = [self.receive()]
        while events[-1]["event"] not in ("done", "error"):
            events.append(self.receive())
        return events


@pytest.fixture
def client(tmp_path):
    client = Client(tmp_path / "test.db")
    yield client
    client.process.stdin.close()
    assert client.process.wait(timeout=10) == 0


def block(*statements):
    return "```sql\n" + "\n".join(statements) + "\n```\n"


def results(events):
    return [event for event in events if event["event"] == "result"]


def test_run_document(client):
    text = "# Title\n" + block("CREATE TABLE a (x);", "INSERT INTO a VALUES ('ä');")
    text += "text\n" + block("SELECT x FROM a")
    plan, *_, done = events = client.run(text)
    assert plan["blocks"] == [
        {"block": 0, "end_line": 4, "statements": 2, "connection": "main"},
        {"block": 1, "end_line": 8, "statements": 1, "connection": "main"},
    ]
    assert [(r["block"], r["statement"], r["ok"]) for r in results(events)] == [
        (0, 0, True),
        (0, 1, True),
        (1, 0, True),
    ]
    assert results(events)[2]["lines"] == ["| x   |", "|-----|", "| ä   |"]
    assert (done["event"], done["failed"], done["cancelled"]) == ("done", False, False)


def test_result_is_indented_like_its_block(client):
    events = client.run("- item\n    ```sql\n    SELECT 1 AS a;\n    ```\n")
    assert results(events)[0]["lines"] == ["    | a   |", "    |-----|", "    | 1   |"]


def test_selection(client):
    text = block("SELECT 'ä'; SELECT 2;") + "text\n" + block("SELECT 3;", "SELECT 4;")
    # From SELECT 2 (byte column 13) to the end of SELECT 3.
    events = client.run(text, selection={"start": [1, 13], "end": [5, None]})
    assert [r["lines"][2] for r in results(events)] == ["| 2   |", "| 3   |"]
    # Only plain text is selected.
    events = client.run(text, selection={"start": [3, 0], "end": [3, None]})
    assert [event["event"] for event in events] == ["plan", "done"]


def test_stop_on_error(client):
    text = block("SELECT * FROM missing;", "SELECT 1;") + block("SELECT 2;")
    events = client.run(text)
    assert len(results(events)) == 1
    assert "no such table: missing" in results(events)[0]["lines"][2]
    assert events[-1]["failed"]
    assert len(results(client.run(text, stop_on_error=False))) == 3


def test_connection_stays_open_between_runs(client):
    client.run(block("CREATE TEMP TABLE t (x);", "BEGIN;", "INSERT INTO t VALUES (1);"))
    assert not client.run(block("SELECT * FROM t;", "ROLLBACK;"))[-1]["failed"]


def test_connection_per_block(client):
    text = block("CREATE TABLE a (x);") + block("-- db: shop", "CREATE TABLE b (x);")
    assert not client.run(text)[-1]["failed"]
    tables = "SELECT group_concat(name) FROM sqlite_master;"
    text = block(tables) + block("-- db: shop", tables) + block("-- db: main", tables)
    assert [r["lines"][2].strip("| ") for r in results(client.run(text))] == ["a", "b", "a"]
    # The comment also counts if it is not part of the selection.
    events = client.run(text, selection={"start": [5, 0], "end": [5, None]})
    assert [r["lines"][2].strip("| ") for r in results(events)] == ["b"]


def test_nothing_runs_if_a_connection_fails(client):
    client.connections.append({"name": "gone", "driver": "sqlite", "path": "/missing.db"})
    events = client.run(block("CREATE TABLE a (x);") + block("-- db: gone", "SELECT 1;"))
    assert events[-1]["message"].startswith("gone: database not found")
    assert not client.run(block("CREATE TABLE a (x);"))[-1]["failed"]
    assert "available: main, shop, gone" in client.run(block("-- db: x", "SELECT 1;"))[-1]["message"]


def test_schema(client):
    events = client.run(block("CREATE TABLE a (x int);", "-- c\nSELECT 1;", "/* c */ drop table if exists b;"))
    assert [r["schema_changed"] for r in results(events)] == [True, False, True]
    assert events[0]["blocks"][0]["connection"] == "main"
    client.start(block(ENDLESS))
    assert client.receive()["event"] == "plan"
    client.send("schema", connection=client.connections[0])
    answer = client.receive()  # also works during a run
    assert answer["schema"]["tables"][0]["columns"] == [{"name": "x", "word": "x", "type": "int"}]
    client.send("schema", connection={"name": "gone", "driver": "sqlite", "path": "/x.db", "create": True})
    assert client.receive()["message"].startswith("gone: database not found")


def test_cancel(client):
    client.start(block(ENDLESS, "SELECT 1;"))
    assert client.receive()["event"] == "plan"
    client.start(block("SELECT 1;"))
    assert "already in progress" in client.receive()["message"]
    client.send("cancel")
    events = [client.receive() for _ in range(3)]
    assert [r["message"] for r in results(events)] == ["cancelled"]
    assert any(event.get("cancelled") for event in events)
    assert not client.run(block("SELECT 1;"))[-1]["failed"]


def test_sessions_are_independent(client):
    client.start(block(ENDLESS))
    assert client.receive()["event"] == "plan"
    assert client.run(block("SELECT 1;"), session=2)[-1]["event"] == "done"
    client.send("close_session")


def test_request_errors(client):
    assert "closing fence" in client.run("```sql\nSELECT 1;")[-1]["message"]
    unknown = [{"name": "a", "driver": "x"}]
    assert "unknown driver" in client.run(block("SELECT 1;"), connections=unknown)[-1]["message"]
    client.write("not json")
    assert client.receive()["id"] is None
    client.send("nope")
    assert "unknown method" in client.receive()["message"]
    assert client.run(block("SELECT 1;"))[-1]["event"] == "done"


def test_process_exits_while_a_query_is_running(client):
    client.start(block(ENDLESS))
    assert client.receive()["event"] == "plan"
    start = time.monotonic()
    client.process.stdin.close()
    assert client.process.wait(timeout=10) == 0
    assert time.monotonic() - start < 5
