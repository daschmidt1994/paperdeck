"""Create/update the "Paperdeck Push" workflow on a Paperless-ngx server.

Contract (docs/research/paperless-ngx-3.6.2-openapi.json): ``/api/workflows/`` with triggers of type 2
(Document Added) and 3 (Document Updated) and an action of type 4 (Webhook, ``WorkflowActionWebhook``).
Placeholders ``{{doc_id}}`` and ``{{doc_url}}`` are documented in the Paperless-ngx usage docs
("Workflow placeholders", available for added/updated triggers).
"""

from __future__ import annotations

from typing import Any
from urllib.parse import urlsplit

from .paperless import Connection, PaperlessClient, PaperlessError

WORKFLOW_NAME = "Paperdeck Push (self-hosted)"
# Name used before the hosted relay took "Paperdeck Push" for its own workflow.
LEGACY_WORKFLOW_NAME = "Paperdeck Push"
HOOK_PATH = "/api/v1/hooks/paperless/"
SECRET_HEADER = "X-Paperdeck-Secret"  # noqa: S105 - header name, not a secret
TRIGGER_ADDED, TRIGGER_UPDATED = 2, 3
ACTION_WEBHOOK = 4


def webhook_action(url: str, secret: str, existing: dict[str, Any] | None = None) -> dict[str, Any]:
    base = dict(existing or {})
    base.update(
        {
            "url": url,
            "use_params": base.get("use_params", True),
            "as_json": base.get("as_json", True),
            "params": base.get("params") or {"doc_id": "{{doc_id}}", "doc_url": "{{doc_url}}"},
            "body": base.get("body"),
            "headers": {**(base.get("headers") or {}), SECRET_HEADER: secret},
            "include_document": False,  # never ship document content to the push server
        }
    )
    return base


def is_own_hook(action: dict[str, Any], url: str) -> bool:
    """Whether the action calls this server's webhook of this instance, possibly under an older public URL."""
    if action.get("type") != ACTION_WEBHOOK:
        return False
    own = urlsplit(url).path
    own = own[own.find(HOOK_PATH) :].rstrip("/")  # includes the instance id
    return urlsplit((action.get("webhook") or {}).get("url") or "").path.rstrip("/").endswith(own)


def free_name(taken: set[str]) -> str:
    """Workflow names are unique in Paperless; several instances may share one Paperless server."""
    name, number = WORKFLOW_NAME, 2
    while name in taken:
        name, number = f"{WORKFLOW_NAME} {number}", number + 1
    return name


def new_workflow_body(url: str, secret: str, name: str = WORKFLOW_NAME) -> dict[str, Any]:
    return {
        "name": name,
        "order": 0,
        "enabled": True,
        "triggers": [
            {"type": TRIGGER_ADDED, "sources": [1, 2, 3, 4]},
            {"type": TRIGGER_UPDATED, "sources": [1, 2, 3, 4]},
        ],
        "actions": [{"type": ACTION_WEBHOOK, "webhook": webhook_action(url, secret)}],
    }


async def ensure_workflow(conn: Connection, url: str, secret: str) -> tuple[int, bool]:
    """Idempotently create the workflow, or only repoint the webhook URL/secret of an existing one.

    The workflow is identified by its webhook URL, never by its name, so the "Paperdeck Push" workflow of the
    hosted relay is left alone.
    """
    async with PaperlessClient(conn) as client:
        workflows: list[dict[str, Any]] = []
        async for page in client.pages("/api/workflows/", page_size=100, max_pages=10):
            workflows.extend(page)
        own = [w for w in workflows if any(is_own_hook(a, url) for a in w.get("actions") or [])]
        if not own:
            name = free_name({w.get("name") for w in workflows})
            created = await client.send("POST", "/api/workflows/", new_workflow_body(url, secret, name))
            return int(created["id"]), True

        existing = next((w for w in own if w.get("enabled", True)), own[0])
        actions = existing.get("actions") or []
        hook = next(a for a in actions if is_own_hook(a, url))
        hook["webhook"] = webhook_action(url, secret, hook.get("webhook"))
        changes: dict[str, Any] = {"actions": actions}
        if existing.get("name") == LEGACY_WORKFLOW_NAME:
            changes["name"] = free_name({w.get("name") for w in workflows})
        updated = await client.send("PATCH", f"/api/workflows/{existing['id']}/", changes)
        return int(updated.get("id", existing["id"])), False


__all__ = ["WORKFLOW_NAME", "PaperlessError", "ensure_workflow", "new_workflow_body", "webhook_action"]
