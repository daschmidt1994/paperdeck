"""Set up the demo accounts and their sample documents. Stdlib only; run inside the paperless container:

    docker compose exec -T -e DEMO_REVIEW_PASSWORD -e DEMO_ADMIN_PASSWORD paperless python3 /seed/seed.py [--reset USER]

Accounts:
- ``review``: for the store review teams, password from DEMO_REVIEW_PASSWORD, never published.
- ``demo``: public (password ``paperdeck-demo``; Paperless rejects short or common ones) so anyone can try the app without their own server. Reset every hour
  (``--reset demo`` from cron) because everybody shares it.

Each account owns its own copy of the sample documents, tags, correspondents and types, so one cannot see or break
the other. Neither gets workflow permissions (webhook actions would let a user make the server send requests into the
VPS network); ``demo`` also gets no share links (public file hosting).

Without ``--reset`` the script is idempotent (existing titles are skipped). ``--reset USER`` deletes everything that
user owns (documents incl. trash, tags, correspondents, types, storage paths, custom fields, saved views, share
links), sets the password again, removes TOTP and seeds afresh.
"""

import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from pathlib import Path

BASE = os.environ.get("DEMO_API", "http://localhost:8000")
if not BASE.startswith(("http://", "https://")):
    raise SystemExit("DEMO_API must be an http(s) URL")
SEED = Path(__file__).parent / "samples"
ADMIN = ("admin", os.environ["DEMO_ADMIN_PASSWORD"])
INBOX_TAG = "Posteingang"

BASE_MODELS = [
    "document",
    "tag",
    "correspondent",
    "documenttype",
    "storagepath",
    "customfield",
    "savedview",
    "note",
]
ACCOUNTS = {
    "review": {
        "password": os.environ["DEMO_REVIEW_PASSWORD"],
        "first_name": "Store",
        "last_name": "Review",
        "models": [*BASE_MODELS, "sharelink"],
    },
    "demo": {"password": "paperdeck-demo", "first_name": "Demo", "last_name": "", "models": BASE_MODELS},
}
OWNED = [
    "tags",
    "correspondents",
    "document_types",
    "storage_paths",
    "custom_fields",
    "saved_views",
    "share_links",
]


def permissions(models):
    verbs = ("view", "add", "change", "delete")
    return [f"{v}_{m}" for m in models for v in verbs] + [
        "view_uisettings",
        "change_uisettings",
        "add_uisettings",
    ]


def call(method, path, auth, body=None, form=None):
    headers = {
        "Authorization": "Basic " + base64.b64encode(f"{auth[0]}:{auth[1]}".encode()).decode(),
        "Accept": "application/json; version=10",
    }
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    if form is not None:
        boundary = uuid.uuid4().hex
        parts = []
        for name, value in form:
            if isinstance(value, tuple):
                filename, content = value
                parts.append(
                    f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"; filename="{filename}"\r\n'
                    f"Content-Type: application/pdf\r\n\r\n".encode()
                    + content
                    + b"\r\n"
                )
            else:
                parts.append(
                    f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode()
                )
        data = b"".join(parts) + f"--{boundary}--\r\n".encode()
        headers["Content-Type"] = f"multipart/form-data; boundary={boundary}"
    # BASE is checked to be http(s) above.
    req = urllib.request.Request(BASE + path, data=data, method=method, headers=headers)  # noqa: S310
    try:
        with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{method} {path}: {e.code} {e.read()[:500]!r}") from None


def all_results(path, auth):
    out, url = [], path
    while url:
        page = call("GET", url, auth)
        out += page["results"]
        nxt = page.get("next")
        url = urllib.parse.urlsplit(nxt)._replace(scheme="", netloc="").geturl() if nxt else None
    return out


def ensure(kind, name, auth, extra=None):
    for item in all_results(f"/api/{kind}/?page_size=100", auth):
        if item["name"] == name:
            return item["id"]
    return call("POST", f"/api/{kind}/", auth, {"name": name, "matching_algorithm": 0, **(extra or {})})["id"]


def wait_for_server():
    for _ in range(60):
        try:
            call("GET", "/api/users/?page_size=1", ADMIN)
            return
        except (urllib.error.URLError, ConnectionError, RuntimeError):
            time.sleep(5)
    raise SystemExit("paperless did not come up")


def shared_inbox_tag():
    """Paperless puts EVERY inbox tag on each new document, so there is exactly one, owned by nobody."""
    tags = [t for t in all_results("/api/tags/?page_size=100", ADMIN) if t["is_inbox_tag"]]
    for t in tags:
        if t["name"] != INBOX_TAG or t["owner"] is not None:
            call("DELETE", f"/api/tags/{t['id']}/", ADMIN)
    keep = [t for t in tags if t["name"] == INBOX_TAG and t["owner"] is None]
    if keep:
        return keep[0]["id"]
    return call(
        "POST",
        "/api/tags/",
        ADMIN,
        {"name": INBOX_TAG, "is_inbox_tag": True, "color": "#3f6fa8", "matching_algorithm": 0, "owner": None},
    )["id"]


def ensure_user(name):
    acc = ACCOUNTS[name]
    profile = {
        "username": name,
        "password": acc["password"],
        "first_name": acc["first_name"],
        "last_name": acc["last_name"],
        "email": "",
        "is_staff": False,
        "is_superuser": False,
        "is_active": True,
        "groups": [],
        "user_permissions": permissions(acc["models"]),
    }
    users = [u for u in all_results("/api/users/?page_size=100", ADMIN) if u["username"] == name]
    if users:
        uid = users[0]["id"]
        call("PATCH", f"/api/users/{uid}/", ADMIN, profile)
        if users[0].get("is_mfa_enabled"):
            call("POST", f"/api/users/{uid}/deactivate_totp/", ADMIN)
    else:
        uid = call("POST", "/api/users/", ADMIN, profile)["id"]
    return uid


def wipe(uid):
    docs = [d["id"] for d in all_results(f"/api/documents/?page_size=100&owner__id={uid}&fields=id", ADMIN)]
    if docs:
        call(
            "POST",
            "/api/documents/bulk_edit/",
            ADMIN,
            {"documents": docs, "method": "delete", "parameters": {}},
        )
    trash = [d["id"] for d in all_results("/api/trash/?page_size=100", ADMIN) if d.get("owner") == uid]
    if trash:
        call("POST", "/api/trash/", ADMIN, {"documents": trash, "action": "empty"})
    for kind in OWNED:
        for item in all_results(f"/api/{kind}/?page_size=100", ADMIN):
            if item.get("owner") == uid:
                call("DELETE", f"/api/{kind}/{item['id']}/", ADMIN)
    print(f"wiped {len(docs)} documents")


def seed(name, inbox):
    auth = (name, ACCOUNTS[name]["password"])
    colors = {"Offen": "#d9534f", "Bezahlt": "#5cb85c", "Wichtig": "#f0ad4e"}
    docs = json.loads((SEED / "documents.json").read_text())
    existing = {d["title"] for d in all_results("/api/documents/?page_size=100&fields=title", auth)}
    for d in docs:
        if d["title"] in existing:
            continue
        tag_ids = [ensure("tags", t, auth, {"color": colors.get(t, "#6c8ebf")}) for t in d["tags"]]
        form = [
            ("document", (d["file"], (SEED / d["file"]).read_bytes())),
            ("title", d["title"]),
            ("created", d["created"]),
            ("correspondent", ensure("correspondents", d["correspondent"], auth)),
            ("document_type", ensure("document_types", d["type"], auth)),
        ]
        form += [("tags", t) for t in tag_ids]
        call("POST", "/api/documents/post_document/", auth, form=form)
    if not any(
        v["name"] == "Offene Rechnungen" for v in all_results("/api/saved_views/?page_size=100", auth)
    ):
        rule = {"rule_type": 6, "value": str(ensure("tags", "Offen", auth))}
        view = {
            "name": "Offene Rechnungen",
            "sort_field": "created",
            "sort_reverse": True,
            "filter_rules": [rule],
        }
        call("POST", "/api/saved_views/", auth, view)

    # Every new document gets the inbox tag; keep only the first three in the inbox.
    keep = {d["title"] for d in docs[:3]}
    current = []
    for _ in range(36):
        current = all_results("/api/documents/?page_size=100&fields=id,title", auth)
        if len(current) >= len(docs):
            break
        time.sleep(5)
    drop = [d["id"] for d in current if d["title"] not in keep]
    first = [d["id"] for d in current if d["title"] in keep]
    if first:
        call(
            "POST",
            "/api/documents/bulk_edit/",
            auth,
            {"documents": first, "method": "add_tag", "parameters": {"tag": inbox}},
        )
    if drop:
        call(
            "POST",
            "/api/documents/bulk_edit/",
            auth,
            {"documents": drop, "method": "remove_tag", "parameters": {"tag": inbox}},
        )
    print(f"{name}: {len(current)} documents, {len(current) - len(drop)} in the inbox")


def main():
    wait_for_server()
    inbox = shared_inbox_tag()
    if len(sys.argv) == 3 and sys.argv[1] == "--reset" and sys.argv[2] in ACCOUNTS:
        name = sys.argv[2]
        uid = ensure_user(name)
        wipe(uid)
        seed(name, inbox)
        return
    if len(sys.argv) != 1:
        raise SystemExit(f"usage: seed.py [--reset {'|'.join(ACCOUNTS)}]")
    for name in ACCOUNTS:
        ensure_user(name)
        seed(name, inbox)


main()
