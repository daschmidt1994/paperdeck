from datetime import timedelta

import pytest

from hosted_push import cli, scheduler
from hosted_push.models import Challenge, Event, Installation, Instance, Membership, Reminder


async def test_purge_applies_retention(harness):
    ctx = harness.ctx
    stale, gone, active = [await harness.device(t) for t in ("a", "b", "c")]
    lonely = await stale.instance()
    kept = await active.instance()
    await active.subscribe(kept)
    await harness.hook(kept, 1)
    reminders = f"/v1/instances/{kept['instance_id']}/reminders"
    await active.request(
        "PUT", reminders, json={"reminders": [{"key": "k", "fire_at": "2026-06-01T12:00:00Z"}]}
    )
    await scheduler.fire_due_reminders(ctx)
    await harness.nonce()

    harness.clock.advance(days=8)
    removed = scheduler.purge(ctx)
    assert removed["events"] == 1 and removed["reminders"] == 1 and removed["challenges"] == 1

    with ctx.sessions() as db:
        db.get(Installation, gone.id).gone_at = harness.clock()
        db.commit()
    harness.clock.advance(days=31)
    await active.request("GET", "/v1/installations/me")  # keeps it alive
    assert scheduler.purge(ctx)["installations"] == 1
    harness.clock.advance(days=55)
    await active.request("GET", "/v1/installations/me")
    assert scheduler.purge(ctx)["installations"] == 1  # unseen for more than 90 days
    harness.clock.advance(days=7, seconds=1)
    assert scheduler.purge(ctx)["instances"] == 1
    with ctx.sessions() as db:
        assert [i.id for i in db.query(Installation)] == [active.id]
        assert [i.id for i in db.query(Instance)] == [kept["instance_id"]]
        assert db.query(Instance).filter_by(id=lonely["instance_id"]).count() == 0
        assert db.query(Membership).count() == 1
        assert db.query(Event).count() == db.query(Reminder).count() == db.query(Challenge).count() == 0
    assert timedelta(days=90) == scheduler.UNSEEN_RETENTION


async def test_cli(harness, monkeypatch, capsys):
    device = await harness.device()
    instance = await device.instance()
    settings = harness.ctx.settings
    monkeypatch.setenv("HP_DATA_DIR", str(settings.data_dir))
    monkeypatch.setenv("HP_PUBLIC_URL", settings.public_url)
    monkeypatch.setenv("HP_ENC_KEY", settings.enc_key.get_secret_value())
    monkeypatch.setenv("HP_FCM_SERVICE_ACCOUNT_FILE", str(settings.fcm_service_account_file))
    monkeypatch.setenv("HP_INTEGRITY_MODE", "off")

    cli.main(["stats"])
    assert "installations: 1" in capsys.readouterr().out
    cli.main(["block-instance", instance["instance_id"][:8]])
    assert (await harness.hook(instance)).status_code == 403
    cli.main(["unblock-instance", instance["instance_id"]])
    assert (await harness.hook(instance)).status_code == 202
    cli.main(["delete-installation", device.id])
    assert (await device.request("GET", "/v1/installations/me")).status_code == 401
    with pytest.raises(SystemExit):
        cli.main(["delete-installation", "abc"])
    with pytest.raises(SystemExit):
        cli.main(["delete-installation", device.id])
    cli.main(["purge"])
    assert "installations:" in capsys.readouterr().out
