"""
Research runs concurrently, in order, and each topic commits its own work.

Research is the long pole of episode generation: one web-search model call
per topic, and before this they ran strictly one after another, so a
listener with sixteen topics waited for sixteen round trips end to end.

These assert the three properties that make the concurrent version correct
rather than merely faster. The first is about speed; the other two are the
ones that would silently corrupt an episode or quietly inflate the bill.
"""
import asyncio
import uuid
from datetime import time as dt_time

import pytest

from app.models.cliente import AuthProvider, Cliente
from app.models.profile import Profile
from app.models.request import CreatedFrom, Request, RequestKind, RequestStatus
from app.services import ai_platform, episode_generator
from app.services.episode_generator import run_generation
from tests.fakes import fake_block, fake_findings


async def _customer_with_topics(db, n: int) -> Cliente:
    c = Cliente(email=f"{uuid.uuid4()}@example.com", auth_provider=AuthProvider.email,
                hashed_password=None, nombre="Concurrency Test", idioma="en",
                onboarding_complete=True)
    db.add(c)
    await db.flush()
    db.add(Profile(customer_id=c.id, delivery_time=dt_time(7, 0), delivery_timezone="UTC"))
    for i in range(n):
        db.add(Request(customer_id=c.id, kind=RequestKind.standing, raw_text=f"topic number {i}",
                       structured={"topic": f"topic-{i}"}, status=RequestStatus.active,
                       created_from=CreatedFrom.onboarding))
    await db.commit()
    await db.refresh(c)
    return c


@pytest.mark.asyncio
async def test_research_runs_several_topics_at_once(full_db_session, monkeypatch):
    """
    Peak simultaneous research calls reach the configured limit instead of
    staying at one. Counted, not timed, so it cannot flake on a slow machine.
    """
    monkeypatch.setattr(episode_generator, "RESEARCH_CONCURRENCY", 4)

    en_vuelo = 0
    pico = 0

    async def _research(*a, **kw):
        nonlocal en_vuelo, pico
        en_vuelo += 1
        pico = max(pico, en_vuelo)
        try:
            await asyncio.sleep(0.05)  # hold the slot so overlap is observable
            return fake_findings(no_news=True)
        finally:
            en_vuelo -= 1

    monkeypatch.setattr(ai_platform, "research_topic", _research)
    monkeypatch.setattr(ai_platform, "write_block", lambda *a, **kw: fake_block())

    cliente = await _customer_with_topics(full_db_session, 8)
    await run_generation(full_db_session, cliente)

    assert pico == 4, f"expected 4 topics researched at once, peak was {pico}"


@pytest.mark.asyncio
async def test_findings_keep_their_topic_order(full_db_session, monkeypatch):
    """
    Concurrency must not shuffle the episode. Results are zipped back onto the
    requests that asked for them, so a slow topic finishing last must still
    land in its own slot -- otherwise a listener gets one topic's research
    narrated under another topic's name.
    """
    monkeypatch.setattr(episode_generator, "RESEARCH_CONCURRENCY", 4)
    vistos: list[str] = []

    async def _research(db, *a, topic=None, **kw):
        # Reverse the completion order relative to the start order: the first
        # topic sleeps longest, so it finishes last.
        indice = int(topic.split("-")[1])
        await asyncio.sleep(0.02 * (4 - indice))
        vistos.append(topic)
        f = fake_findings()
        f.headline = f"headline for {topic}"
        return f

    async def _write(db, *a, findings=None, topic=None, **kw):
        assert findings.headline == f"headline for {topic}", (
            f"findings for {findings.headline!r} were handed to block {topic!r}"
        )
        return fake_block()

    monkeypatch.setattr(ai_platform, "research_topic", _research)
    monkeypatch.setattr(ai_platform, "write_block", _write)

    cliente = await _customer_with_topics(full_db_session, 4)
    await run_generation(full_db_session, cliente)

    # Proves the test actually exercised out-of-order completion.
    assert vistos != sorted(vistos), "topics completed in start order; the ordering risk was not exercised"


@pytest.mark.asyncio
async def test_a_failing_topic_fails_the_generation(full_db_session, monkeypatch):
    """
    Failure semantics are unchanged from the sequential version: one research
    error still fails the whole episode rather than quietly shipping a short
    one. gather(return_exceptions=True) must re-raise, not swallow.
    """
    monkeypatch.setattr(episode_generator, "RESEARCH_CONCURRENCY", 4)

    async def _research(db, *a, topic=None, **kw):
        if topic == "topic-2":
            raise RuntimeError("research exploded")
        return fake_findings(no_news=True)

    monkeypatch.setattr(ai_platform, "research_topic", _research)
    monkeypatch.setattr(ai_platform, "write_block", lambda *a, **kw: fake_block())

    cliente = await _customer_with_topics(full_db_session, 4)
    job = await run_generation(full_db_session, cliente)

    assert job.status.value == "failed", f"a failed topic left the job on {job.status.value!r}"
