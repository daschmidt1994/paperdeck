"""The database files and the logs must never contain user names, secrets or tokens in clear text."""

import httpx


async def test_nothing_sensitive_is_stored_or_logged(harness, caplog):
    usernames = ["Zebulon.Q-Sensitive", "quirinia.private@example.com"]
    device = await harness.device("fcm-VERY-SECRET-TOKEN-123")
    instance = await device.instance()
    await device.subscribe(instance, usernames[0])
    other = await harness.device("fcm-OTHER-SECRET-TOKEN-456")
    await other.join(instance)
    await other.subscribe(instance, usernames[1])
    harness.google.fcm_responses = [
        httpx.Response(500),
        httpx.Response(400, json={"error": {"status": "INVALID_ARGUMENT", "message": "bad payload"}}),
    ]
    for doc_id, user in enumerate(usernames, 1):
        assert (await harness.hook(instance, doc_id, user)).status_code == 202
    for params in ({"doc_id": "9", "user": usernames[0]}, {"doc_id": "x", "user": usernames[1]}):
        await harness.client.post(
            f"/v1/hooks/{instance['instance_id']}",
            headers={"X-Paperdeck-Secret": instance["webhook_secret"]},
            params=params,
        )
    wrong_secret = "wrong-secret-value-that-must-not-leak"
    await harness.hook(instance, 5, usernames[0], secret=wrong_secret)
    invalid = await device.request(
        "PUT",
        f"/v1/instances/{instance['instance_id']}/subscription",
        json={"username": usernames[0], "enabled": "nope"},
    )
    assert usernames[0] not in invalid.text
    await harness.ctx.drain()

    data_dir = harness.ctx.settings.data_dir
    database = b"".join(p.read_bytes() for p in data_dir.glob("hosted-push.sqlite3*"))
    assert database
    forbidden = [
        *usernames,
        *(u.casefold() for u in usernames),
        "fcm-VERY-SECRET-TOKEN-123",
        "fcm-OTHER-SECRET-TOKEN-456",
        device.secret,
        other.secret,
        instance["webhook_secret"],
        wrong_secret,
    ]
    logs = "\n".join(f"{r.getMessage()} {r.__dict__}" for r in caplog.records) + caplog.text
    assert "Webhook for instance" in logs
    for value in forbidden:
        assert value.encode() not in database, value
        assert value not in logs, value
    for full_id in (device.id, other.id, instance["instance_id"]):
        # full ids may only appear in the test client's own request log lines
        ours = "\n".join(r.getMessage() for r in caplog.records if r.name.startswith("hosted_push"))
        assert full_id not in ours
