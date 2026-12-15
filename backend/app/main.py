from contextlib import asynccontextmanager
from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from app.core.config import settings, validar_secret_key
from app.core.errors import CodedHTTPException
from app.core.i18n import DEFAULT_LANGUAGE, language_from_accept_header, msg
from app.db.session import engine, Base, AsyncSessionLocal
from app.db.migraciones import ejecutar_migraciones
from app.services import discovery as discovery_service
# Import every model so create_all() sees them
from app.models import (
    cliente, request, profile, episode, generation_job, instrumentation, onboarding, prompt_registry,
    source_catalogue, findings_cache, news, feedback, discovery,
)  # noqa: F401
from app.services.ai_platform import (
    ModelUnavailable, BudgetExceededError, AIKillSwitchError,
    STRUCTURE_REQUEST_SYSTEM, STRUCTURE_REQUEST_VERSION,
    RESEARCH_TOPIC_SYSTEM, RESEARCH_TOPIC_VERSION,
    WRITE_BLOCK_SYSTEM, WRITE_BLOCK_VERSION,
    NEWS_WRITE_SYSTEM, NEWS_WRITE_VERSION,
)
from app.services.prompt_registry import seed_prompt_registry
from app.services.source_catalogue import seed_source_catalogue
from app.api.routes import (
    auth, requests as requests_routes, profile as profile_routes,
    onboarding as onboarding_routes, generation as generation_routes, internal as internal_routes,
    search as search_routes, account as account_routes,
    home as home_routes, instrumentation as instrumentation_routes, news as news_routes, history as history_routes,
    feedback as feedback_routes,
)
from app.services.scheduler import scheduler


@asynccontextmanager
async def lifespan(app: FastAPI):
    # First, before a single connection or request: refuse to come up on the
    # public placeholder signing key. See config.validar_secret_key.
    validar_secret_key()

    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    await ejecutar_migraciones(engine)

    # Migrate the current hardcoded ai_platform.py prompt constants into the
    # prompt registry as the initial is_active version of each — idempotent,
    # a no-op on every boot after the first. See
    # app/services/prompt_registry.seed_prompt_registry for the guarantee
    # that this never overwrites a prompt a developer has since edited.
    async with AsyncSessionLocal() as db:
        await seed_prompt_registry(db, [
            ("structure_request", STRUCTURE_REQUEST_VERSION, STRUCTURE_REQUEST_SYSTEM),
            ("research_topic", RESEARCH_TOPIC_VERSION, RESEARCH_TOPIC_SYSTEM),
            ("write_block", WRITE_BLOCK_VERSION, WRITE_BLOCK_SYSTEM),
            ("news_write", NEWS_WRITE_VERSION, NEWS_WRITE_SYSTEM),
        ], created_by="seed:ai_platform.py")

        # Episode Generator PRD §5's source catalogue (app/models/source_catalogue.py)
        # — same insert-if-missing seeding pattern as seed_prompt_registry above,
        # loaded fresh from app/data/source_catalogue_seeds.json on every boot.
        await seed_source_catalogue(db)

    scheduler.start()  # Episode Generator PRD's scheduled path — see app.services.scheduler
    try:
        yield
    finally:
        await scheduler.stop()
        await discovery_service.drain(timeout=30)  # let in-flight (already paid) discovery voicings finish


app = FastAPI(
    title="Lucaku Audio — API",
    description="A personal research service delivered in audio. Technical foundation v0.1 (System Contracts).",
    version="0.1.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(auth.router, prefix="/api")
app.include_router(requests_routes.router, prefix="/api")
app.include_router(requests_routes.episodes_router, prefix="/api")
app.include_router(profile_routes.router, prefix="/api")
app.include_router(onboarding_routes.router, prefix="/api")
app.include_router(generation_routes.router, prefix="/api")
app.include_router(internal_routes.router, prefix="/api")
app.include_router(search_routes.router, prefix="/api")
app.include_router(account_routes.router, prefix="/api")
app.include_router(home_routes.router, prefix="/api")
app.include_router(instrumentation_routes.router, prefix="/api")
app.include_router(news_routes.router, prefix="/api")
app.include_router(history_routes.router, prefix="/api")
app.include_router(feedback_routes.router, prefix="/api")


@app.exception_handler(CodedHTTPException)
async def coded_http_exception(request: Request, exc: CodedHTTPException):
    """Same body as FastAPI's default ({"detail": <string>}) plus a top-level `code`."""
    return JSONResponse(status_code=exc.status_code, content={"detail": exc.detail, "message": exc.detail, "code": exc.code})


def _request_language(request: Request) -> str:
    """The caller's language: the authenticated customer's setting when the auth
    dependency ran (request.state.language), else the Accept-Language header, else the default."""
    if request is None:
        return DEFAULT_LANGUAGE
    return (getattr(request.state, "language", None)
            or language_from_accept_header(request.headers.get("accept-language"))
            or DEFAULT_LANGUAGE)


@app.exception_handler(ModelUnavailable)
async def model_unavailable(request: Request, exc: ModelUnavailable):
    """
    Turns "the model provider is having a moment" into a 503 the app can say
    out loud, instead of a 500.

    Registered here rather than caught per-route on purpose. Every route that
    reaches the AI Platform has the same answer for this — ask again shortly —
    and a route added tomorrow gets it without remembering to. The detail of
    what actually failed is already logged by ai_platform._invoke; it is
    deliberately not in the response, because it is a provider's internal
    error string and means nothing to the person reading it.
    """
    text = msg("model_unavailable", _request_language(request))
    return JSONResponse(
        status_code=503,
        content={"detail": text, "message": text, "code": "model_unavailable"},
    )


@app.exception_handler(BudgetExceededError)
async def budget_exceeded(request: Request, exc: BudgetExceededError):
    """Daily AI spend limit reached (per-customer or global): a clean 429 with
    a short message and a stable `code`, never a 500."""
    text = msg("budget_exceeded", _request_language(request))
    return JSONResponse(
        status_code=429,
        content={"detail": text, "message": text, "code": "budget_exceeded"},
        headers={"Retry-After": "3600"},
    )


@app.exception_handler(AIKillSwitchError)
async def ai_paused(request: Request, exc: AIKillSwitchError):
    text = msg("ai_paused", _request_language(request))
    return JSONResponse(
        status_code=503,
        content={"detail": text, "message": text, "code": "ai_paused"},
    )


settings.MEDIA_DIR.mkdir(parents=True, exist_ok=True)  # StaticFiles needs the dir to exist at mount time
app.mount("/media", StaticFiles(directory=settings.MEDIA_DIR), name="media")


@app.get("/health")
async def health():
    return {"estado": "ok", "version": "0.1.0"}
