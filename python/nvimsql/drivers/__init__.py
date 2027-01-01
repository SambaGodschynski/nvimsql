"""Driver registry. Modules are imported only when they are needed."""

import sys
from importlib import import_module

from nvimsql.drivers.base import Driver

DRIVERS = {
    "sqlite": ("nvimsql.drivers.sqlite", "SqliteDriver"),
    "postgres": ("nvimsql.drivers.postgres", "PostgresDriver"),
}


def create_driver(name: str) -> Driver:
    if name not in DRIVERS:
        raise ValueError(f"unknown driver: {name} (available: {', '.join(DRIVERS)})")
    module, class_name = DRIVERS[name]
    try:
        return getattr(import_module(module), class_name)()
    except ImportError as error:
        raise RuntimeError(
            f"{error} - run :SqlInstall to set up the {name} driver (Python: {sys.executable})"
        ) from error
