"""Split SQL text into single statements."""

import re
import sqlite3
from collections.abc import Callable
from dataclasses import dataclass


@dataclass(frozen=True)
class Dialect:
    # Strings and quoted identifiers. Unterminated ones extend to the end.
    quoted: re.Pattern
    nested_comments: bool
    # Decides whether the text up to a semicolon is a whole statement. Gets the
    # original text and a copy in which comments and quoted parts are blanked.
    is_complete: Callable[[str, str], bool]


_CREATE_ROUTINE = re.compile(r"\s*CREATE\s+(OR\s+REPLACE\s+)?(FUNCTION|PROCEDURE)\b", re.IGNORECASE)
_BODY_WORD = re.compile(r"\b(BEGIN|CASE|END)\b", re.IGNORECASE)


def _postgres_is_complete(_sql: str, code: str) -> bool:
    """The same rules as in psql: semicolons inside parentheses (CREATE RULE)
    and in BEGIN ATOMIC ... END bodies do not end a statement."""
    if code.count("(") > code.count(")"):
        return False
    depth = 0
    if _CREATE_ROUTINE.match(code):
        for word in _BODY_WORD.findall(code):
            if word.upper() == "END":
                depth = max(0, depth - 1)
            elif depth or word.upper() == "BEGIN":
                depth += 1
    return depth == 0


DIALECTS = {
    "sqlite": Dialect(
        quoted=re.compile(
            r"'[^']*(?:'|\Z)"
            r'|"[^"]*(?:"|\Z)'
            r"|`[^`]*(?:`|\Z)"
            r"|\[[^\]]*(?:\]|\Z)"
        ),
        nested_comments=False,
        is_complete=lambda sql, _code: sqlite3.complete_statement(sql),  # knows about triggers
    ),
    "postgres": Dialect(
        quoted=re.compile(
            r"(?<![\w$])[eE]'(?:[^'\\]|\\.|'')*(?:'|\Z)"
            r"|'[^']*(?:'|\Z)"
            r'|"[^"]*(?:"|\Z)'
            r"|(?<![\w$])\$((?:[^\W\d]\w*)?)\$.*?(?:\$\1\$|\Z)",
            re.DOTALL,
        ),
        nested_comments=True,
        is_complete=_postgres_is_complete,
    ),
}


def split(sql: str, dialect_name: str) -> list[str]:
    """Return the statements in sql, leaving out empty and comment-only ones."""
    dialect = DIALECTS[dialect_name]
    statements = []
    start = position = 0
    code = []  # the current statement without comments and quoted parts

    while position < len(sql):
        if end := _comment_end(sql, position, dialect.nested_comments):
            code.append(" ")
            position = end
        elif match := dialect.quoted.match(sql, position):
            code.append("''")
            position = match.end()
        else:
            char = sql[position]
            position += 1
            if char != ";":
                code.append(char)
            elif not "".join(code).strip():
                start, code = position, []
            elif dialect.is_complete(sql[start:position], "".join(code)):
                statements.append(sql[start:position].strip())
                start, code = position, []
            else:
                code.append(char)

    if "".join(code).strip():
        statements.append(sql[start:].strip())
    return statements


def _comment_end(sql: str, position: int, nested: bool) -> int | None:
    """End of the comment that starts at position, or None if there is none."""
    if sql.startswith("--", position):
        end = sql.find("\n", position)
        return len(sql) if end < 0 else end
    if not sql.startswith("/*", position):
        return None
    depth = 1
    position += 2
    while depth:
        close = sql.find("*/", position)
        if close < 0:
            return len(sql)
        opening = sql.find("/*", position, close) if nested else -1
        depth += 1 if opening >= 0 else -1
        position = (opening if opening >= 0 else close) + 2
    return position
