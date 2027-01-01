import pytest

from nvimsql.drivers import create_driver


@pytest.fixture
def db():
    driver = create_driver("sqlite")
    driver.connect({"path": ":memory:"})
    driver.execute("CREATE TABLE a (x)", 10)
    yield driver
    driver.close()


def test_results(db):
    created = db.execute("CREATE TABLE b (x)", 10)
    assert (created.columns, created.affected) == (None, None)
    assert db.execute("INSERT INTO a VALUES (1), (2), (3)", 10).affected == 3
    assert db.execute("UPDATE a SET x = 0 WHERE x = 9", 10).affected == 0
    with_update = "WITH c AS (SELECT 1 AS y) UPDATE a SET x = x WHERE x IN (SELECT y FROM c)"
    assert db.execute(with_update, 10).affected == 1


def test_max_rows(db):
    db.execute("INSERT INTO a VALUES (1), (2), (3)", 10)
    result = db.execute("SELECT x FROM a", 2)
    assert (result.columns, result.rows, result.truncated) == (["x"], [(1,), (2,)], True)
    assert not db.execute("SELECT x FROM a", 3).truncated


def test_truncated_returning_is_committed(tmp_path):
    drivers = [create_driver("sqlite") for _ in range(2)]
    for driver in drivers:
        driver.connect({"path": str(tmp_path / "t.db"), "create": True})
    drivers[0].execute("CREATE TABLE a (x)", 10)
    drivers[0].execute("INSERT INTO a VALUES (1), (2), (3) RETURNING x", 1)
    assert drivers[1].execute("SELECT count(*) FROM a", 10).rows == [(3,)]
    for driver in drivers:
        driver.close()


def test_invalid_utf8_is_shown(db):
    assert db.execute("SELECT CAST(x'ff41' AS TEXT)", 10).rows == [("\ufffdA",)]


def test_missing_database_is_not_created(tmp_path):
    path = tmp_path / "typo.db"
    with pytest.raises(FileNotFoundError, match="database not found: .*typo.db"):
        create_driver("sqlite").connect({"path": str(path)})
    assert not path.exists()


def test_configuration_errors():
    with pytest.raises(ValueError, match="path"):
        create_driver("sqlite").connect({})
    with pytest.raises(ValueError, match="unknown driver: oracle"):
        create_driver("oracle")
