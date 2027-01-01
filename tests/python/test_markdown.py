import pytest

from nvimsql.markdown import MarkdownError, connection_name, find_blocks, position_to_offset


def contents(text):
    return [text[block.start : block.end] for block in find_blocks(text)]


def test_finds_only_sql_blocks():
    text = "# T\n```sql\nSELECT 1;\n```\n```lua\nx()\n```\n~~~SQL dev\nSELECT 2;\n~~~\n"
    assert contents(text) == ["SELECT 1;\n", "SELECT 2;\n"]
    assert [block.end_line for block in find_blocks(text)] == [3, 9]


def test_sql_fence_inside_longer_fence_is_ignored():
    assert contents("````markdown\n```sql\nSELECT 1;\n```\n````") == []


def test_indented_blocks():
    text = "- a\n    - b\n        ```sql\n        SELECT 1;\n        ```\n\t```sql\nSELECT 2;\n```"
    assert contents(text) == ["        SELECT 1;\n", "SELECT 2;\n"]
    assert [block.indent for block in find_blocks(text)] == [" " * 8, "\t"]


def test_empty_block_and_crlf():
    assert contents("```sql\n```") == [""]
    assert contents("```sql\r\nSELECT 1;\r\n```\r\n") == ["SELECT 1;\r\n"]


def test_missing_closing_fence():
    with pytest.raises(MarkdownError, match="line 2"):
        find_blocks("text\n```sql\nSELECT 1;")
    assert find_blocks("```lua\nx()") == []


def test_connection_name():
    assert connection_name("SELECT 1;") is None
    assert connection_name("-- db: shop\nSELECT 1;") == "shop"
    assert connection_name("\n  --DB:my shop \r\nSELECT 1;") == "my shop"
    assert connection_name("-- a note\n-- db: shop\nSELECT 1;") == "shop"
    assert connection_name("SELECT 1; -- db: shop") is None


@pytest.mark.parametrize("sql", ["SELECT 1;\n-- db: shop", "-- db: a\n-- db: b\nSELECT 1;"])
def test_misplaced_connection_name(sql):
    with pytest.raises(MarkdownError, match="first comment"):
        connection_name(sql)


def test_position_counts_bytes():
    text = "äb\ncd"
    assert position_to_offset(text, 0, 2) == 1
    assert position_to_offset(text, 0, None) == 2
    assert position_to_offset(text, 1, 1) == 4
    assert position_to_offset(text, 1, 2147483647) == 5
    assert position_to_offset(text, 9, 0) == 5
