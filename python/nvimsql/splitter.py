"""Split SQL text into single statements."""

import re
import sqlite3
from collections.abc import Callable
from dataclasses import dataclass


@dataclass(frozen=True)
class Dialect:
    # Matches everything in which a semicolon does not end a statement.
    # Unterminated strings and comments extend to the end of the text.
    skip: re.Pattern
    comment: re.Pattern
    # Decides whether the text up to a semicolon is a whole statement.
    is_complete: Callable[[str], bool]


_COMMENT = r"--[^\n]*|/\*.*?(?:\*/|\Z)"

DIALECTS = {
    "sqlite": Dialect(
        skip=re.compile(
            _COMMENT + r"|'[^']*(?:'|\Z)"
            r'|"[^"]*(?:"|\Z)'
            r"|`[^`]*(?:`|\Z)"
            r"|\[[^\]]*(?:\]|\Z)",
            re.DOTALL,
        ),
        comment=re.compile(_COMMENT, re.DOTALL),
        is_complete=sqlite3.complete_statement,  # knows about triggers
    ),
}


def split(sql: str, dialect_name: str) -> list[str]:
    """Return the statements in sql, leaving out empty and comment-only ones."""
    dialect = DIALECTS[dialect_name]
    statements = []
    start = position = 0
    has_code = False

    while position < len(sql):
        if match := dialect.skip.match(sql, position):
            if not dialect.comment.match(sql, position):
                has_code = True
            position = match.end()
            continue
        char = sql[position]
        position += 1
        if char != ";":
            has_code = has_code or not char.isspace()
        elif not has_code:
            start = position
        elif dialect.is_complete(sql[start:position]):
            statements.append(sql[start:position].strip())
            start, has_code = position, False

    if has_code:
        statements.append(sql[start:].strip())
    return statements
