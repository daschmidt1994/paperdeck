from hosted_push.models import Instance, Membership


async def test_create_join_and_limits(make_harness):
    h = await make_harness(max_installations_per_instance=2, max_instances_per_installation=2)
    first, second, third = [await h.device(f"t{i}") for i in range(3)]
    instance = await first.instance()
    assert instance["webhook_url"] == f"https://push.example.com/v1/hooks/{instance['instance_id']}"
    assert (await second.join(instance)).json() == {"instance_id": instance["instance_id"]}
    assert (await second.join(instance)).status_code == 200  # idempotent
    full = await third.join(instance)
    assert full.status_code == 409 and full.json() == {"detail": "instance_full"}
    await first.instance()
    over = await first.request("POST", "/v1/instances", json={})
    assert over.status_code == 409 and over.json() == {"detail": "instance_limit"}


async def test_join_needs_the_secret_and_hides_existence(harness):
    owner, stranger = await harness.device("a"), await harness.device("b")
    instance = await owner.instance()
    wrong = await stranger.join({**instance, "webhook_secret": "w" * 43})
    unknown = await stranger.join({**instance, "instance_id": "00000000-0000-0000-0000-000000000000"})
    assert wrong.status_code == unknown.status_code == 401
    assert wrong.json() == unknown.json()


async def test_non_members_cannot_touch_an_instance(harness):
    owner, stranger = await harness.device("a"), await harness.device("b")
    base = f"/v1/instances/{(await owner.instance())['instance_id']}"
    for method, path, body in [
        ("POST", "/rotate-secret", None),
        ("PUT", "/subscription", {"username": "x", "enabled": True}),
        ("PUT", "/reminders", {"reminders": []}),
        ("GET", "/reminders", None),
        ("POST", "/test", None),
    ]:
        response = await stranger.request(method, base + path, json=body)
        assert response.status_code == 404, path


async def test_rotate_secret(harness):
    device = await harness.device()
    instance = await device.instance()
    response = await device.request("POST", f"/v1/instances/{instance['instance_id']}/rotate-secret")
    new_secret = response.json()["webhook_secret"]
    assert (await harness.hook(instance)).status_code == 401
    assert (await harness.hook(instance, secret=new_secret)).status_code == 202


async def test_unsubscribe_removes_membership_and_orphans(harness):
    device = await harness.device()
    instance = await device.instance()
    await device.subscribe(instance)
    base = f"/v1/instances/{instance['instance_id']}"
    await device.request(
        "PUT", f"{base}/reminders", json={"reminders": [{"key": "k", "fire_at": "2027-01-01T00:00:00Z"}]}
    )
    assert (await device.request("DELETE", f"{base}/subscription")).status_code == 204
    assert (await device.request("DELETE", f"{base}/subscription")).status_code == 204
    with harness.ctx.sessions() as db:
        assert db.query(Membership).count() == 0
        assert db.get(Instance, instance["instance_id"]).orphaned_at is not None
    assert (await device.request("GET", f"{base}/reminders")).status_code == 404


async def test_subscription_validation(harness):
    device = await harness.device()
    base = f"/v1/instances/{(await device.instance())['instance_id']}/subscription"
    quiet = {"start": "22:00", "end": "07:00", "tz": "Europe/Vienna"}
    ok = await device.request("PUT", base, json={"username": "a", "enabled": True, "quiet_hours": quiet})
    assert ok.json()["quiet_hours"] == quiet
    for body in (
        {"username": "", "enabled": True},
        {"username": "a", "enabled": "yes"},
        {"username": "a", "enabled": True, "extra": 1},
        {"username": "a", "enabled": True, "quiet_hours": {**quiet, "tz": "Mars/Base"}},
        {"username": "a", "enabled": True, "quiet_hours": {**quiet, "start": "24:00"}},
        {"username": "a", "enabled": True, "quiet_hours": {**quiet, "end": "22:00"}},
    ):
        response = await device.request("PUT", base, json=body)
        assert response.status_code == 422, body
        assert response.json() == {"detail": "validation_error"}


async def test_test_push(harness):
    first, second = await harness.device("token-a"), await harness.device("token-b")
    instance = await first.instance()
    await second.join(instance)
    response = await first.request("POST", f"/v1/instances/{instance['instance_id']}/test")
    assert response.status_code == 202
    [message] = harness.google.messages
    assert message["token"] == "token-a"
    assert message["android"] == {"priority": "high", "ttl": "86400s"}
    assert set(message) == {"token", "data", "android"}
    assert message["data"] == {
        "v": "1",
        "src": "hosted",
        "type": "test",
        "instance": instance["instance_id"],
        "event": message["data"]["event"],
    }
