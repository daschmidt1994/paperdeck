from __future__ import annotations

import re
from urllib.parse import parse_qs, urlparse

from fastapi.testclient import TestClient


def login(client: TestClient) -> str:
    page = client.get("/login").text
    match = re.search(r'name="token" value="([^"]+)"', page)
    assert match
    token = match.group(1)
    r = client.post(
        "/login",
        data={"username": "admin", "password": "admin-password-1", "token": token},
        follow_redirects=False,
    )
    assert r.status_code == 303, r.text
    csrf = re.search(r'name="csrf_token" value="([^"]+)"', client.get("/tokens").text)
    assert csrf
    return csrf.group(1)


def test_pairing_page_creates_a_token_and_shows_the_qr_code(client: TestClient) -> None:
    csrf = login(client)
    r = client.post("/tokens", data={"name": "Pixel", "csrf_token": csrf})
    assert r.status_code == 200, r.text
    assert "<svg" in r.text
    assert "Pixel" in r.text
    found = re.search(r"<code>(paperdeck://push-pair\?[^<]+)</code>", r.text)
    assert found
    uri = found.group(1).replace("&amp;", "&")
    query = parse_qs(urlparse(uri).query)
    assert query["url"] == ["https://push.example.com"]
    bearer = {"Authorization": f"Bearer {query['token'][0]}"}
    assert client.get("/api/v1/me", headers=bearer).status_code == 200
