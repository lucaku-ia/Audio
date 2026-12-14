"""
Scheduler fault isolation.

Regression for a production outage: the scheduled episode silently never
fired, for any customer, for days. Both bugs are in `_tick`'s error path.

`_tick` holds one session for the whole tick and calls `await db.rollback()`
when a customer fails -- which expires *every* instance in that session's
identity map, including the Cliente rows for customers the tick has not
reached yet. Touching one afterwards triggers a lazy refresh: IO, from a
context with no greenlet, so SQLAlchemy raises MissingGreenlet. That hit
twice over. The handler's own `cliente.id` raised before it could log, so
the real error was never recorded; and the exception escaped `_tick` into
`_run_forever`, which logged "tick failed" and slept -- so one bad customer
took down every customer's episode, every day, invisibly.

`_tick` now carries plain UUIDs across the loop and loads each Cliente fresh
inside its own iteration.
"""
import uuid
from datetime import datetime, timedelta, timezone

import pytest

from app.db import session as db_session_module
from app.models.profile import Profile
from app.services import scheduler
from tests.news_helpers import make_customer


@pytest.fixture(autouse=True)
async def _fresh_app_engine():
    """
    `_tick` opens its own session from the app's global engine, not the
    test's. That engine pools asyncpg connections, and each test runs in a
    new event loop, so a connection opened by the previous test is bound to
    a loop that is now closed. Dispose around every test in this file.
    """
    await db_session_module.engine.dispose()
    yield
    await db_session_module.engine.dispose()


async def _due_customer(db, *, tz: str = "UTC"):
    """A customer whose T-60 trigger instant is the current minute."""
    cliente = await make_customer(db, topic="rates")
    fire_at = (datetime.now(timezone.utc) + timedelta(minutes=scheduler._LEAD_MINUTES)).replace(second=0, microsecond=0)
    db.add(Profile(customer_id=cliente.id, delivery_time=fire_at.time(), delivery_timezone=tz))
    await db.commit()
    return cliente.id


@pytest.mark.asyncio
async def test_one_failing_customer_does_not_stop_the_others(db_session, monkeypatch):
    """
    Every due customer is attempted even when the first one raises, and the
    tick itself does not blow up. Before the fix the first failure poisoned
    the shared session and the tick died on the handler's own logging call.
    """
    first = await _due_customer(db_session)
    second = await _due_customer(db_session)

    attempted: list[uuid.UUID] = []

    async def _boom(db, cliente, **kwargs):
        # Read an ORM attribute, as the real pipeline does, so an expired
        # instance would surface here exactly as it did in production.
        attempted.append(cliente.id)
        raise RuntimeError("pipeline exploded")

    monkeypatch.setattr(scheduler, "run_generation", _boom)

    await scheduler._tick()  # must not raise

    assert set(attempted) >= {first, second}, (
        f"only {len(attempted)} of 2 due customers were attempted: one failure "
        "still stops the rest of the tick"
    )


@pytest.mark.asyncio
async def test_failure_is_logged_with_the_customer_id(db_session, monkeypatch, caplog):
    """
    The real error reaches the log. The handler must not touch the ORM object
    it has just expired -- that is what silently swallowed every diagnosis.
    """
    customer_id = await _due_customer(db_session)

    async def _boom(db, cliente, **kwargs):
        raise RuntimeError("pipeline exploded")

    monkeypatch.setattr(scheduler, "run_generation", _boom)

    with caplog.at_level("ERROR"):
        await scheduler._tick()

    assert "pipeline exploded" in caplog.text, "the underlying failure was never logged"
    assert str(customer_id) in caplog.text, "the log does not say which customer failed"
    assert "MissingGreenlet" not in caplog.text, "the error handler is still doing ORM IO"
