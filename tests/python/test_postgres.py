"""Needs a database that may be written to, for example:

NVIMSQL_TEST_POSTGRES="host=localhost user=postgres password=test" python3 -m pytest
"""

import os
import threading
import time

import pytest

pytest.importorskip("psycopg")

from nvimsql.drivers import create_driver
from nvimsql.drivers.postgres import connection_parameters
from nvimsql.formatter import format_result

CONNINFO = os.environ.get("NVIMSQL_TEST_POSTGRES")
needs_database = pytest.mark.skipif(not CONNINFO, reason="NVIMSQL_TEST_POSTGRES is not set")


@pytest.fixture
def db():
    driver = create_driver("postgres")
    driver.connect({"driver": "postgres", "conninfo": CONNINFO})
    driver.execute("CREATE TEMP TABLE a (x int)", 10)
    yield driver
    driver.close()


def test_connection_parameters(monkeypatch):
    monkeypatch.setenv("SHOP_PASSWORD", "secret")
    monkeypatch.setenv("HOME", "/home/me")
    options = {"driver": "postgres", "host": "db", "password_env": "SHOP_PASSWORD"}
    parameters = connection_parameters({**options, "sslmode": "verify-full", "sslcert": "~/c.crt"})
    assert "driver" not in parameters and "password_env" not in parameters
    assert parameters["password"] == "secret"
    assert parameters["sslcert"] == "/home/me/c.crt"
    assert (parameters["host"], parameters["sslmode"]) == ("db", "verify-full")
    with pytest.raises(ValueError, match="NOPE is not set"):
        connection_parameters({"password_env": "NOPE"})


@needs_database
def test_results(db):
    assert db.execute("INSERT INTO a VALUES (1), (2), (3)", 10).affected == 3
    assert db.execute("WITH c AS (SELECT 1 AS y) UPDATE a SET x = x FROM c WHERE x = y", 10).affected == 1
    for sql in ("CREATE TEMP TABLE b AS SELECT 1 AS x", "SET search_path = public", "SELECT"):
        result = db.execute(sql, 10)
        assert (result.columns, result.affected) == (None, None)
    result = db.execute("SELECT x FROM a ORDER BY x", 2)
    assert (result.columns, len(result.rows), result.truncated) == (["x"], 2, True)


@needs_database
def test_values_look_like_in_postgres(db):
    sql = """SELECT 'infinity'::date, 1.50::numeric, true, NULL, '\\x0102'::bytea, '{1,NULL}'::int[],
        '{"a": [1]}'::jsonb, interval '1 day 2 hours', '100%' LIKE '%', 'ä'"""
    lines = format_result(db.execute(sql, 10), 80)
    assert [cell.strip() for cell in lines[2].strip("|").split("|")] == [
        "infinity", "1.50", "true", "NULL", "2 bytes", "{1,NULL}", '{"a": [1]}', "1 day 02:00:00", "true", "ä",
    ]  # fmt: skip


@needs_database
def test_errors(db):
    with pytest.raises(RuntimeError, match='^relation "nope" does not exist$'):
        db.execute("SELECT * FROM nope", 10)
    assert db.execute("SELECT 1", 10).rows == [("1",)]


@needs_database
def test_copy_to_client_is_rejected(db):
    with pytest.raises(RuntimeError, match="COPY.*\nThe connection was closed."):
        db.execute("COPY a TO STDOUT", 10)
    assert not db.is_usable()


@needs_database
def test_schema(db):
    db.execute("BEGIN", 10)
    db.execute('CREATE SCHEMA nvimsql_test CREATE TABLE "Big" (id int, "two words" varchar(5))', 10)
    db.execute("CREATE VIEW nvimsql_test.v AS SELECT 1 AS one", 10)
    db.execute("CREATE FUNCTION nvimsql_test.f(x int) RETURNS int LANGUAGE sql AS 'SELECT 1'", 10)
    schema = db.schema()
    db.execute("ROLLBACK", 10)
    big, view = [table for table in schema.tables if table.schema == "nvimsql_test"]
    assert (big.name, big.word, big.visible, big.kind) == ("Big", '"Big"', False, "table")
    assert big.columns == [
        {"name": "id", "word": "id", "type": "integer"},
        {"name": "two words", "word": '"two words"', "type": "character varying(5)"},
    ]
    assert (view.name, view.kind) == ("v", "view")
    [function] = [function for function in schema.functions if function.schema == "nvimsql_test"]
    assert (function.name, function.arguments) == ("f", "(x integer)")


@needs_database
def test_cancel(db):
    threading.Timer(0.3, db.cancel).start()
    start = time.monotonic()
    with pytest.raises(RuntimeError, match="canceling statement"):
        db.execute("SELECT pg_sleep(20)", 10)
    assert time.monotonic() - start < 5
    assert db.execute("SELECT 1", 10).rows == [("1",)]


@needs_database
def test_lost_connection_is_noticed(db):
    assert db.is_usable()
    with pytest.raises(RuntimeError):
        db.execute("SELECT pg_terminate_backend(pg_backend_pid())", 10)
    assert not db.is_usable()
