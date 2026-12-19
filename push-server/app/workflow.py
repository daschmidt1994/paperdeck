"""Create/update the "Paperdeck Push" workflow on a Paperless-ngx server.

Contract (docs/research/paperless-ngx-3.6.2-openapi.json): ``/api/workflows/`` with triggers of type 2
(Document Added) and 3 (Document Updated) and an action of type 4 (Webhook, ``WorkflowActionWebhook``).
Placeholders ``{{doc_id}}`` and ``{{doc_url}}`` are documented in the Paperless-ngx usage docs
("Workflow placeholders", available for added/updated triggers).
"""

from __future__ import annotations

from typing import Any

from .paperless import Connection, PaperlessClient, PaperlessError

WORKFLOW_NAME = "Paperdeck Push"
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


def new_workflow_body(url: str, secret: str) -> dict[str, Any]:
    return {
        "name": WORKFLOW_NAME,
        "order": 0,
        "enabled": True,
        "triggers": [
            {"type": TRIGGER_ADDED, "sources": [1, 2, 3, 4]},
            {"type": TRIGGER_UPDATED, "sources": [1, 2, 3, 4]},
        ],
        "actions": [{"type": ACTION_WEBHOOK, "webhook": webhook_action(url, secret)}],
    }


async def ensure_workflow(conn: Connection, url: str, secret: str) -> tuple[int, bool]:
    """Idempotently create the workflow, or only repoint the webhook URL/secret of an existing one."""
    async with PaperlessClient(conn) as client:
        existing = None
        async for page in client.pages("/api/workflows/", page_size=100, max_pages=10):
            existing = next((w for w in page if w.get("name") == WORKFLOW_NAME), None)
            if existing:
                break
        if existing is None:
            created = await client.send("POST", "/api/workflows/", new_workflow_body(url, secret))
            return int(created["id"]), True

        actions = existing.get("actions") or []
        hook = next(
            (
                a
                for a in actions
                if a.get("type") == ACTION_WEBHOOK
                and HOOK_PATH in ((a.get("webhook") or {}).get("url") or "")
            ),
            None,
        ) or next((a for a in actions if a.get("type") == ACTION_WEBHOOK), None)
        if hook is not None:
            hook["webhook"] = webhook_action(url, secret, hook.get("webhook"))
        else:
            actions.append({"type": ACTION_WEBHOOK, "webhook": webhook_action(url, secret)})
        updated = await client.send("PATCH", f"/api/workflows/{existing['id']}/", {"actions": actions})
        return int(updated.get("id", existing["id"])), False


__all__ = ["WORKFLOW_NAME", "PaperlessError", "ensure_workflow", "new_workflow_body", "webhook_action"]
