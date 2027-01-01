"""Turn results into Markdown tables."""

import re
import unicodedata

from nvimsql.drivers.base import Result

_SPECIAL = re.compile(r"[\\|`*<]")
_CONTROL = re.compile(r"[\x00-\x1f\x7f]")


def format_result(result: Result, max_cell_width: int) -> list[str]:
    if result.columns is None:
        if result.affected is None:
            return format_table(["status"], [("OK",)], max_cell_width)
        return format_table(["rows affected"], [(result.affected,)], max_cell_width)
    rows = list(result.rows)
    if result.truncated:
        rows.append(("… truncated",) + ("…",) * (len(result.columns) - 1))
    return format_table(result.columns, rows, max_cell_width)


def format_error(message: str) -> list[str]:
    """Error messages are never shortened."""
    return format_table(["error"], [(message,)], None)


def format_table(columns, rows, max_cell_width: int | None) -> list[str]:
    table = [[_cell(value, max_cell_width) for value in row] for row in [columns, *rows]]
    widths = [max(3, *map(_width, column)) for column in zip(*table)]
    lines = [
        "| " + " | ".join(c + " " * (w - _width(c)) for c, w in zip(row, widths)) + " |"
        for row in table
    ]
    lines.insert(1, "|" + "|".join("-" * (width + 2) for width in widths) + "|")
    return lines


def _cell(value, max_width: int | None) -> str:
    if value is None:
        return "NULL"
    if isinstance(value, bool):
        return str(value).lower()
    if isinstance(value, (bytes, bytearray, memoryview)):
        size = len(bytes(value))
        return f"{size} byte" + ("" if size == 1 else "s")
    text = str(value).replace("\r\n", "\n").replace("\r", "\n")
    if max_width is not None and len(text) > max_width:
        text = text[: max_width - 1] + "…"
    text = _SPECIAL.sub(r"\\\g<0>", text)
    text = text.replace("\n", "<br>").replace("\t", " ")
    return _CONTROL.sub("\ufffd", text)


def _width(text: str) -> int:
    """Number of terminal columns the text takes up."""
    return sum(
        0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in "WF" else 1
        for c in text
    )
