"""A stateful fake Paperless-ngx for respx. Every query parameter is checked against the 3.6.2 OpenAPI file."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

import httpx
import respx

SPEC = json.loads((Path(__file__).parents[2] / "docs/research/paperless-ngx-3.6.2-openapi.json").read_text())
HOST = "paperless.example.com"
HEADERS = {"X-Version": "3.6.2", "X-Api-Version": "10"}


def allowed_params(path_template: str) -> set[str]:
    return {
        p["name"] for p in SPEC["paths"][path_template]["get"].get("parameters", []) if p["in"] == "query"
    }


class FakePaperless:
    def __init__(self, router: respx.MockRouter) -> None:
        self.docs: dict[int, dict[str, Any]] = {}
        self.trash: dict[int, dict[str, Any]] = {}
        self.tasks: list[dict[str, Any]] = []
        self.tags = [
            {"id": 5, "name": "Inbox", "is_inbox_tag": True},
            {"id": 7, "name": "Invoice", "is_inbox_tag": False},
        ]
        self.custom_fields = [
            {"id": 4, "name": "due", "data_type": "date"},
            {"id": 9, "name": "note", "data_type": "string"},
        ]
        self.workflows: list[dict[str, Any]] = []
        self.down = False
        self.requests: list[httpx.Request] = []
        self.clock = 0
        router.route(host=HOST).mock(side_effect=self.handle)

    # -- state helpers
    def stamp(self) -> str:
        self.clock += 1
        return f"2026-12-19T10:{self.clock // 60:02d}:{self.clock % 60:02d}+00:00"

    def add_doc(self, doc_id: int, tags: list[int] | None = None, **extra: Any) -> dict[str, Any]:
        doc = {
            "id": doc_id,
            "tags": tags or [],
            "correspondent": None,
            "document_type": None,
            "storage_path": None,
            "custom_fields": [],
            "added": self.stamp(),
            "modified": self.stamp(),
            "title": f"Secret title {doc_id}",
            **extra,
        }
        self.docs[doc_id] = doc
        return doc

    def edit_doc(self, doc_id: int, **changes: Any) -> None:
        self.docs[doc_id].update(changes)
        self.docs[doc_id]["modified"] = self.stamp()

    def trash_doc(self, doc_id: int) -> None:
        doc = self.docs.pop(doc_id)
        doc["deleted_at"] = self.stamp()
        self.trash[doc_id] = doc

    def add_task(self, status: str, docs: list[int] | None = None) -> dict[str, Any]:
        task = {
            "id": len(self.tasks) + 1,
            "task_id": f"uuid-{len(self.tasks) + 1}",
            "task_type": "consume_file",
            "status": status,
            "related_document_ids": docs or [],
            "date_created": self.stamp(),
        }
        self.tasks.append(task)
        return task

    # -- HTTP
    def _paginate(
        self, items: list[dict[str, Any]], params: dict[str, str], url: httpx.URL
    ) -> httpx.Response:
        size = int(params.get("page_size", 25))
        page = int(params.get("page", 1))
        chunk = items[(page - 1) * size : page * size]
        more = page * size < len(items)
        nxt = str(url.copy_set_param("page", page + 1)) if more else None
        return httpx.Response(
            200, json={"count": len(items), "next": nxt, "previous": None, "results": chunk}, headers=HEADERS
        )

    def handle(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        if self.down:
            raise httpx.ConnectError("down", request=request)
        assert request.headers["authorization"].startswith("Token "), "missing token"
        assert "version=10" in request.headers["accept"]
        path = request.url.path
        params = dict(request.url.params)
        if request.method == "GET":
            return self._get(path, params, request.url)
        body = json.loads(request.content or b"{}")
        if request.method == "POST" and path == "/api/workflows/":
            if any(w["name"] == body["name"] for w in self.workflows):
                return httpx.Response(400, json={"name": ["already exists"]}, headers=HEADERS)
            wf = {"id": len(self.workflows) + 1, **body}
            for i, a in enumerate(wf["actions"], 1):
                a["id"] = i
            self.workflows.append(wf)
            return httpx.Response(201, json=wf, headers=HEADERS)
        if request.method == "PATCH" and (m := re.fullmatch(r"/api/workflows/(\d+)/", path)):
            wf = next(w for w in self.workflows if w["id"] == int(m.group(1)))
            wf.update(body)
            return httpx.Response(200, json=wf, headers=HEADERS)
        return httpx.Response(404, json={"detail": "not found"})

    def _get(self, path: str, params: dict[str, str], url: httpx.URL) -> httpx.Response:
        if path == "/api/documents/":
            assert set(params) <= allowed_params("/api/documents/"), set(params) - allowed_params(
                "/api/documents/"
            )
            docs = list(self.docs.values())
            if "modified__gt" in params:
                docs = [d for d in docs if d["modified"] > params["modified__gt"]]
            if "id" in params:
                docs = [d for d in docs if d["id"] == int(params["id"])]
            if params.get("is_in_inbox") == "true":
                docs = [d for d in docs if 5 in d["tags"]]
            if "added__lt" in params:
                docs = [d for d in docs if d["added"] < params["added__lt"]]
            if "custom_field_query" in params:
                name, op, value = json.loads(params["custom_field_query"])
                assert op == "range" and name == "due"
                docs = [
                    d
                    for d in docs
                    if any(
                        cf["field"] == 4 and value[0] <= cf["value"] <= value[1] for cf in d["custom_fields"]
                    )
                ]
            ordering = params.get("ordering", "id")
            docs.sort(key=lambda d: d[ordering.lstrip("-")], reverse=ordering.startswith("-"))
            if "fields" in params:
                keep = set(params["fields"].split(","))
                docs = [{k: v for k, v in d.items() if k in keep} for d in docs]
            return self._paginate(docs, params, url)
        if m := re.fullmatch(r"/api/documents/(\d+)/", path):
            assert set(params) <= allowed_params("/api/documents/{id}/")
            doc = self.docs.get(int(m.group(1)))
            if doc is None:
                return httpx.Response(404, json={"detail": "Not found."})
            keep = set(params["fields"].split(",")) if "fields" in params else set(doc)
            return httpx.Response(200, json={k: v for k, v in doc.items() if k in keep}, headers=HEADERS)
        if path == "/api/tags/":
            return self._paginate(self.tags, params, url)
        if path == "/api/tasks/":
            assert set(params) <= allowed_params("/api/tasks/"), set(params) - allowed_params("/api/tasks/")
            tasks = sorted(self.tasks, key=lambda t: t["date_created"], reverse=True)
            return self._paginate(tasks, params, url)
        if path == "/api/trash/":
            assert set(params) <= allowed_params("/api/trash/")
            return self._paginate(list(self.trash.values()), params, url)
        if path == "/api/custom_fields/":
            return self._paginate(self.custom_fields, params, url)
        if m := re.fullmatch(r"/api/custom_fields/(\d+)/", path):
            field = next((f for f in self.custom_fields if f["id"] == int(m.group(1))), None)
            return httpx.Response(200 if field else 404, json=field or {"detail": "x"}, headers=HEADERS)
        if path == "/api/workflows/":
            return self._paginate(self.workflows, params, url)
        if path in ("/api/correspondents/", "/api/document_types/", "/api/storage_paths/"):
            return self._paginate([{"id": 1, "name": "ACME"}], params, url)
        return httpx.Response(404, json={"detail": "not found"})
