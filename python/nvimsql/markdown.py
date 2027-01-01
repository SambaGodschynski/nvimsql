"""Find ```sql blocks in a Markdown document."""

import re
from dataclasses import dataclass

# Any indentation is fine, so that blocks also work in nested lists.
_OPEN = re.compile(r"([ \t]*)(`{3,}|~{3,})(.*)")


_DATABASE = re.compile(r"[ \t]*--[ \t]*db:[ \t]*(.*?)\s*", re.IGNORECASE)


class MarkdownError(Exception):
    pass


@dataclass(frozen=True)
class Block:
    start_line: int  # line of the opening fence, 0-based
    end_line: int  # line of the closing fence, 0-based
    start: int  # character offsets of the content in the document
    end: int
    indent: str  # whitespace before the opening fence


def find_blocks(text: str) -> list[Block]:
    """Return all SQL blocks."""
    blocks = []
    fence = None  # opening fence of the current code block
    is_sql = False
    indent = ""
    open_line = content_start = offset = 0

    for number, line in enumerate(text.split("\n")):
        next_offset = offset + len(line) + 1
        if fence:
            closing = line.strip()
            if len(closing) >= len(fence) and set(closing) == {fence[0]}:
                if is_sql:
                    blocks.append(Block(open_line, number, content_start, offset, indent))
                fence = None
        elif match := _OPEN.match(line):
            spaces, marker, info = match.groups()
            if marker[0] == "~" or "`" not in info:
                fence, indent = marker, spaces
                is_sql = info.split()[:1] != [] and info.split()[0].lower() == "sql"
                open_line, content_start = number, next_offset
        offset = next_offset

    if fence and is_sql:
        raise MarkdownError(f"SQL block in line {open_line + 1} has no closing fence")
    return blocks


def connection_name(sql: str) -> str | None:
    """Return the name given by a "-- db: name" comment at the top of a block.

    The comment may follow other comment lines, but not SQL. It is an error
    there, because the SQL would otherwise run on the wrong database.
    """
    name = None
    in_header = True
    for line in sql.split("\n"):
        if match := _DATABASE.fullmatch(line):
            if not in_header or name is not None:
                raise MarkdownError(f'"{line.strip()}" must be the first comment of its SQL block')
            name = match[1]
        elif line.strip() and not line.lstrip().startswith("--"):
            in_header = False
    return name


def position_to_offset(text: str, line: int, column: int | None) -> int:
    """Convert a 0-based line and byte column to a character offset.

    A column of None, or one past the end, means the end of the line.
    """
    lines = text.split("\n")
    if line >= len(lines):
        return len(text)
    offset = sum(len(previous) + 1 for previous in lines[:line])
    if column is None:
        return offset + len(lines[line])
    return offset + len(lines[line].encode()[:column].decode(errors="ignore"))
