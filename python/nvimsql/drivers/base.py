"""Interface that every database driver implements."""

from abc import ABC, abstractmethod
from dataclasses import dataclass, field


@dataclass
class Result:
    columns: list[str] | None = None  # None: no result set
    rows: list[tuple] = field(default_factory=list)
    affected: int | None = None
    truncated: bool = False


@dataclass
class Table:
    name: str
    word: str  # the name as it has to be written in SQL, quoted if necessary
    schema: str
    schema_word: str
    visible: bool  # can be used without the schema
    kind: str  # "table" or "view"
    columns: list[dict]  # name, word, type


@dataclass
class Function:
    name: str
    word: str
    schema: str
    schema_word: str
    visible: bool
    arguments: str
    kind: str = "function"


@dataclass
class Schema:
    tables: list[Table] = field(default_factory=list)
    functions: list[Function] = field(default_factory=list)


class Driver(ABC):
    """All methods except cancel() are called from the same thread."""

    name: str
    dialect: str  # key in splitter.DIALECTS

    @abstractmethod
    def connect(self, options: dict) -> None: ...

    @abstractmethod
    def execute(self, sql: str, max_rows: int) -> Result:
        """Run one statement and return at most max_rows rows."""

    def schema(self) -> Schema:
        """Names for the completion, without system objects."""
        return Schema()

    def is_usable(self) -> bool:
        """False if the connection was lost and has to be opened again."""
        return True

    @abstractmethod
    def cancel(self) -> None:
        """Interrupt the running statement. Called from another thread,
        possibly more than once and while nothing is running."""

    @abstractmethod
    def close(self) -> None: ...
