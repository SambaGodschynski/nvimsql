"""Driver registry. Modules are imported only when they are needed."""

from importlib import import_module

from nvimsql.drivers.base import Driver

DRIVERS = {
    "sqlite": ("nvimsql.drivers.sqlite", "SqliteDriver"),
}


def create_driver(name: str) -> Driver:
    if name not in DRIVERS:
        raise ValueError(f"unknown driver: {name} (available: {', '.join(DRIVERS)})")
    module, class_name = DRIVERS[name]
    return getattr(import_module(module), class_name)()
