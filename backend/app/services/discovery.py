"""
Discovery audio and the news <-> capsule link (capsules design rev 3, Phase 2).

DISCOVERY AUDIO. A news item can be voiced on tap, once per (item, voice), and
the file is then served free to everyone. The text voiced is the stored NewsItem
(title + short_version, falling back to body): listener-independent, no user data.

Flow of POST /news/{id}/audio (see request_audio):
  1. voiced already -> 200 immediately, no guard, no spend.
  2. voicing under a live lease -> 202 'voicing' (single-flight: nobody else pays).
  3. otherwise the caller may START a voicing: age limit and per-user daily rate
     limit are checked, then ai_platform.guard_paid_call for the DISCOVERY
     sentinel (kill switch + daily ceiling from the committed ledger).
  4. the claim is one atomic UPDATE ... RETURNING (attempt counted before the
     paid call, committed before the provider is contacted). Exactly one caller
     wins; the winner's request returns 202 at once and the paid call runs in a
     background task on its OWN session, so a slow provider or a client that
     disconnects never blocks the request or strands a half-paid voicing. The
     client polls GET /news/{id}/audio (free).
  5. failures: bounded (MAX_ATTEMPTS lifetime tries, RETRY_BACKOFF_S between
     them); a crashed worker's lease (LEASE_S) can be reclaimed, consuming an attempt.

States reported (additive `status`): none | voicing | voiced | failed | blocked.
`blocked` carries a stable `code` (ai_paused | discovery_ceiling |
discovery_rate_limited | discovery_too_old) and a localized `message`.

NEWS <-> CAPSULE LINK. enrich() adds, per news item and WITHOUT per-item queries
(a constant 3-4 queries for any page size): the caller's voiced/voicing audio
and `related_capsule`, the caller's OWN published block of the last 2 days whose
request topic normalises (findings_store.normalize) to the item's topic_key, with
cluster mates (same cluster_id) as a secondary hint.
"""
import asyncio
import logging
import uuid
from datetime import datetime, timedelta, timezone

from pydantic import BaseModel
from sqlalchemy import and_, case, func, or_, select, text, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.core import config as ai_config
from app.core.config import settings
from app.core.errors import CodedHTTPException
from app.core.i18n import language_for, msg
from app.core.voices import canonical_key, default_voice_key, provider_voice_id
from app.db.session import AsyncSessionLocal
from app.models.cliente import Cliente
from app.models.discovery import DiscoveryVoicingLog, NewsItemAudio
from app.models.episode import Block, Episode
from app.models.news import NewsItem
from app.models.profile import Profile
from app.models.request import Request
from app.services import ai_platform, capsules, findings_store
from app.services.news_pipeline import request_topic

logger = logging.getLogger(__name__)

PENDING, VOICING, VOICED, FAILED = "pending", "voicing", "voiced", "failed"
NONE, BLOCKED = "none", "blocked"  # response-only states

MAX_ATTEMPTS = 3
RETRY_BACKOFF_S = 45 * 60
# One text (<= MAX_TEXT_CHARS) is ONE single-voice provider request with a 120 s httpx
# timeout and no transport retry, so 8 min is a comfortable worst case. Kept short so a
# deploy/SIGTERM mid-voicing does not hold in-flight slots (DISCOVERY_MAX_INFLIGHT) for long.
LEASE_S = 8 * 60
RESET_AFTER_S = 24 * 3600  # a row that exhausted its attempts may be tried again after this
GLOBAL_LOCK_KEY = 7_201_001  # serializes check + claim across all discovery voicings
POLL_HINT_S = 3
MAX_TEXT_CHARS = 2500
RELATED_WINDOW = timedelta(days=2)

# Tests point this at a sessionmaker bound to the test engine.
session_factory = AsyncSessionLocal
_tasks: set[asyncio.Task] = set()


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _aware(value: datetime | None) -> datetime | None:
    return value.replace(tzinfo=timezone.utc) if value is not None and value.tzinfo is None else value


# ── schemas ──────────────────────────────────────────────────────────────────

class NewsAudioOut(BaseModel):
    status: str  # none | voicing | voiced | failed | blocked
    url: str | None = None
    duration_s: int | None = None
    voice: str | None = None  # the voice key
    language: str | None = None
    code: str | None = None  # stable reason for failed / blocked
    message: str | None = None  # localized, show as is
    retry_after_s: int | None = None  # when to poll again (voicing) or retry (failed)


class NewsAudioStatusOut(NewsAudioOut):
    news_id: str


class RelatedCapsuleOut(BaseModel):
    episode_id: str
    block_id: str
    audio_status: str  # voiced | voicing | pending | failed | blocked | legacy (in the episode file only)
    audio_url: str | None = None  # the capsule's own file, when it has one


# ── state ────────────────────────────────────────────────────────────────────

def _state(row: NewsItemAudio | None, now: datetime) -> tuple[str, str | None, int | None]:
    """(status, code, retry_after_s) for a row. 'none' means: a POST may start a voicing."""
    if row is None:
        return NONE, None, None
    if row.status == VOICED:
        return VOICED, None, None
    updated = _aware(row.updated_at)
    age = (now - updated).total_seconds() if updated is not None else RESET_AFTER_S + 1
    exhausted = (row.attempts or 0) >= MAX_ATTEMPTS
    started = _aware(row.voicing_started_at)
    live = row.status == VOICING and started is not None and (now - started).total_seconds() < LEASE_S
    if live:
        return VOICING, None, POLL_HINT_S  # in flight, even on the last attempt
    if exhausted and row.status in (VOICING, FAILED):
        # No more tries for RESET_AFTER_S, then the row may be tried afresh (no permanent dead end).
        wait = RESET_AFTER_S - age
        return (FAILED, "discovery_failed", int(wait) + 1) if wait > 0 else (NONE, None, None)
    if row.status == VOICING:
        return NONE, None, None  # crashed worker: reclaimable
    if row.status == FAILED:
        wait = RETRY_BACKOFF_S - age
        return (FAILED, "discovery_failed", int(wait) + 1) if wait > 0 else (NONE, None, None)
    if row.error and age < (now - ai_platform._utc_day_start(now)).total_seconds():
        return BLOCKED, row.error, None  # a refusal from earlier today only
    return NONE, None, None


def _out(row: NewsItemAudio | None, status: str, code: str | None, retry: int | None, *,
         language, voice: str | None, news_id=None, with_message=True):
    kwargs = dict(
        status=status, voice=voice, code=code, retry_after_s=retry,
        url=row.audio_url if row is not None and status == VOICED else None,
        duration_s=row.duration_s if row is not None and status == VOICED else None,
        language=row.language if row is not None else None,
    )
    if with_message:
        text_code = "discovery_voicing" if status == VOICING else code
        kwargs["message"] = msg(text_code, language) if text_code else None
    return NewsAudioStatusOut(news_id=str(news_id), **kwargs) if news_id is not None else NewsAudioOut(**kwargs)


# ── voice and text ───────────────────────────────────────────────────────────

def voice_key_for(item_language: str | None, profile_voice: str | None) -> str:
    """The caller's voice for an item: their profile voice if it is in the allowlist of the
    language the item is written in, else that language's default."""
    lang = language_for(item_language)
    return canonical_key(lang, profile_voice) or default_voice_key(lang)


async def resolve_voice_key(db: AsyncSession, cliente: Cliente, item: NewsItem, requested: str | None) -> str:
    lang = language_for(item.language)
    if requested:
        key = canonical_key(lang, requested)
        if key is None:
            raise CodedHTTPException(422, msg("voice_not_allowed", cliente), "voice_not_allowed")
        return key
    profile_voice = (await db.execute(
        select(Profile.voice_id).where(Profile.customer_id == cliente.id))).scalar_one_or_none()
    return voice_key_for(lang, profile_voice)


def spoken_text(item: NewsItem) -> str:
    """The item's own text. No greeting, no name, nothing about any listener."""
    text = f"{item.title.strip()}. {(item.short_version or item.body or '').strip()}"
    return text[:MAX_TEXT_CHARS]


# ── endpoints' logic ─────────────────────────────────────────────────────────

async def _get_row(db: AsyncSession, news_id: uuid.UUID, key: str) -> NewsItemAudio | None:
    return (await db.execute(select(NewsItemAudio).where(
        NewsItemAudio.news_item_id == news_id, NewsItemAudio.voice_key == key)
        .execution_options(populate_existing=True))).scalar_one_or_none()


async def get_status(db: AsyncSession, cliente: Cliente, item: NewsItem, key: str) -> NewsAudioStatusOut:
    """Free: reports the row, never starts anything."""
    row = await _get_row(db, item.id, storage_key(key))
    status, code, retry = _state(row, _utcnow())
    return _out(row, status, code, retry, language=cliente, voice=key, news_id=item.id)


def storage_key(voice_key: str) -> str:
    """Rows are keyed by the PROVIDER voice (its configured id, or 'default' while a key has no id yet),
    so two keys that sound identical are voiced and paid once. The API still echoes the voice KEY."""
    return provider_voice_id(voice_key) or "default"


def estimate_cost(text_: str) -> float:
    return (len(text_) / 1000) * ai_platform._ELEVENLABS_PRICE_PER_1K_CHARS


async def _lock(db: AsyncSession, key_sql: str, **params) -> None:
    await db.execute(text(f"SELECT pg_advisory_xact_lock({key_sql})"), params)


async def _blocked_reason(db: AsyncSession, cliente: Cliente, item: NewsItem, now: datetime) -> str | None:
    """Runs under the advisory locks taken by request_audio, so the counts it reads include every
    claim already made (a claim reserves its estimated cost in the ledger)."""
    age_limit = ai_config.discovery_item_max_age_hours()
    if age_limit > 0 and (now - _aware(item.published_at)).total_seconds() > age_limit * 3600:
        return "discovery_too_old"
    per_user = ai_config.discovery_max_voicings_per_user_day()
    used = (await db.execute(select(func.count()).select_from(DiscoveryVoicingLog).where(
        DiscoveryVoicingLog.customer_id == cliente.id,
        DiscoveryVoicingLog.created_at >= ai_platform._utc_day_start(now)))).scalar_one()
    if used >= per_user:
        return "discovery_rate_limited"
    try:  # kill switch + daily ceiling live in the one choke point
        await ai_platform.guard_paid_call(db, ai_platform.DISCOVERY_SENTINEL, "discovery_voicing", emit=False)
    except ai_platform.AIBlocked as exc:
        return exc.code
    inflight = (await db.execute(select(func.count()).select_from(NewsItemAudio).where(
        NewsItemAudio.status == VOICING,
        NewsItemAudio.voicing_started_at >= now - timedelta(seconds=LEASE_S)))).scalar_one()
    if inflight >= ai_config.discovery_max_inflight():
        return "discovery_busy"
    return None


async def request_audio(db: AsyncSession, cliente: Cliente, item: NewsItem, key: str) -> tuple[NewsAudioStatusOut, int]:
    """POST /news/{id}/audio. Returns (body, http_status): 200 terminal, 202 voicing."""
    now = _utcnow()
    skey = storage_key(key)

    def done(row, status, code, retry):
        return _out(row, status, code, retry, language=cliente, voice=key, news_id=item.id), \
            (202 if status == VOICING else 200)

    row = await _get_row(db, item.id, skey)
    status, code, retry = _state(row, now)
    if status in (VOICED, VOICING, FAILED):
        return done(row, status, code, retry)

    # Check + claim are one critical section: per-user lock (rate limit), then the global lock
    # (ceiling, in-flight cap), both held until the claim commits. No burst can pass the guards together.
    text_ = spoken_text(item)
    reserve = estimate_cost(text_)
    await _lock(db, "hashtext(CAST(:c AS text))", c=str(cliente.id))
    await _lock(db, "CAST(:k AS bigint)", k=GLOBAL_LOCK_KEY)
    row = await _get_row(db, item.id, skey)
    status, code, retry = _state(row, now)
    if status in (VOICED, VOICING, FAILED):
        await db.commit()
        return done(row, status, code, retry)
    reason = await _blocked_reason(db, cliente, item, now)
    if reason is not None:
        await db.commit()  # releases the locks; nothing was written
        return done(row, BLOCKED, reason, None)

    await db.execute(pg_insert(NewsItemAudio).values(
        id=uuid.uuid4(), news_item_id=item.id, voice_key=skey, language=language_for(item.language),
        status=PENDING, attempts=0, cost=0.0, created_at=now, updated_at=now,
    ).on_conflict_do_nothing(constraint="uq_news_item_audio_item_voice"))
    cutoff = now - timedelta(seconds=LEASE_S)
    reset_cutoff = now - timedelta(seconds=RESET_AFTER_S)
    claimed = (await db.execute(
        update(NewsItemAudio)
        .where(
            NewsItemAudio.news_item_id == item.id, NewsItemAudio.voice_key == skey,
            or_(NewsItemAudio.attempts < MAX_ATTEMPTS, NewsItemAudio.updated_at <= reset_cutoff),
            or_(
                NewsItemAudio.status == PENDING,
                and_(NewsItemAudio.status == FAILED, NewsItemAudio.updated_at <= now - timedelta(seconds=RETRY_BACKOFF_S)),
                and_(NewsItemAudio.status == VOICING,
                     or_(NewsItemAudio.voicing_started_at.is_(None), NewsItemAudio.voicing_started_at < cutoff)),
            ),
        )
        .values(status=VOICING, voicing_started_at=now, updated_at=now, error=None,
                attempts=case((NewsItemAudio.attempts >= MAX_ATTEMPTS, 1), else_=NewsItemAudio.attempts + 1))
        .returning(NewsItemAudio.id)
        .execution_options(synchronize_session=False)
    )).scalar_one_or_none()
    log_id = None
    if claimed is not None:
        log_id = uuid.uuid4()  # the estimated cost is RESERVED now, trued-up when the provider answers
        db.add(DiscoveryVoicingLog(id=log_id, customer_id=cliente.id, news_item_id=item.id, voice_key=skey,
                                   cost=reserve, created_at=now))
    await db.commit()
    if claimed is None:  # lost the race (or exhausted): report whatever the winner left
        row = await _get_row(db, item.id, skey)
        status, code, retry = _state(row, _utcnow())
        return done(row, status if status != NONE else VOICING, code, retry or POLL_HINT_S)

    task = asyncio.create_task(_voice(claimed, log_id, now, text_, key, reserve))
    _tasks.add(task)
    task.add_done_callback(_tasks.discard)
    row = await _get_row(db, item.id, skey)
    return done(row, VOICING, None, POLL_HINT_S)


async def drain(timeout: float | None = None) -> None:
    """Wait for in-flight background voicings (tests; graceful shutdown)."""
    if _tasks:
        await asyncio.wait(list(_tasks), timeout=timeout)


# ── the paid step ────────────────────────────────────────────────────────────

def _write_file(audio: bytes) -> str:
    """Random name, never derived from content or user data (/media is static and unauthenticated)."""
    settings.MEDIA_DIR.mkdir(parents=True, exist_ok=True)
    name = f"discovery-{uuid.uuid4().hex}.mp3"
    (settings.MEDIA_DIR / name).write_bytes(audio)
    return f"{settings.PUBLIC_BASE_URL}/media/{name}"


async def _voice(row_id, log_id, claimed_at: datetime, text_: str, key: str, reserve: float) -> None:
    token = ai_platform.discovery_own_reservation.set(reserve)
    try:
        async with session_factory() as db:
            await _voice_with(db, row_id, log_id, claimed_at, text_, key)
    except Exception:  # noqa: BLE001 — a background task must never die silently
        logger.exception("discovery voicing task crashed")
    finally:
        ai_platform.discovery_own_reservation.reset(token)


async def _finish(db: AsyncSession, row_id, claimed_at: datetime, *, cost_add: float = 0.0, **values) -> bool:
    """Final write, valid only while this task still holds the lease it claimed with (a late
    finisher whose lease was reclaimed must not overwrite the new owner's state)."""
    values["updated_at"] = _utcnow()
    if cost_add:
        values["cost"] = NewsItemAudio.cost + cost_add
    result = await db.execute(
        update(NewsItemAudio)
        .where(NewsItemAudio.id == row_id, NewsItemAudio.status == VOICING,
               NewsItemAudio.voicing_started_at == claimed_at)
        .values(**values).execution_options(synchronize_session=False))
    await db.commit()
    return result.rowcount == 1


async def _set_log_cost(db: AsyncSession, log_id, cost: float) -> None:
    await db.execute(update(DiscoveryVoicingLog).where(DiscoveryVoicingLog.id == log_id)
                     .values(cost=cost).execution_options(synchronize_session=False))


async def _voice_with(db: AsyncSession, row_id, log_id, claimed_at: datetime, text_: str, key: str) -> None:
    try:
        audio, cost, timestamps = await ai_platform.synthesize(
            db, text_, key, customer_id=ai_platform.DISCOVERY_SENTINEL, single_voice=True)
    except ai_platform.AIBlocked as exc:
        await _set_log_cost(db, log_id, 0.0)  # never reached the provider: release the reservation
        await _finish(db, row_id, claimed_at, status=PENDING, voicing_started_at=None, error=exc.code,
                      attempts=func.greatest(NewsItemAudio.attempts - 1, 0))  # and refund the attempt
        return
    except Exception as exc:  # noqa: BLE001 — provider failure
        billed = isinstance(exc, ai_platform.ProviderTransportError)  # timeout/drop: may have been charged
        estimate = estimate_cost(text_) if billed else 0.0
        await _set_log_cost(db, log_id, estimate)  # true-up the reservation
        logger.warning("discovery voicing failed: %s", exc)
        await _finish(db, row_id, claimed_at, cost_add=estimate, status=FAILED, voicing_started_at=None,
                      error="synthesis_failed")
        return
    # Paid for: book it (ledger + row) and COMMIT before anything else can go wrong.
    await _set_log_cost(db, log_id, cost)
    await db.execute(update(NewsItemAudio).where(NewsItemAudio.id == row_id)
                     .values(cost=NewsItemAudio.cost + cost).execution_options(synchronize_session=False))
    await db.commit()
    try:
        duration = capsules.real_duration_s(audio, timestamps, text_)
        url = _write_file(audio)
    except Exception as exc:  # noqa: BLE001 — persistence failure
        logger.error("discovery audio could not be stored: %s", exc)
        await _finish(db, row_id, claimed_at, status=FAILED, voicing_started_at=None, error="storage_failed")
        return
    applied = await _finish(db, row_id, claimed_at, audio_url=url, duration_s=max(1, round(duration)),
                            word_timestamps=timestamps, chars=len(text_), status=VOICED,
                            voicing_started_at=None, error=None)
    if not applied:  # lease was reclaimed by someone else: do not leave an orphan file
        try:
            capsules.media_path(url).unlink(missing_ok=True)
        except OSError:
            pass


# ── news <-> capsule link, batched ───────────────────────────────────────────

async def enrich(db: AsyncSession, cliente: Cliente, items: list[NewsItem]
                 ) -> tuple[dict[uuid.UUID, NewsAudioOut], dict[uuid.UUID, RelatedCapsuleOut]]:
    """Audio state (caller's voice, no spend) and related capsule per item id, in a constant
    number of queries (profile voice, audio rows, caller's recent blocks, cluster mates)."""
    if not items:
        return {}, {}
    now = _utcnow()
    ids = [i.id for i in items]
    profile_voice = (await db.execute(
        select(Profile.voice_id).where(Profile.customer_id == cliente.id))).scalar_one_or_none()
    key_of = {i.id: voice_key_for(i.language, profile_voice) for i in items}

    rows = (await db.execute(select(NewsItemAudio).where(
        NewsItemAudio.news_item_id.in_(ids), NewsItemAudio.voice_key.in_({storage_key(k) for k in key_of.values()})))).scalars().all()
    by_item = {(r.news_item_id, r.voice_key): r for r in rows}
    audio: dict[uuid.UUID, NewsAudioOut] = {}
    for item in items:
        row = by_item.get((item.id, storage_key(key_of[item.id])))
        status, code, retry = _state(row, now)
        if row is not None and status != NONE:
            audio[item.id] = _out(row, status, code, retry, language=cliente, voice=key_of[item.id],
                                  with_message=False)

    block_rows = (await db.execute(
        select(Block.id, Block.episode_id, Block.audio_status, Block.audio_url, Request.structured)
        .join(Episode, Episode.id == Block.episode_id)
        .join(Request, Request.id == Block.request_id)
        .where(Episode.customer_id == cliente.id, Episode.published_at.is_not(None),
               Episode.published_at >= now - RELATED_WINDOW, Block.no_news.is_(False))
        .order_by(Episode.published_at.desc(), Block.sequence)
    )).all()
    by_topic: dict[str, RelatedCapsuleOut] = {}
    for block_id, episode_id, audio_status, audio_url, structured in block_rows:
        topic_key = findings_store.normalize(request_topic(structured))
        if topic_key and topic_key not in by_topic:  # newest published episode wins
            by_topic[topic_key] = RelatedCapsuleOut(
                episode_id=str(episode_id), block_id=str(block_id),
                audio_status=audio_status or "legacy", audio_url=audio_url if audio_status == VOICED else None)

    related: dict[uuid.UUID, RelatedCapsuleOut] = {}
    unmatched = []
    for item in items:
        hit = by_topic.get(item.topic_key)
        if hit is not None:
            related[item.id] = hit
        elif item.cluster_id is not None:
            unmatched.append(item)
    if unmatched and by_topic:
        mates = (await db.execute(select(NewsItem.cluster_id, NewsItem.topic_key).where(
            NewsItem.cluster_id.in_({i.cluster_id for i in unmatched})))).all()
        topics_by_cluster: dict[uuid.UUID, list[str]] = {}
        for cluster_id, topic_key in mates:
            topics_by_cluster.setdefault(cluster_id, []).append(topic_key)
        for item in unmatched:
            hit = next((by_topic[t] for t in topics_by_cluster.get(item.cluster_id, []) if t in by_topic), None)
            if hit is not None:
                related[item.id] = hit
    return audio, related
