import httpx
import pytest

from hosted_push.models import Event, Installation, Instance


async def setup(harness):
    alice, bob = await harness.device("token-alice"), await harness.device("token-bob")
    instance = await alice.instance()
    await bob.join(instance)
    await alice.subscribe(instance, "Alice")
    await bob.subscribe(instance, "bob")
    return alice, bob, instance


def tokens(harness):
    return sorted(m["token"] for m in harness.google.messages)


async def test_routes_by_user_and_owner_less_to_all(harness):
    _, _, instance = await setup(harness)
    assert (await harness.hook(instance, 1, "alice")).status_code == 202  # casefolded
    assert tokens(harness) == ["token-alice"]
    data = harness.google.messages[0]["data"]
    assert data["type"] == "document_added" and data["doc_id"] == "1"
    assert all(isinstance(v, str) for v in data.values()) and "key" not in data
    harness.google.messages.clear()
    await harness.hook(instance, 2, "")
    assert tokens(harness) == ["token-alice", "token-bob"]
    harness.google.messages.clear()
    await harness.hook(instance, 3, "carol")
    assert tokens(harness) == []


async def test_disabled_and_unsubscribed_members_get_nothing(harness):
    alice, _, instance = await setup(harness)
    third = await harness.device("token-third")
    await third.join(instance)  # never subscribes
    await alice.subscribe(instance, "alice", enabled=False)
    await harness.hook(instance, 1, "")
    assert tokens(harness) == ["token-bob"]


async def test_dedup_within_24_hours(harness):
    _, _, instance = await setup(harness)
    await harness.hook(instance, 7, "bob")
    assert (await harness.hook(instance, 7, "bob")).status_code == 202
    assert len(harness.google.messages) == 1
    harness.clock.advance(hours=25)
    await harness.hook(instance, 7, "bob")
    assert len(harness.google.messages) == 2
    with harness.ctx.sessions() as db:
        assert db.query(Event).count() == 2


@pytest.mark.parametrize(
    "request_kwargs",
    [
        {"data": {"doc_id": "5", "user": "bob"}},
        {"json": {"doc_id": 5, "user": "bob"}},
        {"json": {"doc_id": "5", "user": "bob"}},
        {"params": {"doc_id": "5", "user": "bob"}},
    ],
)
async def test_accepts_form_json_and_query(harness, request_kwargs):
    _, _, instance = await setup(harness)
    response = await harness.client.post(
        f"/v1/hooks/{instance['instance_id']}",
        headers={"X-Paperdeck-Secret": instance["webhook_secret"]},
        **request_kwargs,
    )
    await harness.ctx.drain()
    assert response.status_code == 202, response.text
    assert tokens(harness) == ["token-bob"]


@pytest.mark.parametrize("doc_id", ["0", "-1", "abc", "1.5", "", "9" * 30, "²"])
async def test_rejects_bad_doc_ids(harness, doc_id):
    _, _, instance = await setup(harness)
    response = await harness.hook(instance, doc_id)
    assert response.status_code == 422


async def test_wrong_secret_and_unknown_instance_look_alike(harness):
    _, _, instance = await setup(harness)
    wrong = await harness.hook(instance, secret="w" * 43)
    unknown = await harness.hook({**instance, "instance_id": "nope"})
    missing = await harness.client.post(f"/v1/hooks/{instance['instance_id']}", data={"doc_id": "1"})
    assert wrong.status_code == unknown.status_code == missing.status_code == 401
    assert wrong.json() == unknown.json() == missing.json()


async def test_blocked_instance(harness):
    _, _, instance = await setup(harness)
    with harness.ctx.sessions() as db:
        db.get(Instance, instance["instance_id"]).blocked = True
        db.commit()
    assert (await harness.hook(instance)).status_code == 403
    assert (await harness.hook(instance, secret="w" * 43)).status_code == 401


async def test_rate_limit_counts_only_authenticated_calls(make_harness):
    h = await make_harness(webhook_rate_per_minute=2, auth_failures_per_minute=100)
    _, _, instance = await setup(h)
    for _ in range(5):
        await h.hook(instance, secret="w" * 43)
    assert [(await h.hook(instance, i)).status_code for i in range(1, 4)] == [202, 202, 429]


async def test_body_limit_before_parsing(harness):
    _, _, instance = await setup(harness)
    url = f"/v1/hooks/{instance['instance_id']}"
    response = await harness.client.post(url, content=b"x" * 4097)  # no secret: size wins
    assert response.status_code == 413 and response.json() == {"detail": "body_too_large"}

    async def chunks():
        for _ in range(5):
            yield b"y" * 1000

    assert (await harness.client.post(url, content=chunks())).status_code == 413


async def test_dead_token_marks_installation_gone(harness):
    alice, _, instance = await setup(harness)
    harness.google.fcm_responses = [
        httpx.Response(
            404, json={"error": {"status": "NOT_FOUND", "details": [{"errorCode": "UNREGISTERED"}]}}
        )
    ]
    await harness.hook(instance, 1, "alice")
    with harness.ctx.sessions() as db:
        assert db.get(Installation, alice.id).gone_at is not None
    await harness.hook(instance, 2, "alice")
    assert len(harness.google.messages) == 1


async def test_rejects_unpaired_surrogates_in_the_user_name(harness):
    _, _, instance = await setup(harness)
    response = await harness.client.post(
        f"/v1/hooks/{instance['instance_id']}",
        headers={"X-Paperdeck-Secret": instance["webhook_secret"], "Content-Type": "application/json"},
        content=b'{"doc_id": 1, "user": "\\ud800"}',
    )
    assert response.status_code == 422
