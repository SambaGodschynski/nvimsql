"""Used by :checkhealth. Reads a JSON list of connections from stdin and
prints {"psycopg": version or null, "connections": [{"name", "ok", "message"}]}."""

import json
import sys
from concurrent.futures import ThreadPoolExecutor
from importlib.metadata import PackageNotFoundError, version

from nvimsql.drivers import create_driver


def check(connection: dict) -> dict:
    options = {key: value for key, value in connection.items() if key not in ("name", "create")}
    try:
        driver = create_driver(options.get("driver"))
        driver.connect(options)
        try:
            driver.execute("SELECT 1", 1)
        finally:
            driver.close()
        ok, message = True, "connected"
    except FileNotFoundError as error:
        ok = bool(connection.get("create"))
        message = "database will be created with the first run" if ok else str(error)
    except Exception as error:
        ok, message = False, str(error) or type(error).__name__
    return {"name": connection["name"], "ok": ok, "message": message}


def main() -> None:
    connections = json.load(sys.stdin)
    with ThreadPoolExecutor(max_workers=8) as executor:
        results = list(executor.map(check, connections))
    try:
        psycopg = version("psycopg")
    except PackageNotFoundError:
        psycopg = None
    json.dump({"psycopg": psycopg, "connections": results}, sys.stdout)


if __name__ == "__main__":
    main()
