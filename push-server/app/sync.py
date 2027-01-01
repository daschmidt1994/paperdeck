"""Change detection against Paperless-ngx: polling and webhook handling.

Only ids and minimal per-document state (tag ids, correspondent, type, storage path, modified) are kept in
``doc_snapshots``; titles and contents are never stored.
"""

from __future__ import annotations

import asyncio
import logging
import random
import time
from datetime import timedelta
from typing import Any

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from .conditions import DocFacts
from .context import AppContext
from .db import utcnow
from .events import emit_event
from .models import DocSnapshot, Instance
from .paperless import Connection, PaperlessClient, PaperlessError, describe_error

log = logging.getLogger("paperdeck.sync")

DOC_FIELDS = "id,tags,correspondent,document_type,storage_path,modified,added,custom_fields"
BASELINE_FIELDS = "id,tags,correspondent,document_type,storage_path,modified"
MAX_SEEN_TASKS = 500
MAX_TRASH_IDS = 5000


# ---------------------------------------------------------------- document state -> events


def apply_document(
    db: Session,
    ctx: AppContext,
    inst: Instance,
    doc: dict[str, Any],
    inbox_tags: set[int],
    *,
    new_if_unseen: bool,
) -> None:
    """Compare ``doc`` with its snapshot, emit events for the differences and update the snapshot."""
    doc_id = int(doc["id"])
    modified = doc.get("modified")
    tags = {int(t) for t in doc.get("tags") or []}
    snap = db.get(DocSnapshot, (inst.id, doc_id))

    def emit(
        event_type: str,
        key: str,
        payload: dict[str, Any] | None = None,
        changed: set[int] | None = None,
        match_types: set[str] | None = None,
        key_type: str | None = None,
    ):
        f = DocFacts.from_document(doc, changed_tags=changed)
        emit_event(
            db,
            ctx,
            type=event_type,
            instance=inst,
            doc_id=doc_id,
            dedup_key=f"{key_type or event_type}:{inst.id}:{key}",
            payload=payload,
            facts=f,
            match_types=match_types,
        )

    if snap is None:
        if new_if_unseen:
            # One event per new document. In the inbox it gets the more specific type, but rules for either
            # type match. Both variants share the dedup key, so a document is only announced as new once.
            if tags & inbox_tags:
                emit(
                    "document_inbox",
                    str(doc_id),
                    {"new": True},
                    match_types={"document_added", "document_inbox"},
                    key_type="document_added",
                )
            else:
                emit("document_added", str(doc_id))
        db.add(
            DocSnapshot(
                instance_id=inst.id,
                doc_id=doc_id,
                tags=sorted(tags),
                correspondent=doc.get("correspondent"),
                document_type=doc.get("document_type"),
                storage_path=doc.get("storage_path"),
                modified=modified,
            )
        )
        return

    if snap.modified == modified:
        return
    old_tags = set(snap.tags)
    added, removed = tags - old_tags, old_tags - tags
    for tag in sorted(added):
        emit("tag_added", f"{doc_id}:{tag}:{modified}", {"tag": tag}, {tag})
    for tag in sorted(removed):
        emit("tag_removed", f"{doc_id}:{tag}:{modified}", {"tag": tag}, {tag})
    if added & inbox_tags:
        emit("document_inbox", f"{doc_id}:{modified}")
    other_changed = (
        snap.correspondent != doc.get("correspondent")
        or snap.document_type != doc.get("document_type")
        or snap.storage_path != doc.get("storage_path")
    )
    if other_changed or not (added or removed):
        emit("document_updated", f"{doc_id}:{modified}")
    snap.tags = sorted(tags)
    snap.correspondent = doc.get("correspondent")
    snap.document_type = doc.get("document_type")
    snap.storage_path = doc.get("storage_path")
    snap.modified = modified
    snap.touched_at = utcnow()


def _apply_batch(
    ctx: AppContext, instance_id: str, docs: list[dict[str, Any]], inbox: set[int], new_if_unseen: bool
) -> None:
    with ctx.scope() as db:
        inst = db.get(Instance, instance_id)
        if inst is None:
            return
        for doc in docs:
            apply_document(db, ctx, inst, doc, inbox, new_if_unseen=new_if_unseen)


async def inbox_tag_ids(client: PaperlessClient) -> set[int]:
    ids: set[int] = set()
    async for page in client.pages("/api/tags/", page_size=100, max_pages=20):
        ids |= {int(t["id"]) for t in page if t.get("is_inbox_tag")}
    return ids


# ---------------------------------------------------------------- polling


async def _baseline(ctx: AppContext, client: PaperlessClient, inst_id: str) -> dict[str, Any]:
    """First contact: remember what exists without emitting any events."""
    max_id, max_mod = 0, None
    async for page in client.pages(
        "/api/documents/", {"ordering": "id", "fields": BASELINE_FIELDS}, page_size=500, max_pages=2000
    ):
        await asyncio.to_thread(_apply_batch, ctx, inst_id, page, set(), False)
        for d in page:
            max_id = max(max_id, int(d["id"]))
            if d.get("modified") and (max_mod is None or d["modified"] > max_mod):
                max_mod = d["modified"]
    state: dict[str, Any] = {
        "initialized": True,
        "last_seen_doc_id": max_id,
        "modified_watermark": max_mod,
        "seen_tasks": [],
        "trash_ids": [],
        "trash_count": None,
    }
    try:
        tasks = await client.json(
            "/api/tasks/", {"task_type": "consume_file", "ordering": "-date_created", "page_size": 50}
        )
        state["seen_tasks"] = [
            t["id"] for t in _results(tasks) if t.get("status") in ("success", "failure", "revoked")
        ]
        trash = await client.json("/api/trash/", {"page_size": 1})
        state["trash_count"] = trash.get("count") if isinstance(trash, dict) else None
        state["trash_ids"] = await _trash_ids(client) if state["trash_count"] else []
    except PaperlessError as exc:
        state["warning"] = describe_error(exc)
    return state


def _results(data: Any) -> list[dict[str, Any]]:
    if isinstance(data, dict):
        return list(data.get("results", []))
    return list(data or [])


async def _trash_ids(client: PaperlessClient) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    async for page in client.pages("/api/trash/", page_size=50, max_pages=10):
        out.extend({"id": int(d["id"]), "deleted_at": d.get("deleted_at")} for d in page)
    return out


def _facts_from_snapshot(ctx: AppContext, instance_id: str, doc_id: int) -> DocFacts:
    with ctx.scope() as db:
        snap = db.get(DocSnapshot, (instance_id, doc_id))
        if snap is None:
            return DocFacts()
        return DocFacts(
            tags=set(snap.tags),
            correspondent=snap.correspondent,
            document_type=snap.document_type,
            storage_path=snap.storage_path,
        )


def _emit_simple(
    ctx: AppContext,
    instance_id: str,
    event_type: str,
    doc_id: int | None,
    key: str,
    payload: dict[str, Any],
    facts: DocFacts,
    prune_snapshot: bool = False,
) -> None:
    with ctx.scope() as db:
        inst = db.get(Instance, instance_id)
        if inst is None:
            return
        emit_event(
            db,
            ctx,
            type=event_type,
            instance=inst,
            doc_id=doc_id,
            dedup_key=key,
            payload=payload,
            facts=facts,
        )
        if prune_snapshot and doc_id is not None:
            db.execute(
                delete(DocSnapshot).where(
                    DocSnapshot.instance_id == instance_id, DocSnapshot.doc_id == doc_id
                )
            )


async def _poll_tasks(ctx: AppContext, client: PaperlessClient, inst_id: str, state: dict[str, Any]) -> None:
    data = await client.json(
        "/api/tasks/", {"task_type": "consume_file", "ordering": "-date_created", "page_size": 50}
    )
    seen = list(state.get("seen_tasks", []))
    fresh = sorted(
        (t for t in _results(data) if t.get("status") in ("success", "failure") and t["id"] not in seen),
        key=lambda t: t["id"],
    )
    for task in fresh:
        if task["status"] == "failure":
            await asyncio.to_thread(
                _emit_simple,
                ctx,
                inst_id,
                "document_failed",
                None,
                f"document_failed:{inst_id}:{task['id']}",
                {"task": task.get("task_id")},
                DocFacts(),
            )
        else:
            for doc_id in task.get("related_document_ids") or []:
                try:
                    doc = await client.json(f"/api/documents/{doc_id}/", {"fields": DOC_FIELDS})
                    facts = DocFacts.from_document(doc)
                except PaperlessError:
                    facts = await asyncio.to_thread(_facts_from_snapshot, ctx, inst_id, int(doc_id))
                await asyncio.to_thread(
                    _emit_simple,
                    ctx,
                    inst_id,
                    "document_processed",
                    int(doc_id),
                    f"document_processed:{inst_id}:{doc_id}",
                    {"task": task.get("task_id")},
                    facts,
                )
        seen.append(task["id"])
    state["seen_tasks"] = seen[-MAX_SEEN_TASKS:]


async def _poll_trash(ctx: AppContext, client: PaperlessClient, inst_id: str, state: dict[str, Any]) -> None:
    data = await client.json("/api/trash/", {"page_size": 1}, use_etag=True)
    if data is None:  # 304: unchanged
        return
    count = data.get("count", 0) if isinstance(data, dict) else 0
    if count == state.get("trash_count"):
        return
    current = await _trash_ids(client) if count else []
    known = {t["id"] for t in state.get("trash_ids", [])}
    for entry in current:
        if entry["id"] in known:
            continue
        facts = await asyncio.to_thread(_facts_from_snapshot, ctx, inst_id, entry["id"])
        await asyncio.to_thread(
            _emit_simple,
            ctx,
            inst_id,
            "document_deleted",
            entry["id"],
            f"document_deleted:{inst_id}:{entry['id']}:{entry['deleted_at']}",
            {},
            facts,
            True,
        )
    state["trash_ids"] = current[:MAX_TRASH_IDS]
    state["trash_count"] = count


async def _poll_documents(
    ctx: AppContext, client: PaperlessClient, inst_id: str, state: dict[str, Any]
) -> None:
    inbox = await inbox_tag_ids(client)
    last_seen = int(state.get("last_seen_doc_id") or 0)
    new_docs: list[dict[str, Any]] = []
    done = False
    async for page in client.pages(
        "/api/documents/", {"ordering": "-id", "fields": DOC_FIELDS}, page_size=100, max_pages=20
    ):
        for d in page:
            if int(d["id"]) <= last_seen:
                done = True
                break
            new_docs.append(d)
        if done:
            break
    new_docs.sort(key=lambda d: int(d["id"]))
    if new_docs:
        await asyncio.to_thread(_apply_batch, ctx, inst_id, new_docs, inbox, True)
        state["last_seen_doc_id"] = max(last_seen, int(new_docs[-1]["id"]))

    watermark = state.get("modified_watermark")
    params: dict[str, Any] = {"ordering": "modified", "fields": DOC_FIELDS}
    if watermark:
        params["modified__gt"] = watermark
    changed: list[dict[str, Any]] = []
    async for page in client.pages("/api/documents/", params, page_size=100, max_pages=20):
        changed.extend(page)
    if changed:
        await asyncio.to_thread(_apply_batch, ctx, inst_id, changed, inbox, False)
        mods = [d["modified"] for d in changed if d.get("modified")]
        if mods:
            state["modified_watermark"] = max([*mods, watermark] if watermark else mods)


def _load(ctx: AppContext, instance_id: str) -> tuple[Connection, dict[str, Any]] | None:
    with ctx.scope() as db:
        inst = db.get(Instance, instance_id)
        if inst is None or not inst.enabled:
            return None
        return Connection.from_instance(inst, ctx.crypto), dict(inst.state or {})


def _record_success(
    ctx: AppContext, instance_id: str, state: dict[str, Any], version: str | None, api_version: int | None
) -> None:
    with ctx.scope() as db:
        inst = db.get(Instance, instance_id)
        if inst is None:
            return
        was_notified = bool(inst.state.get("unreachable_notified"))
        episode = int(inst.state.get("episode", 0))
        merged = {**inst.state, **state}
        inst.last_ok = utcnow()
        inst.last_error = state.get("warning")
        inst.reachable = True
        inst.fail_count = 0
        if version:
            inst.paperless_version = version[:50]
        if api_version:
            inst.api_version = api_version
        if was_notified:
            emit_event(
                db,
                ctx,
                type="server_reachable",
                instance=inst,
                dedup_key=f"server_reachable:{inst.id}:{episode}",
            )
            merged["unreachable_notified"] = False
            merged["episode"] = episode + 1
        inst.state = merged


def _record_failure(ctx: AppContext, instance_id: str, message: str) -> None:
    with ctx.scope() as db:
        inst = db.get(Instance, instance_id)
        if inst is None:
            return
        inst.fail_count += 1
        inst.last_error = message[:500]
        if inst.fail_count >= ctx.settings.unreachable_after_failures:
            inst.reachable = False
            if not inst.state.get("unreachable_notified") and inst.last_ok is not None:
                episode = int(inst.state.get("episode", 0))
                emit_event(
                    db,
                    ctx,
                    type="server_unreachable",
                    instance=inst,
                    dedup_key=f"server_unreachable:{inst.id}:{episode}",
                )
                inst.state = {**inst.state, "unreachable_notified": True}


async def poll_instance(ctx: AppContext, instance_id: str) -> bool:
    """Run one polling cycle. Returns ``True`` if Paperless was reachable."""
    async with ctx.lock_for(instance_id):
        loaded = await asyncio.to_thread(_load, ctx, instance_id)
        if loaded is None:
            return True
        conn, state = loaded
        state.pop("warning", None)
        try:
            async with PaperlessClient(conn, etags=ctx.etags) as client:
                if not state.get("initialized"):
                    state = await _baseline(ctx, client, instance_id)
                else:
                    await _poll_documents(ctx, client, instance_id, state)
                    for name, step in (("tasks", _poll_tasks), ("trash", _poll_trash)):
                        try:
                            await step(ctx, client, instance_id, state)
                        except PaperlessError as exc:
                            if exc.kind == "network":
                                raise
                            state["warning"] = f"{name}: {describe_error(exc)}"
                version, api_version = client.version, client.api_version
        except PaperlessError as exc:
            await asyncio.to_thread(_record_failure, ctx, instance_id, describe_error(exc))
            return False
        await asyncio.to_thread(_record_success, ctx, instance_id, state, version, api_version)
        return True


async def poll_tick(ctx: AppContext, schedule: dict[str, float]) -> None:
    """One tick of the poller loop: poll every due instance (max 4 in parallel)."""

    def due() -> list[tuple[str, int]]:
        with ctx.scope() as db:
            rows = db.execute(
                select(Instance.id, Instance.poll_interval, Instance.fail_count).where(
                    Instance.enabled.is_(True)
                )
            ).all()
        return [(r[0], r[1] or ctx.settings.default_poll_seconds, r[2]) for r in rows]

    rows = await asyncio.to_thread(due)
    for stale in set(schedule) - {r[0] for r in rows}:
        schedule.pop(stale, None)
    now = time.monotonic()
    sem = asyncio.Semaphore(4)

    async def one(inst_id: str, interval: int) -> None:
        async with sem:
            try:
                ok = await asyncio.wait_for(poll_instance(ctx, inst_id), timeout=600)
            except Exception as exc:  # noqa: BLE001
                ok = False
                ctx.report_error("poller", f"polling failed: {describe_error(exc)}")
        backoff = 1 if ok else 2 ** max(1, await asyncio.to_thread(_fail_count, ctx, inst_id))
        jitter = random.uniform(0.9, 1.1)
        schedule[inst_id] = time.monotonic() + min(interval * backoff, 3600) * jitter

    await asyncio.gather(*(one(i, iv) for i, iv, _ in rows if schedule.get(i, 0) <= now))


def _fail_count(ctx: AppContext, instance_id: str) -> int:
    with ctx.scope() as db:
        inst = db.get(Instance, instance_id)
        return min(inst.fail_count, 3) if inst else 0


# ---------------------------------------------------------------- webhook


async def process_webhook_document(ctx: AppContext, instance_id: str, doc_id: int) -> None:
    """Handle a Paperless workflow webhook: fetch the document (by id only) and diff it."""
    async with ctx.lock_for(instance_id):
        loaded = await asyncio.to_thread(_load, ctx, instance_id)
        if loaded is None:
            return
        conn, state = loaded
        async with PaperlessClient(conn, etags=ctx.etags) as client:
            try:
                doc = await client.json(f"/api/documents/{doc_id}/", {"fields": DOC_FIELDS})
            except PaperlessError as exc:
                if exc.status != 404:
                    raise
                # Paperless answers 404 (not 403) for documents the token's user may not view, e.g. another
                # user's scans, and for documents deleted in the meantime. Nothing to notify about: skip quietly.
                log.info("webhook: document %s is not visible to this instance's user, skipped", doc_id)
                return
            inbox = await inbox_tag_ids(client)
        if not isinstance(doc, dict) or "id" not in doc:
            raise PaperlessError("unexpected document response")
        initialized = bool(state.get("initialized"))
        last_seen = int(state.get("last_seen_doc_id") or 0)
        new = (not initialized) or doc_id > last_seen
        await asyncio.to_thread(_apply_batch, ctx, instance_id, [doc], inbox, new)
        await asyncio.to_thread(_touch_webhook, ctx, instance_id)


def _touch_webhook(ctx: AppContext, instance_id: str) -> None:
    with ctx.scope() as db:
        inst = db.get(Instance, instance_id)
        if inst is not None:
            inst.state = {**inst.state, "last_webhook_at": utcnow().isoformat()}


def prune_snapshots(ctx: AppContext) -> int:
    cutoff = utcnow() - timedelta(days=ctx.settings.snapshot_retention_days)
    with ctx.scope() as db:
        return db.execute(delete(DocSnapshot).where(DocSnapshot.touched_at < cutoff)).rowcount or 0
