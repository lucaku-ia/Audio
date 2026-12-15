import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

os.environ.setdefault(
    "DATABASE_URL",
    os.environ.get("TEST_DATABASE_URL", "postgresql+asyncpg://localhost:5432/lucaku_audio_test"),
)

import pytest  # noqa: E402
import pytest_asyncio  # noqa: E402
from sqlalchemy import text  # noqa: E402
from sqlalchemy.ext.asyncio import create_async_engine, async_sessionmaker  # noqa: E402

from app.db.migraciones import ejecutar_migraciones  # noqa: E402
from app.db.session import Base, DATABASE_URL, ENGINE_CONNECT_ARGS  # noqa: E402
from app.models.source_catalogue import SourceCatalogueEntry  # noqa: E402,F401 (registers the table on Base.metadata)
# Registers the rest of System Contracts' tables on Base.metadata for the
# onboarding/generation/home test suites below (test_source_catalogue.py's
# own db_session fixture above only ever needed SourceCatalogueEntry).
from app.models.cliente import Cliente  # noqa: E402,F401
from app.models.profile import Profile  # noqa: E402,F401
from app.models.onboarding import OnboardingState  # noqa: E402,F401
from app.models.request import Request, RequestVersion  # noqa: E402,F401
from app.models.generation_job import GenerationJob, InventoryItem  # noqa: E402,F401
from app.models.episode import Episode, Block  # noqa: E402,F401
from app.models.instrumentation import Event, AICall  # noqa: E402,F401
from app.models.findings_cache import FindingsCache  # noqa: E402,F401
from app.models.news import NewsItem, NewsReadState, NewsRun  # noqa: E402,F401
from app.models.discovery import NewsItemAudio, DiscoveryVoicingLog  # noqa: E402,F401
from app.models.feedback import Feedback, FeedbackSignal, ProblemReport  # noqa: E402,F401


@pytest.fixture(autouse=True)
def _reset_global_engine_pool():
    """
    Production code reaches for AsyncSessionLocal -- the app's *global* engine
    -- in places the tests drive with their own engine: the scheduler tick, and
    episode_generator's concurrent research, which gives each topic its own
    session. That global engine pools asyncpg connections, every test runs in a
    fresh event loop, and a pooled connection is bound to the loop that opened
    it. So the second test to touch the global engine inherits a connection
    whose loop is closed, and fails with a confusing MissingGreenlet or a
    terminated connection -- while passing in isolation.

    Disposing the pool around every test keeps that class of failure out of the
    suite. Synchronous on purpose: it must run even for non-async tests, and
    dispose() on an engine with no checked-out connections needs no loop.
    """
    from app.db import session as _session
    _session.engine.sync_engine.dispose()
    yield
    _session.engine.sync_engine.dispose()


@pytest_asyncio.fixture
async def db_session():
    """
    Real local Postgres (per this repo's DATABASE_URL convention — see
    app/db/session.py), not a mock. Creates just the tables this test suite
    touches, truncates source_catalogue_entries around each test so tests
    don't see each other's rows, and disposes the engine at the end.
    """
    engine = create_async_engine(DATABASE_URL, echo=False, connect_args=ENGINE_CONNECT_ARGS)
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    # Same pass the app runs at boot. create_all() never alters a column on a
    # table the test database already has, so without this a model that widens
    # a varchar passes review and then fails on the first real write.
    await ejecutar_migraciones(engine)

    session_factory = async_sessionmaker(engine, expire_on_commit=False)
    async with session_factory() as session:
        yield session
        await session.rollback()

    async with engine.begin() as conn:
        await conn.execute(SourceCatalogueEntry.__table__.delete())
    await engine.dispose()


# Tables the onboarding/generation/home defect-fix tests exercise end to end
# (clientes -> profiles/onboarding_states/requests -> generation_jobs/episodes
# -> blocks/inventory_items, plus events). Listed with CASCADE below so
# deletion order relative to their own FKs doesn't have to be hand-maintained
# here — see COLUMNAS_ESPERADAS/INDICES_ESPERADOS in app/db/migraciones.py for
# why this codebase already treats "list of things to keep in sync by hand"
# as an established, acceptable pattern for exactly this kind of bookkeeping.
_FULL_SESSION_TABLES = (
    "ai_calls", "events", "inventory_items", "blocks", "episodes",
    "generation_jobs", "request_versions", "requests", "onboarding_states",
    "profiles", "clientes",
    # News is topic-keyed (not customer-keyed), so these survive the CASCADE
    # from clientes too, except news_read_states which FKs to both.
    "news_read_states", "news_items", "news_runs", "news_item_audio", "discovery_voicing_log",
    "feedback", "feedback_signals", "problem_reports",
    # findings_cache is keyed by topic, NOT by customer, so it survives the
    # CASCADE from clientes that clears everything else here. Left out, a
    # cached topic from one test silently satisfies the next test's lookup —
    # which is exactly the bug class these tests exist to catch.
    "findings_cache",
)


@pytest_asyncio.fixture
async def full_db_session():
    """
    Like db_session above, but for tests that exercise real route handlers
    (onboarding.confirm/get_state, generation.run, home.home) end to end
    against real Postgres — those commit inside their own transactions
    (session.rollback() in a fixture teardown only undoes uncommitted work,
    which isn't what these handlers do), so this truncates every table this
    suite writes to, via CASCADE so FK order isn't this fixture's problem,
    rather than relying on rollback for isolation between tests.
    """
    engine = create_async_engine(DATABASE_URL, echo=False, connect_args=ENGINE_CONNECT_ARGS)
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    # Same pass the app runs at boot. create_all() never alters a column on a
    # table the test database already has, so without this a model that widens
    # a varchar passes review and then fails on the first real write.
    await ejecutar_migraciones(engine)

    session_factory = async_sessionmaker(engine, expire_on_commit=False)
    async with session_factory() as session:
        yield session
        await session.rollback()

    async with engine.begin() as conn:
        await conn.execute(text(f"TRUNCATE TABLE {', '.join(_FULL_SESSION_TABLES)} RESTART IDENTITY CASCADE"))
    await engine.dispose()



@pytest.fixture(autouse=True)
def _no_capsule_backoff(monkeypatch):
    """Capsule voicing retries sleep between tries and late retries wait for a
    window after publish; neither should slow or gate the suite. Tests that
    exercise the backoff set these themselves."""
    from app.services import capsules
    monkeypatch.setattr(capsules, "VOICE_BACKOFF_S", 0.0)
    monkeypatch.setattr(capsules, "LATE_REVOICE_BACKOFF_S", 0.0)


@pytest.fixture(autouse=True)
def _spend_guard_off_by_default(request, monkeypatch):
    """
    ai_platform.guard_paid_call queries today's AICall spend. The older suites
    pass db=None (or a session with no ai_calls) to prove prompt/routing
    behaviour, so the guard is a no-op for them. Tests that exercise the guard
    itself opt in with @pytest.mark.budget_guard (tests/test_ai_budget.py).
    """
    if request.node.get_closest_marker("budget_guard"):
        return
    from app.services import ai_platform

    async def _allow(*args, **kwargs):
        return None

    monkeypatch.setattr(ai_platform, "guard_paid_call", _allow)
