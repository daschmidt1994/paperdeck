"""The workflow is identified by this server's webhook URL, never by its name."""

from __future__ import annotations

import copy

import pytest
import respx
from fake_paperless import FakePaperless

from app.paperless import Connection
from app.workflow import ensure_workflow

CONN = Connection(base_url="https://paperless.example.com", token="t")
URL = "https://push.example.com/api/v1/hooks/paperless/instance-1"


def workflow(wid: int, name: str, url: str) -> dict:
    return {
        "id": wid,
        "name": name,
        "enabled": True,
        "actions": [
            {"id": wid, "type": 4, "webhook": {"url": url, "headers": {"X-Paperdeck-Secret": "old"}}}
        ],
    }


HOSTED = workflow(1, "Paperdeck Push", "https://relay.example.com/v1/hooks/abc")


@pytest.fixture
def paperless():
    with respx.mock() as router:
        yield FakePaperless(router)


def hook(wf: dict) -> dict:
    return wf["actions"][0]["webhook"]


async def test_the_hosted_workflow_is_left_alone(paperless) -> None:
    paperless.workflows.append(copy.deepcopy(HOSTED))
    _, created = await ensure_workflow(CONN, URL, "s1")
    assert created
    assert paperless.workflows[0] == HOSTED
    assert paperless.workflows[1]["name"] == "Paperdeck Push (self-hosted)"
    assert hook(paperless.workflows[1])["url"] == URL
    workflow_id, created = await ensure_workflow(CONN, URL, "s2")
    assert (workflow_id, created) == (2, False)
    assert hook(paperless.workflows[1])["headers"] == {"X-Paperdeck-Secret": "s2"}
    assert len(paperless.workflows) == 2


@pytest.mark.parametrize(
    "old_url", [URL, "http://old-host.example.com/push/api/v1/hooks/paperless/instance-1"]
)
async def test_a_legacy_workflow_of_this_instance_is_adopted(paperless, old_url) -> None:
    paperless.workflows.append(workflow(1, "Paperdeck Push", old_url))
    workflow_id, created = await ensure_workflow(CONN, URL, "new")
    assert (workflow_id, created) == (1, False)
    [adopted] = paperless.workflows
    assert adopted["name"] == "Paperdeck Push (self-hosted)"
    assert hook(adopted)["url"] == URL
    assert hook(adopted)["headers"] == {"X-Paperdeck-Secret": "new"}


async def test_another_instance_gets_its_own_workflow(paperless) -> None:
    other = URL.replace("instance-1", "instance-2")
    await ensure_workflow(CONN, other, "a")
    _, created = await ensure_workflow(CONN, URL, "b")
    assert created
    assert [w["name"] for w in paperless.workflows] == [
        "Paperdeck Push (self-hosted)",
        "Paperdeck Push (self-hosted) 2",
    ]
    assert hook(paperless.workflows[0])["url"] == other
