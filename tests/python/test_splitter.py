import pytest

from nvimsql.splitter import split

TRIGGER = """CREATE TRIGGER t AFTER INSERT ON a BEGIN
  UPDATE a SET x = CASE WHEN 1 THEN 2 END;
  DELETE FROM b;
END;"""


ROUTINE = """CREATE OR REPLACE FUNCTION f(x int) RETURNS int BEGIN ATOMIC
  SELECT CASE WHEN x > 1 THEN 1 END;
  SELECT 2;
END;"""


@pytest.mark.parametrize(
    "sql, expected",
    [
        ("DO $$ BEGIN a; END $$; SELECT 2;", ["DO $$ BEGIN a; END $$;", "SELECT 2;"]),
        ("SELECT $a$ ; $$ ; $a$; SELECT 2;", ["SELECT $a$ ; $$ ; $a$;", "SELECT 2;"]),
        ("SELECT $1; SELECT a$b$c; SELECT 2;", ["SELECT $1;", "SELECT a$b$c;", "SELECT 2;"]),
        (r"SELECT E'\';'''; SELECT 2;", [r"SELECT E'\';''';", "SELECT 2;"]),
        (r"SELECT '\'; SELECT 2;", [r"SELECT '\';", "SELECT 2;"]),
        ("/* a /* b; */ ; */ SELECT 1; SELECT 2;", ["/* a /* b; */ ; */ SELECT 1;", "SELECT 2;"]),
        ("SELECT a[1]; SELECT '[';", ["SELECT a[1];", "SELECT '[';"]),
        (
            "CREATE RULE r AS ON INSERT TO a DO (SELECT 1; SELECT 2); SELECT 3;",
            ["CREATE RULE r AS ON INSERT TO a DO (SELECT 1; SELECT 2);", "SELECT 3;"],
        ),
        (ROUTINE + " SELECT 1;", [ROUTINE, "SELECT 1;"]),
        ("BEGIN; SELECT 1; END;", ["BEGIN;", "SELECT 1;", "END;"]),
    ],
)
def test_split_postgres(sql, expected):
    assert split(sql, "postgres") == expected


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
