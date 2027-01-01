import pytest

from nvimsql.splitter import split

TRIGGER = """CREATE TRIGGER t AFTER INSERT ON a BEGIN
  UPDATE a SET x = CASE WHEN 1 THEN 2 END;
  DELETE FROM b;
END;"""


@pytest.mark.parametrize(
    "sql, expected",
    [
        ("SELECT 1; SELECT 2", ["SELECT 1;", "SELECT 2"]),
        ("", []),
        (" ;; -- nothing\n/* ; */", []),
        ("SELECT 'a;''b'; SELECT 2;", ["SELECT 'a;''b';", "SELECT 2;"]),
        ('SELECT ";", `;`, [;]; SELECT 2;', ['SELECT ";", `;`, [;];', "SELECT 2;"]),
        ("SELECT 1 -- a; 'b\n; SELECT 2;", ["SELECT 1 -- a; 'b\n;", "SELECT 2;"]),
        ("/* a; */ SELECT 1; -- end", ["/* a; */ SELECT 1;"]),
        ("SELECT 'open; SELECT 2;", ["SELECT 'open; SELECT 2;"]),
        (TRIGGER + "\nSELECT 1;", [TRIGGER, "SELECT 1;"]),
        ("BEGIN; SELECT 1; END;", ["BEGIN;", "SELECT 1;", "END;"]),
    ],
)
def test_split(sql, expected):
    assert split(sql, "sqlite") == expected
