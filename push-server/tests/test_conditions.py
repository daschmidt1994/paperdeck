from __future__ import annotations

import pytest
from pydantic import ValidationError

from app.conditions import DocFacts, evaluate, validate_tree
from app.domain import quiet_release_time

TREE = {
    "kind": "group",
    "op": "and",
    "children": [
        {"kind": "tags", "mode": "any", "ids": [1, 2]},
        {
            "kind": "group",
            "op": "or",
            "children": [
                {"kind": "correspondent", "ids": [10]},
                {"kind": "document_type", "ids": [20], "negate": True},
            ],
        },
    ],
}


def facts(**kw) -> DocFacts:
    return DocFacts(**kw)


def test_empty_tree_matches_everything():
    assert evaluate(None, facts()) and evaluate({"kind": "group", "op": "and", "children": []}, facts())


def test_and_or_groups():
    assert evaluate(TREE, facts(tags={2}, correspondent=10))
    assert evaluate(TREE, facts(tags={1}, document_type=5))  # second branch: type is not 20
    assert not evaluate(TREE, facts(tags={1}, document_type=20, correspondent=11))
    assert not evaluate(TREE, facts(tags={3}, correspondent=10))


@pytest.mark.parametrize(
    ("mode", "tags", "expected"),
    [
        ("any", {3}, True),
        ("any", {9}, False),
        ("all", {3, 4}, True),
        ("all", {3}, False),
        ("none", {9}, True),
        ("none", {3}, False),
    ],
)
def test_tag_modes(mode, tags, expected):
    assert evaluate({"kind": "tags", "mode": mode, "ids": [3, 4]}, facts(tags=tags)) is expected


def test_storage_path_and_changed_tag():
    assert evaluate({"kind": "storage_path", "ids": [4]}, facts(storage_path=4))
    assert not evaluate({"kind": "storage_path", "ids": [4]}, facts(storage_path=None))
    assert evaluate({"kind": "changed_tag", "ids": [7]}, facts(changed_tags={7}))
    assert not evaluate({"kind": "changed_tag", "ids": [7]}, facts())


@pytest.mark.parametrize(
    ("operator", "value", "actual", "expected"),
    [
        ("eq", "EUR100.00", "EUR100.00", True),
        ("gt", "100", "EUR150.50", True),
        ("lt", "100", "EUR150.50", False),
        ("gte", "2026-01-01", "2026-01-01", True),
        ("lt", "2026-06-01", "2026-05-31", True),
        ("gt", "2026-06-01", "2026-05-31", False),
        ("eq", True, True, True),
        ("ne", 3, 4, True),
        ("contains", "abc", "xxABCxx", True),
        ("contains", 3, [1, 3], True),
        ("exists", None, "x", True),
        ("not_exists", None, None, True),
    ],
)
def test_custom_field_operators(operator, value, actual, expected):
    cond = {"kind": "custom_field", "field_id": 4, "operator": operator, "value": value}
    assert evaluate(cond, facts(custom_fields={4: actual})) is expected


def test_custom_field_missing_value():
    cond = {"kind": "custom_field", "field_id": 4, "operator": "eq", "value": "x"}
    assert not evaluate(cond, facts())
    assert evaluate({**cond, "operator": "ne"}, facts())
    assert evaluate({**cond, "operator": "not_exists"}, facts())


def test_from_document_reads_custom_fields():
    f = DocFacts.from_document(
        {"tags": [1], "correspondent": 3, "custom_fields": [{"field": 4, "value": "2026-01-01"}]}
    )
    assert f.tags == {1} and f.custom_fields == {4: "2026-01-01"}


@pytest.mark.parametrize(
    "bad",
    [
        {"kind": "tags", "mode": "x", "ids": [1]},
        {"kind": "tags", "ids": []},
        {"kind": "nope"},
        {"kind": "group", "op": "xor"},
    ],
)
def test_invalid_trees_rejected(bad):
    with pytest.raises(ValidationError):
        validate_tree(bad)


def test_quiet_window_across_midnight():
    from datetime import UTC, datetime

    # 22:00-07:00 Vienna (UTC+1 in winter)
    inside = datetime(2026, 12, 19, 22, 30, tzinfo=UTC)  # 23:30 local
    release = quiet_release_time("22:00", "07:00", "Europe/Vienna", inside)
    assert release == datetime(2026, 12, 20, 6, 0, tzinfo=UTC)
    early = datetime(2026, 12, 20, 3, 0, tzinfo=UTC)  # 04:00 local, same night
    assert quiet_release_time("22:00", "07:00", "Europe/Vienna", early) == datetime(
        2026, 12, 20, 6, 0, tzinfo=UTC
    )
    assert (
        quiet_release_time("22:00", "07:00", "Europe/Vienna", datetime(2026, 12, 19, 12, 0, tzinfo=UTC))
        is None
    )
    assert quiet_release_time(None, None, "UTC", inside) is None
    assert quiet_release_time("13:00", "13:00", "UTC", inside) is None  # empty window


def test_quiet_window_same_day():
    from datetime import UTC, datetime

    assert quiet_release_time("12:00", "14:00", "UTC", datetime(2026, 1, 1, 13, 0, tzinfo=UTC)) == datetime(
        2026, 1, 1, 14, 0, tzinfo=UTC
    )
    assert quiet_release_time("12:00", "14:00", "UTC", datetime(2026, 1, 1, 14, 0, tzinfo=UTC)) is None
