import logging
import os
from pathlib import Path
from pydantic_settings import BaseSettings


# The value SECRET_KEY falls back to when nothing sets it. It is in this
# public repository, so anyone can forge a token signed with it -- see
# validar_secret_key() below, which refuses to let a deployed environment
# boot on it rather than letting it serve forgeable logins in silence.
SECRET_KEY_INSEGURA = "change_this_in_production"


class Settings(BaseSettings):
    SECRET_KEY: str = os.getenv("SECRET_KEY", SECRET_KEY_INSEGURA)
    # "Session persists across app restarts until the customer explicitly logs out" — Login PRD §4
    ACCESS_TOKEN_EXPIRE_DAYS: int = 30

    # Where the Episode Generator writes synthesized audio and where FastAPI serves
    # it from (app.main mounts this at /media). In production this is set to
    # /data/media, a Railway persistent volume attached to the Audio service —
    # survives redeploys and restarts (previously plain container disk, wiped
    # on every deploy). Locally it falls back to /tmp, which
    # is fine for dev since nobody expects local audio to persist across restarts.
    # Still single-instance, local-disk storage, not object storage — revisit with
    # S3/R2/etc. if this service ever needs to scale beyond one replica, since a
    # Railway volume is bound to a single instance.
    MEDIA_DIR: Path = Path(os.getenv("MEDIA_DIR", "/tmp/lucaku_media"))
    # Used to build the public audio_url. Falls back to the known Railway URL so
    # audio still resolves without extra config; override via env if that changes.
    PUBLIC_BASE_URL: str = os.getenv("PUBLIC_BASE_URL", "https://audio-production-2a77.up.railway.app")

    # Audio capsules: whether a failed capsule of an already-published episode
    # is voiced again later. OFF until the Phase 1b iOS client can play the
    # per-capsule audio (the shipped client only plays the concatenated file,
    # so a late capsule would be paid for and never heard).
    CAPSULE_LATE_REVOICE_ENABLED: bool = os.getenv("CAPSULE_LATE_REVOICE_ENABLED", "").strip().lower() in ("1", "true", "yes")

    # Shared-secret gate for internal-only endpoints — the founder/ops-only
    # Instrumentation dashboard (app/api/routes/instrumentation.py) and the AI
    # Platform prompt registry's GET /api/internal/prompts both use this same
    # variable. No real admin auth/roles exist yet, so this is a stand-in: a
    # single header value checked against this env var, fail CLOSED (endpoint
    # 404s/503s) if it's unset, so an internal route can never accidentally
    # ship open.
    INTERNAL_DASHBOARD_KEY: str | None = os.getenv("INTERNAL_DASHBOARD_KEY")

    # News feed slot runs (05:00 and 13:00 UTC bands). Off switch for the
    # in-process scheduler hook; the internal trigger route works regardless.
    # NEWS_SCHEDULER_ENABLED is re-read from the environment at every tick
    # (app/services/scheduler.py), so it works as a runtime kill switch.
    NEWS_MAX_TOPICS_PER_SLOT: int = int(os.getenv("NEWS_MAX_TOPICS_PER_SLOT", "60"))
    NEWS_DAILY_COST_CEILING_USD: float = float(os.getenv("NEWS_DAILY_COST_CEILING_USD", "15"))

    class Config:
        env_file = ".env"
        extra = "ignore"


settings = Settings()


# AI spend guards (see README "AI budgets and kill switch"). Deliberately plain
# functions reading os.environ on EVERY call, not Settings fields: Settings is
# built once at import, and the point of the kill switch is that flipping a
# Railway variable takes effect on the next model call without a redeploy.
DEFAULT_AI_DAILY_BUDGET_PER_CUSTOMER_USD = 1.50


def _env_float(name: str, default: float) -> float:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    try:
        value = float(raw)
    except ValueError:
        return default  # a typo in an env var must not take the guard down
    return value if value >= 0 else default


def ai_kill_switch_on() -> bool:
    """AI_GLOBAL_KILL_SWITCH: true/1/yes/on refuses every paid model call."""
    return os.getenv("AI_GLOBAL_KILL_SWITCH", "").strip().lower() in ("1", "true", "yes", "on")


def ai_daily_budget_per_customer_usd() -> float:
    """Per account, per UTC day. 0 disables the per-customer check."""
    return _env_float("AI_DAILY_BUDGET_PER_CUSTOMER_USD", DEFAULT_AI_DAILY_BUDGET_PER_CUSTOMER_USD)


def ai_daily_budget_global_usd() -> float:
    """Total across all accounts, per UTC day. 0 (default) disables it."""
    return _env_float("AI_DAILY_BUDGET_GLOBAL_USD", 0.0)


def discovery_daily_ceiling_usd() -> float:
    """Platform-wide discovery (news-item audio) spend per UTC day. 0 = nothing may be voiced."""
    return _env_float("DISCOVERY_DAILY_CEILING_USD", 10.0)


def discovery_max_voicings_per_user_day() -> int:
    """New discovery voicings one customer may trigger per UTC day (playing voiced audio is free)."""
    return int(_env_float("DISCOVERY_MAX_VOICINGS_PER_USER_DAY", 10))


def discovery_item_max_age_hours() -> float:
    """News items older than this can no longer be voiced on tap (already voiced ones still play)."""
    return _env_float("DISCOVERY_ITEM_MAX_AGE_HOURS", 48.0)


def discovery_max_inflight() -> int:
    """Most discovery voicings that may be in flight at once, platform-wide."""
    return max(1, int(_env_float("DISCOVERY_MAX_INFLIGHT", 5)))


def validar_secret_key() -> None:
    """
    Fail closed on the placeholder SECRET_KEY, loudly, at boot.

    SECRET_KEY signs every access token. On the fallback value above --
    which is committed to a public repo -- anyone can mint a token for any
    customer, and nothing about the running app looks wrong: logins
    succeed, the API answers, no error is logged. A deployment that is
    quietly forgeable is strictly worse than one that refuses to start,
    because only the second kind gets noticed.

    So a *deployed* environment raises and boot-loops. Railway marks the
    deploy failed against the /health healthcheck and keeps the previous
    version serving, which makes this safe to be strict about.

    "Deployed" is read from the platform rather than guessed:
    RAILWAY_ENVIRONMENT_NAME is injected into every Railway service, and
    APP_ENV covers anywhere else this is ever hosted. Local development and
    the test suite set neither, so they keep the convenient default and get
    a warning instead -- the one place where booting beats not booting.
    """
    if settings.SECRET_KEY != SECRET_KEY_INSEGURA:
        return

    entorno = os.getenv("RAILWAY_ENVIRONMENT_NAME") or os.getenv("APP_ENV")
    if entorno:
        raise RuntimeError(
            f"SECRET_KEY is still the placeholder {SECRET_KEY_INSEGURA!r} in "
            f"deployed environment {entorno!r}. That value is public, so every "
            "access token here would be forgeable by anyone. Set a real "
            "SECRET_KEY on the service and redeploy; refusing to start."
        )

    logging.getLogger(__name__).warning(
        "SECRET_KEY is the insecure default. Fine for local development; this "
        "would refuse to boot if RAILWAY_ENVIRONMENT_NAME or APP_ENV were set."
    )
