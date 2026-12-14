"""
Scheduler — in-process trigger for the Episode Generator PRD's scheduled
path ("Per-customer cron in their tz at T-60"), added as pure additive
infrastructure. Per the PRD, "They share the pipeline and differ only in
trigger and latency budget" — nothing in episode_generator.py's pipeline
changed to add this, only the `path`/`fecha` parameters on run_generation
so a caller can say which path/day it's triggering for.

Built: an asyncio background task, started from app.main's lifespan, that
wakes up once a minute, finds every onboarded customer with at least one
active Request whose Profile.delivery_time is currently ~60 minutes away
in their own Profile.delivery_timezone, and — if they don't already have a
scheduled GenerationJob for that delivery day — calls
episode_generator.run_generation(..., path=EpisodePath.scheduled) for them.

Why asyncio instead of APScheduler: this only needs "wake up once a minute
and run an async DB query," which a bare `while True: ... ; await
asyncio.sleep(60)` does without a new dependency, a job store, or a second
way of scheduling things to reason about. APScheduler's per-job cron
scheduling would be a better fit if the trigger check itself were
expensive or needed persistence across restarts (it doesn't — this
recomputes from Profile/Request state every tick), so it isn't worth
the added dependency for a single-instance deployment.

Deliberately simplified:
- Closest-minute granularity, not precise-to-the-second. The tick interval
  is 60s and a customer fires when "now" (in their own tz) floors to the
  same minute as their T-60 instant; a slow tick (the previous tick still
  running, a GC pause) can push an actual trigger a few seconds either
  side of the target minute. Fine given the PRD's own +30 min slack; not
  fine if this ever needs second-level precision.
- No distributed lock. This assumes it is the only process ticking, which
  is true today (single Railway replica). If this service is ever scaled
  to 2+ replicas, every replica would tick independently and try to
  trigger the same customers at the same minute — the
  (customer_id, fecha, path=scheduled) GenerationJob uniqueness check
  below reduces this to a race rather than a guarantee (whichever replica
  commits its job row first wins; a second replica reading before that
  commit lands would still double-fire). Add a real lock (e.g. Postgres
  `pg_try_advisory_lock`) or move to a real job queue before scaling
  replicas.
- Per-customer errors (a bad timezone string, a DB hiccup, the pipeline
  itself raising) are caught and logged inside the tick per customer; they
  never stop the ticker or block the other customers due in that same
  tick.

Built: the late-job watchdog. Every tick, after triggering this minute's
due customers, also calls episode_generator.check_late_jobs(db) — it scans
every non-terminal GenerationJob (any path, any customer) whose eta plus
the PRD's +30 min hard limit has passed and relabels it JobStatus.late
(see that function's docstring for exactly what "relabel" means and why
this never tries to cancel the in-flight run). Reusing this tick rather
than adding a second ticker: the check applies uniformly to both paths
now that both set a real `eta` (see episode_generator._compute_eta), it's
a cheap query, and there's no new process/dependency to add — the same
tradeoffs (closest-minute granularity, no distributed lock) already
documented above for triggering apply here too, and are fine given the
PRD's own 30 min slack.

Deferred:
- Explicit reschedule-on-delivery_time-change (PRD: "delivery_time changes
  reschedule via Notifications + Settings"): not needed as a separate step
  here, because this ticker reads Profile.delivery_time fresh every
  minute instead of pre-computing a schedule — an edited delivery_time
  takes effect on the very next tick automatically. Surfacing that change
  to the customer via Notifications/Settings is still deferred (neither
  module exists).
- On-demand jobs getting "higher queue priority" (PRD): doesn't apply yet
  since there is no queue — on-demand and scheduled runs both execute
  inline, sequentially, in this one process.
"""
import asyncio
import logging
import os
import uuid
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from sqlalchemy import select

from app.core.config import settings
from app.db.session import AsyncSessionLocal
from app.models.cliente import Cliente
from app.models.episode import EpisodePath
from app.models.generation_job import GenerationJob
from app.models.profile import Profile
from app.models.request import Request, RequestStatus
from app.services.episode_generator import check_late_jobs, run_generation
from app.services.news_pipeline import run_scheduled_slot

logger = logging.getLogger(__name__)

_TICK_SECONDS = 60
_LEAD_MINUTES = 60


def _floor_to_minute(dt: datetime) -> datetime:
    return dt.replace(second=0, microsecond=0)


async def _due_candidates(db) -> list[tuple[uuid.UUID, date]]:
    """
    Onboarded customers with >=1 active Request whose T-60 instant, in
    their own delivery_timezone, falls in the current minute. Each result
    pairs the customer *id* with the delivery date (their own local date) the
    triggered episode is for — which is *not* always "today" server-side:
    a delivery_time before 01:00 local fires its T-60 trigger the previous
    local evening, so the delivery date is one day ahead of the trigger's
    own local date.
    """
    has_active_request = (
        select(Request.id)
        .where(Request.customer_id == Cliente.id, Request.status == RequestStatus.active)
        .exists()
    )
    stmt = (
        select(Cliente, Profile)
        .join(Profile, Profile.customer_id == Cliente.id)
        .where(
            Cliente.onboarding_complete.is_(True),
            Profile.delivery_time.isnot(None),
            has_active_request,
        )
    )
    result = await db.execute(stmt)

    # Ids, not ORM instances, and deliberately so: `_tick` rolls this same
    # session back when a customer fails, and a rollback expires every object
    # in the session's identity map -- including the rows for customers this
    # tick has not reached yet. Handing those expired instances to the next
    # iteration is what made one bad customer kill the whole tick.
    due: list[tuple[uuid.UUID, date]] = []
    for cliente, perfil in result.all():
        try:
            tz = ZoneInfo(perfil.delivery_timezone)
        except ZoneInfoNotFoundError:
            logger.error("scheduler: unknown delivery_timezone %r for customer %s", perfil.delivery_timezone, cliente.id)
            continue

        now_local = _floor_to_minute(datetime.now(tz))
        # Delivery is always "today" or "tomorrow" relative to now's local date —
        # never further out, since the trigger is at most _LEAD_MINUTES before it.
        for delivery_date in (now_local.date(), now_local.date() + timedelta(days=1)):
            trigger_at = datetime.combine(delivery_date, perfil.delivery_time, tzinfo=tz) - timedelta(minutes=_LEAD_MINUTES)
            if _floor_to_minute(trigger_at) == now_local:
                due.append((cliente.id, delivery_date))
                break
    return due


async def _already_has_scheduled_job(db, customer_id, delivery_date: date) -> bool:
    result = await db.execute(
        select(GenerationJob.id).where(
            GenerationJob.customer_id == customer_id,
            GenerationJob.fecha == delivery_date,
            GenerationJob.path == EpisodePath.scheduled,
        )
    )
    return result.scalar_one_or_none() is not None


async def _tick() -> None:
    async with AsyncSessionLocal() as db:
        for customer_id, delivery_date in await _due_candidates(db):
            try:
                if await _already_has_scheduled_job(db, customer_id, delivery_date):
                    continue
                # Loaded fresh inside the loop, after any previous iteration's
                # rollback, so this instance is always attached and populated.
                cliente = await db.get(Cliente, customer_id)
                if cliente is None:  # deleted between the scan and now
                    continue
                await run_generation(db, cliente, path=EpisodePath.scheduled, fecha=delivery_date)
            except Exception:
                # One customer's bad data or a transient failure shouldn't stop the
                # rest of this tick, or the next one, from running. Roll back first —
                # an error from the pre-checks above (outside run_generation's own
                # try/except) can leave this shared session's transaction aborted,
                # which would otherwise fail every subsequent customer in this tick too.
                await db.rollback()
                # `customer_id` is a plain UUID, never an ORM attribute. The
                # rollback above has just expired every instance in this
                # session, so reading `cliente.id` here would trigger a lazy
                # refresh -- IO, from a context with no greenlet -- and raise
                # MissingGreenlet *from the error handler*. That is exactly what
                # happened in production: the handler died before it could log,
                # the exception escaped to _run_forever, and the scheduled
                # episode silently never fired, every day, for any customer.
                logger.exception("scheduler: failed to trigger scheduled generation for customer %s", customer_id)

        try:
            await check_late_jobs(db)
        except Exception:
            # Same isolation principle as the per-customer loop above: a problem in the
            # watchdog scan (e.g. a transient DB error) shouldn't stop this tick's
            # triggering from having happened, or block the next tick from running.
            await db.rollback()
            logger.exception("scheduler: check_late_jobs failed")


async def _run_forever() -> None:
    while True:
        try:
            await _tick()
        except Exception:
            logger.exception("scheduler: tick failed")
        await asyncio.sleep(_TICK_SECONDS)


_NEWS_TICK_SECONDS = 600


def news_scheduler_enabled() -> bool:
    """Read from the environment on every call (runtime kill switch)."""
    return os.getenv("NEWS_SCHEDULER_ENABLED", "true").strip().lower() not in ("0", "false", "no", "off")


async def _news_tick() -> dict:
    """News feed slots, per customer timezone (local 05:00 and 13:00 bands).
    Each tick runs the (topic, local date, slot) keys open in any follower
    timezone. Idempotent: the NewsRun unique (topic, date, slot) row makes
    every tick after the first a no-op for a key, and a restart mid-day simply
    catches up. Cost is per distinct key, never per follower (see
    app/services/news_pipeline.py)."""
    if not news_scheduler_enabled():
        return {"enabled": False}
    async with AsyncSessionLocal() as db:
        return await run_scheduled_slot(db, max_topics=settings.NEWS_MAX_TOPICS_PER_SLOT)


async def _run_news_forever() -> None:
    while True:
        try:
            await _news_tick()
        except Exception:
            logger.exception("scheduler: news tick failed")
        await asyncio.sleep(_NEWS_TICK_SECONDS)


class Scheduler:
    """Owns the background tasks' lifecycle so app.main's lifespan can start
    them on startup and cancel them cleanly on shutdown."""

    def __init__(self) -> None:
        self._task: asyncio.Task | None = None
        self._news_task: asyncio.Task | None = None

    def start(self) -> None:
        if self._task is not None:
            return
        self._task = asyncio.create_task(_run_forever())
        self._news_task = asyncio.create_task(_run_news_forever())  # gated per tick, not here

    async def stop(self) -> None:
        for attr in ("_task", "_news_task"):
            task = getattr(self, attr)
            if task is None:
                continue
            task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                pass
            setattr(self, attr, None)


scheduler = Scheduler()
