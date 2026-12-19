"""Rule/reminder condition trees (AND/OR groups) and their evaluation against document facts."""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Annotated, Any, Literal

from pydantic import BaseModel, Field, TypeAdapter


class Group(BaseModel):
    kind: Literal["group"] = "group"
    op: Literal["and", "or"] = "and"
    children: list[Node] = Field(default_factory=list, max_length=50)


class TagsCond(BaseModel):
    kind: Literal["tags"] = "tags"
    mode: Literal["any", "all", "none"] = "any"
    ids: list[int] = Field(min_length=1)


class IdCond(BaseModel):
    kind: Literal["correspondent", "document_type", "storage_path"]
    ids: list[int] = Field(min_length=1)
    negate: bool = False


class ChangedTagCond(BaseModel):
    """Matches tag_added / tag_removed events whose changed tag is one of ``ids``."""

    kind: Literal["changed_tag"] = "changed_tag"
    ids: list[int] = Field(min_length=1)


class CustomFieldCond(BaseModel):
    kind: Literal["custom_field"] = "custom_field"
    field_id: int
    operator: Literal["eq", "ne", "gt", "gte", "lt", "lte", "contains", "exists", "not_exists"] = "eq"
    value: Any = None


Node = Annotated[Group | TagsCond | IdCond | ChangedTagCond | CustomFieldCond, Field(discriminator="kind")]
Group.model_rebuild()
_adapter: TypeAdapter[Node] = TypeAdapter(Node)


def validate_tree(tree: dict[str, Any] | None) -> dict[str, Any] | None:
    """Validate and normalise a stored/submitted condition tree (``None`` = match everything)."""
    if tree is None:
        return None
    return _adapter.validate_python(tree).model_dump(mode="json")


@dataclass
class DocFacts:
    tags: set[int] = field(default_factory=set)
    correspondent: int | None = None
    document_type: int | None = None
    storage_path: int | None = None
    custom_fields: dict[int, Any] = field(default_factory=dict)
    changed_tags: set[int] = field(default_factory=set)

    @classmethod
    def from_document(cls, doc: dict[str, Any], changed_tags: set[int] | None = None) -> DocFacts:
        cfs = {
            int(cf["field"]): cf.get("value")
            for cf in doc.get("custom_fields") or []
            if isinstance(cf, dict) and cf.get("field") is not None
        }
        return cls(
            tags={int(t) for t in doc.get("tags") or []},
            correspondent=doc.get("correspondent"),
            document_type=doc.get("document_type"),
            storage_path=doc.get("storage_path"),
            custom_fields=cfs,
            changed_tags=changed_tags or set(),
        )


def _num(value: Any) -> float | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, str):
        value = re.sub(r"^[A-Za-z]{3}(?=-?\d)", "", value.strip())  # monetary fields look like "EUR12.50"
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def _cf_match(cond: CustomFieldCond, facts: DocFacts) -> bool:
    present = cond.field_id in facts.custom_fields and facts.custom_fields[cond.field_id] is not None
    actual = facts.custom_fields.get(cond.field_id)
    if cond.operator == "exists":
        return present
    if cond.operator == "not_exists":
        return not present
    if not present:
        return cond.operator == "ne"
    expected = cond.value
    if cond.operator in ("eq", "ne"):
        if isinstance(actual, bool) or isinstance(expected, bool):
            equal = actual == expected
        else:
            a, e = _num(actual), _num(expected)
            equal = (
                a == e if a is not None and e is not None else str(actual).lower() == str(expected).lower()
            )
        return equal if cond.operator == "eq" else not equal
    if cond.operator == "contains":
        if isinstance(actual, list):
            wanted = expected if isinstance(expected, list) else [expected]
            return all(w in actual for w in wanted)
        return str(expected).lower() in str(actual).lower()
    a, e = _num(actual), _num(expected)
    if a is not None and e is not None and not _looks_like_date(actual):
        left, right = a, e
    else:
        left, right = str(actual), str(expected)  # ISO dates compare correctly as strings
    return {"gt": left > right, "gte": left >= right, "lt": left < right, "lte": left <= right}[cond.operator]


def _looks_like_date(value: Any) -> bool:
    return isinstance(value, str) and len(value) >= 10 and value[4] == "-" and value[7] == "-"


def _eval(node: Group | TagsCond | IdCond | ChangedTagCond | CustomFieldCond, facts: DocFacts) -> bool:
    if isinstance(node, Group):
        if not node.children:
            return True
        results = (_eval(child, facts) for child in node.children)
        return all(results) if node.op == "and" else any(results)
    if isinstance(node, TagsCond):
        ids = set(node.ids)
        if node.mode == "any":
            return bool(ids & facts.tags)
        if node.mode == "all":
            return ids <= facts.tags
        return not (ids & facts.tags)
    if isinstance(node, IdCond):
        hit = getattr(facts, node.kind) in node.ids
        return not hit if node.negate else hit
    if isinstance(node, ChangedTagCond):
        return bool(set(node.ids) & facts.changed_tags)
    return _cf_match(node, facts)


def evaluate(tree: dict[str, Any] | None, facts: DocFacts) -> bool:
    if not tree:
        return True
    return _eval(_adapter.validate_python(tree), facts)
