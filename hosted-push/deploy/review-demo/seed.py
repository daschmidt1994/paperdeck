"""Create the "review" user and upload the sample documents. Stdlib only; run inside the paperless container:

    docker compose exec -e DEMO_REVIEW_PASSWORD -e DEMO_ADMIN_PASSWORD paperless python3 /seed/seed.py

Idempotent: an existing review user gets the password from the environment again, documents whose title already
exists are skipped.
"""

import base64
import json
import os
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
REVIEW = ("review", os.environ["DEMO_REVIEW_PASSWORD"])

# Everything a normal Paperless user needs; no user, group or mail-account management.
MODELS = [
    "document",
    "tag",
    "correspondent",
    "documenttype",
    "storagepath",
    "customfield",
    "savedview",
    "note",
    "sharelink",
    "uisettings",
    "workflow",
    "workflowtrigger",
    "workflowaction",
]
PERMISSIONS = [f"{verb}_{m}" for m in MODELS for verb in ("view", "add", "change", "delete")] + [
    "view_paperlesstask"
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
    with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310
        raw = r.read()
        return json.loads(raw) if raw else None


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


for _ in range(60):
    try:
        call("GET", "/api/", ADMIN)
        break
    except (urllib.error.URLError, ConnectionError):
        time.sleep(5)

users = [u for u in all_results("/api/users/?page_size=100", ADMIN) if u["username"] == REVIEW[0]]
profile = {
    "username": REVIEW[0],
    "password": REVIEW[1],
    "first_name": "Google",
    "last_name": "Review",
    "is_staff": False,
    "is_superuser": False,
    "is_active": True,
    "user_permissions": PERMISSIONS,
}
if users:
    call("PATCH", f"/api/users/{users[0]['id']}/", ADMIN, profile)
    print("review user updated")
else:
    call("POST", "/api/users/", ADMIN, profile)
    print("review user created")

colors = {"Offen": "#d9534f", "Bezahlt": "#5cb85c", "Wichtig": "#f0ad4e"}
docs = json.loads((SEED / "documents.json").read_text())
existing = {d["title"] for d in all_results("/api/documents/?page_size=100", REVIEW)}
inbox = ensure("tags", "Posteingang", REVIEW, {"is_inbox_tag": True, "color": "#3f6fa8"})
for d in docs:
    if d["title"] in existing:
        continue
    tag_ids = [ensure("tags", t, REVIEW, {"color": colors.get(t, "#6c8ebf")}) for t in d["tags"]]
    form = [
        ("document", (d["file"], (SEED / d["file"]).read_bytes())),
        ("title", d["title"]),
        ("created", d["created"]),
        ("correspondent", ensure("correspondents", d["correspondent"], REVIEW)),
        ("document_type", ensure("document_types", d["type"], REVIEW)),
    ]
    form += [("tags", t) for t in tag_ids]
    call("POST", "/api/documents/post_document/", REVIEW, form=form)
    print("queued", d["title"])

if not any(v["name"] == "Offene Rechnungen" for v in all_results("/api/saved_views/?page_size=100", REVIEW)):
    call(
        "POST",
        "/api/saved_views/",
        REVIEW,
        {
            "name": "Offene Rechnungen",
            "sort_field": "created",
            "sort_reverse": True,
            "filter_rules": [{"rule_type": 6, "value": str(ensure("tags", "Offen", REVIEW))}],
        },
    )
    print("saved view created")

# Paperless adds the inbox tag to every new document; keep only the first three in the inbox.
keep = {d["title"] for d in docs[:3]}
for _ in range(36):
    current = all_results("/api/documents/?page_size=100&fields=id,title", REVIEW)
    if len(current) >= len(docs):
        break
    time.sleep(5)
drop = [d["id"] for d in current if d["title"] not in keep]
if drop:
    call(
        "POST",
        "/api/documents/bulk_edit/",
        REVIEW,
        {"documents": drop, "method": "remove_tag", "parameters": {"tag": inbox}},
    )
    print("inbox trimmed to", len(current) - len(drop))
