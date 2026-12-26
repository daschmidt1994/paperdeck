"""End to end without Google: the exact request sequence of the app, then the pushes it must receive.

The bodies below are copied from the app's Dart code (each names its source file). ``test_fixtures_match_the_app``
fails when those files change, so the copies cannot silently drift.
"""

from pathlib import Path

import pytest

from hosted_push import scheduler

APP = Path(__file__).parents[2] / "app" / "lib" / "features"

# Literal source fragments of the request bodies used here, per Dart file.
DART = {
    "push/hosted/hosted_push_client.dart": [
        "'POST', 'installations/challenge'",
        "'nonce': nonce, 'integrity_token': integrityToken, 'platform': platform, "
        "'fcm_token': fcmToken, 'locale': locale,",
        "_request<Map<String, dynamic>>('POST', 'instances', <String, dynamic>{})",
        "{'webhook_secret': webhookSecret}",
        "'username': username, 'enabled': enabled, 'quiet_hours': quietHours?.toJson(),",
        "Map<String, dynamic> toJson() => {'start': start, 'end': end, 'tz': tz};",
        "'key': key,",
        "'fire_at': '${fireAt.toUtc().toIso8601String().split('.').first.replaceFirst('Z', '')}Z',",
        "'doc_id': ?docId,",
        "'reminders': [for (final r in reminders) r.toJson()],",
        "'Bearer ${credentials.id}.${credentials.secret}'",
    ],
    "push/hosted/hosted_workflow.dart": [
        "'use_params': true, 'as_json': false, "
        "'params': {'doc_id': '{{doc_id}}', 'user': '{{owner_username}}'},",
        "'headers': {hostedSecretHeader: secret},",
        "const hostedSecretHeader = 'X-Paperdeck-Secret';",
    ],
}


def _squash(text: str) -> str:
    return "".join(text.split())


@pytest.mark.parametrize("name", DART)
def test_fixtures_match_the_app(name):
    path = APP / name
    if not path.is_file():
        pytest.skip("the app sources are not part of this checkout")
    source = _squash(path.read_text())
    for fragment in DART[name]:
        assert _squash(fragment) in source, fragment


class App:
    """One app installation, sending what ``hosted_push_client.dart`` sends."""

    def __init__(self, harness) -> None:
        self.harness, self.headers = harness, {}

    async def call(self, method: str, path: str, status: int, **kwargs):
        response = await self.harness.client.request(method, f"/v1/{path}", headers=self.headers, **kwargs)
        await self.harness.ctx.drain()
        assert response.status_code == status, f"{method} {path}: {response.text}"
        return response.json() if response.content else None

    async def register(self, fcm_token: str) -> None:
        # HostedManager.register (hosted_manager.dart): challenge, then register with its nonce.
        nonce = (await self.call("POST", "installations/challenge", 200))["nonce"]
        body = {
            "nonce": nonce,
            "integrity_token": None,  # hosted_platform.dart: no cloud project, no token
            "platform": "android",
            "fcm_token": fcm_token,
            "locale": "de",
        }
        out = await self.call("POST", "installations", 201, json=body)
        self.headers = {"Authorization": f"Bearer {out['installation_id']}.{out['installation_secret']}"}

    async def subscribe(self, instance: str, quiet: dict | None = None) -> None:
        body = {"username": "daniel", "enabled": True, "quiet_hours": quiet}
        await self.call("PUT", f"instances/{instance}/subscription", 200, json=body)


async def paperless_webhook(harness, instance: dict, doc_id: int, owner: str):
    """What Paperless sends for the workflow of ``hosted_workflow.dart``: form fields plus the secret header."""
    path = instance["webhook_url"].removeprefix("https://push.example.com")
    response = await harness.client.post(
        path,
        headers={"X-Paperdeck-Secret": instance["webhook_secret"]},
        data={"doc_id": str(doc_id), "user": owner},
    )
    await harness.ctx.drain()
    assert response.status_code == 202, response.text


async def test_setup_document_push_and_reminders(harness):
    google, clock = harness.google, harness.clock
    app = App(harness)
    await app.register("fcm-app")
    instance = await app.call("POST", "instances", 201, json={})
    iid = instance["instance_id"]
    await app.subscribe(iid)

    await app.call("POST", f"instances/{iid}/test", 202)
    test_push = google.messages.pop()
    assert test_push["token"] == "fcm-app" and test_push["android"]["priority"] == "high"
    assert set(test_push["data"]) == {"v", "src", "type", "instance", "event"}
    assert test_push["data"]["type"] == "test"

    await paperless_webhook(harness, instance, 345, "daniel")
    [message] = google.messages
    event = message["data"].pop("event")
    assert event
    assert message["data"] == {
        "v": "1",
        "src": "hosted",
        "type": "document_added",
        "instance": iid,
        "doc_id": "345",
    }
    google.messages.clear()

    # A second device of the same Paperless reads the secret from the workflow and joins.
    second = App(harness)
    await second.register("fcm-second")
    await second.call(
        "POST", f"instances/{iid}/join", 200, json={"webhook_secret": instance["webhook_secret"]}
    )
    await second.subscribe(iid)

    # HostedReminderSync: GET the remote set, then PUT the full desired one (hosted_reminder_sync.dart).
    url = f"instances/{iid}/reminders"
    assert await app.call("GET", url, 200) == {"reminders": []}
    reminders = [
        {"key": "r12:doc345:2027-01-31", "fire_at": "2026-06-01T13:00:00Z", "doc_id": 345},
        {"key": "r1:2026-06-01T1500", "fire_at": "2026-06-01T15:00:00Z"},
    ]
    assert await app.call("PUT", url, 200, json={"reminders": reminders}) == {"pending": 2}

    clock.advance(hours=1, seconds=30)
    assert await scheduler.fire_due_reminders(harness.ctx) == 1
    [message] = google.messages
    assert message["token"] == "fcm-app"
    assert message["data"].pop("event")
    assert message["data"] == {
        "v": "1",
        "src": "hosted",
        "type": "reminder",
        "instance": iid,
        "doc_id": "345",
        "key": "r12:doc345:2027-01-31",
    }
    listed = (await app.call("GET", url, 200))["reminders"]
    assert [(r["key"], r["fired_at"] is not None) for r in listed] == [
        ("r12:doc345:2027-01-31", True),
        ("r1:2026-06-01T1500", False),
    ]
    await app.call("GET", "installations/me", 200)  # hosted_keep_alive.dart


async def test_resending_a_reminder_postponed_by_quiet_hours(harness):
    """``planReminders`` (hosted_occurrences.dart) re-sends entries the relay still holds with their past time."""
    app = App(harness)
    await app.register("fcm-app")
    iid = (await app.call("POST", "instances", 201, json={}))["instance_id"]
    # 12:00 UTC is 14:00 in Vienna; quiet until 17:00 local, 15:00 UTC.
    await app.subscribe(iid, quiet={"start": "13:00", "end": "17:00", "tz": "Europe/Vienna"})
    url = f"instances/{iid}/reminders"
    entry = {"key": "r1:2026-06-01T1400", "fire_at": "2026-06-01T12:00:00Z"}
    await app.call("PUT", url, 200, json={"reminders": [entry]})
    await scheduler.fire_due_reminders(harness.ctx)

    for _ in range(2):  # well over five minutes later the past time is accepted and the entry stays pending
        harness.clock.advance(hours=1)
        [remote] = (await app.call("GET", url, 200))["reminders"]
        assert remote["fired_at"] is None
        resent = {"key": remote["key"], "fire_at": remote["fire_at"]}
        assert await app.call("PUT", url, 200, json={"reminders": [resent]}) == {"pending": 1}
    assert harness.google.messages == []

    harness.clock.advance(hours=1)
    assert await scheduler.fire_due_reminders(harness.ctx) == 1
    assert [m["data"]["key"] for m in harness.google.messages] == [entry["key"]]
