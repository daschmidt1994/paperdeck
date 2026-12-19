"""Settings export/import (instances, rules, reminders, push defaults).

Secrets (Paperless tokens, extra headers, default ntfy token) are excluded unless an export passphrase is
given; then they are stored as an scrypt+Fernet encrypted blob. Devices, users and API tokens are never exported.
"""

from __future__ import annotations

import base64
import json
import os
from typing import Any

from cryptography.fernet import InvalidToken
from sqlalchemy import select
from sqlalchemy.orm import Session

from .conditions import validate_tree
from .context import AppContext
from .db import utcnow
from .models import Instance, Reminder, Rule, User
from .security import new_webhook_secret, passphrase_fernet, sha256_hex
from .settings_store import get_setting, set_setting

FORMAT = "paperdeck-push-settings"


class ImportError_(ValueError):
    """Raised for unreadable/invalid import files (message is user-facing)."""


def export_settings(db: Session, ctx: AppContext, user: User, passphrase: str | None) -> dict[str, Any]:
    instances = db.scalars(select(Instance).where(Instance.owner_id == user.id).order_by(Instance.name)).all()
    secrets: dict[str, Any] = {"instances": {}, "push": {}}
    out_instances = []
    for inst in instances:
        out_instances.append(
            {
                "ref": inst.id,
                "name": inst.name,
                "base_url": inst.base_url,
                "verify_tls": inst.verify_tls,
                "poll_interval": inst.poll_interval,
                "enabled": inst.enabled,
                "ca_pem": inst.ca_pem,
            }
        )
        secrets["instances"][inst.id] = {
            "token": ctx.crypto.decrypt(inst.token_enc),
            "headers": ctx.crypto.decrypt_json(inst.headers_enc) if inst.headers_enc else None,
        }
    rules = db.scalars(select(Rule).where(Rule.user_id == user.id).order_by(Rule.name)).all()
    reminders = db.scalars(select(Reminder).where(Reminder.user_id == user.id).order_by(Reminder.name)).all()
    push = {"default_ntfy_url": get_setting(db, "default_ntfy_url")}
    if token_enc := get_setting(db, "default_ntfy_token_enc"):
        secrets["push"]["default_ntfy_token"] = ctx.crypto.decrypt(token_enc)
    doc: dict[str, Any] = {
        "format": FORMAT,
        "version": 1,
        "exported_at": utcnow().isoformat(timespec="seconds"),
        "instances": out_instances,
        "rules": [
            {
                "name": r.name,
                "instance_ref": r.instance_id,
                "enabled": r.enabled,
                "event_types": r.event_types,
                "conditions": r.conditions,
                "priority": r.priority,
                "channel_id": r.channel_id,
                "bypass_quiet_hours": r.bypass_quiet_hours,
            }
            for r in rules
        ],
        "reminders": [
            {
                "name": r.name,
                "instance_ref": r.instance_id,
                "kind": r.kind,
                "config": r.config,
                "conditions": r.conditions,
                "priority": r.priority,
                "repeat_hours": r.repeat_hours,
                "enabled": r.enabled,
            }
            for r in reminders
        ],
        "push": push,
        "secrets": None,
    }
    if passphrase:
        salt = os.urandom(16)
        blob = passphrase_fernet(passphrase, salt).encrypt(json.dumps(secrets).encode()).decode()
        doc["secrets"] = {"kdf": "scrypt", "salt": base64.b64encode(salt).decode(), "encrypted": blob}
    return doc


def import_settings(
    db: Session, ctx: AppContext, user: User, raw: bytes, passphrase: str | None
) -> dict[str, int]:
    try:
        doc = json.loads(raw)
    except ValueError as exc:
        raise ImportError_("file is not valid JSON") from exc
    if not isinstance(doc, dict) or doc.get("format") != FORMAT or doc.get("version") != 1:
        raise ImportError_("not a Paperdeck push-server settings export")
    secrets: dict[str, Any] = {"instances": {}, "push": {}}
    if doc.get("secrets"):
        if not passphrase:
            raise ImportError_("this export contains encrypted secrets; enter the passphrase")
        try:
            sec = doc["secrets"]
            fernet = passphrase_fernet(passphrase, base64.b64decode(sec["salt"]))
            secrets = json.loads(fernet.decrypt(sec["encrypted"].encode()))
        except (InvalidToken, KeyError, ValueError) as exc:
            raise ImportError_("wrong passphrase or damaged file") from exc

    counts = {"instances": 0, "rules": 0, "reminders": 0}
    ref_map: dict[str, Instance] = {}
    existing = {i.name: i for i in db.scalars(select(Instance).where(Instance.owner_id == user.id)).all()}
    for item in doc.get("instances", []):
        sec = secrets["instances"].get(item["ref"]) or {}
        inst = existing.get(item["name"])
        if inst is None:
            inst = Instance(
                owner_id=user.id,
                name=item["name"],
                base_url=item["base_url"],
                state={},
                token_enc=ctx.crypto.encrypt(sec.get("token", "")),
                webhook_secret_hash=sha256_hex(new_webhook_secret()),
            )
            db.add(inst)
        inst.base_url = item["base_url"]
        inst.verify_tls = bool(item.get("verify_tls", True))
        inst.poll_interval = int(item.get("poll_interval") or ctx.settings.default_poll_seconds)
        inst.ca_pem = item.get("ca_pem")
        if sec.get("token"):
            inst.token_enc = ctx.crypto.encrypt(sec["token"])
            inst.enabled = bool(item.get("enabled", True))
        elif not existing.get(item["name"]):
            inst.enabled = False  # no token imported: stays off until the token is entered
            inst.last_error = "API token missing - edit the instance and enter the Paperless token"
        if sec.get("headers"):
            inst.headers_enc = ctx.crypto.encrypt_json(sec["headers"])
        db.flush()
        ref_map[item["ref"]] = inst
        counts["instances"] += 1

    for item in doc.get("rules", []):
        inst = ref_map.get(item.get("instance_ref") or "")
        if item.get("instance_ref") and inst is None:
            continue
        rule = db.scalar(
            select(Rule).where(
                Rule.user_id == user.id,
                Rule.name == item["name"],
                Rule.instance_id == (inst.id if inst else None),
            )
        ) or Rule(user_id=user.id, name=item["name"], instance_id=inst.id if inst else None)
        rule.enabled = bool(item.get("enabled", True))
        rule.event_types = list(item["event_types"])
        rule.conditions = validate_tree(item.get("conditions"))
        rule.priority = item.get("priority", "default")
        rule.channel_id = item.get("channel_id")
        rule.bypass_quiet_hours = bool(item.get("bypass_quiet_hours", False))
        db.add(rule)
        counts["rules"] += 1

    from .reminders import initial_next_run, validate_config

    for item in doc.get("reminders", []):
        inst = ref_map.get(item.get("instance_ref") or "")
        if inst is None:
            continue
        rem = db.scalar(
            select(Reminder).where(
                Reminder.user_id == user.id, Reminder.name == item["name"], Reminder.instance_id == inst.id
            )
        ) or Reminder(user_id=user.id, name=item["name"], instance_id=inst.id, kind=item["kind"], config={})
        rem.kind = item["kind"]
        rem.config = validate_config(rem.kind, item["config"])
        rem.conditions = validate_tree(item.get("conditions"))
        rem.priority = item.get("priority", "default")
        rem.repeat_hours = item.get("repeat_hours")
        rem.enabled = bool(item.get("enabled", True))
        rem.next_run_at = initial_next_run(rem.kind, rem.config)
        db.add(rem)
        counts["reminders"] += 1

    push = doc.get("push") or {}
    if push.get("default_ntfy_url"):
        set_setting(db, "default_ntfy_url", push["default_ntfy_url"])
    if token := secrets["push"].get("default_ntfy_token"):
        set_setting(db, "default_ntfy_token_enc", ctx.crypto.encrypt(token))
    db.flush()
    return counts
