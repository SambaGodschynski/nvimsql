from nvimsql.drivers.base import Result
from nvimsql.formatter import format_error, format_result


def cell(value, width=80):
    line = format_result(Result(columns=["c"], rows=[(value,)]), width)[2]
    return line[2:-2].rstrip()


def test_table_is_aligned():
    result = Result(columns=["id", "name"], rows=[(1, "Alice"), (2, None), (3, "日本")])
    assert format_result(result, 80) == [
        "| id  | name  |",
        "|-----|-------|",
        "| 1   | Alice |",
        "| 2   | NULL  |",
        "| 3   | 日本  |",
    ]


def test_every_result_is_a_table():
    assert format_result(Result(), 80) == ["| status |", "|--------|", "| OK     |"]
    assert format_result(Result(affected=3), 80)[0] == "| rows affected |"
    assert format_result(Result(columns=["a"]), 80) == ["| a   |", "|-----|"]
    assert format_error("bad | thing")[2] == r"| bad \| thing |"


def test_cells_cannot_break_the_table():
    assert cell("a|b") == r"a\|b"
    assert cell("a\\|b") == r"a\\\|b"
    assert cell("<b>*x*`") == r"\<b>\*x\*\`"
    assert cell("a\r\nb\nc\td\x00") == "a<br>b<br>c d\ufffd"


def test_binary_and_long_values():
    assert cell(b"abc") == "3 bytes"
    assert cell(b"a") == "1 byte"
    assert cell("x" * 10, width=5) == "xxxx…"


def test_truncated_result_ends_with_a_hint():
    result = Result(columns=["a", "b"], rows=[(1, 2)], truncated=True)
    assert format_result(result, 80)[-1] == "| … truncated | …   |"
