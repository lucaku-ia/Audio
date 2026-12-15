"""
Idempotent column migration — runs in the lifespan after create_all().

create_all() creates new TABLES but never alters columns on tables that
already exist (a lesson learned twice in the manufacturing project: with
Workspace.modulos_activos and with Cliente.intentos_fallidos/token_version).
This declarative list avoids having to run ALTER TABLE by hand every time
a model gains a new field.

Add a row here whenever a column is added to an existing model. Nothing
needed if the column is born on a brand-new table (create_all already
creates it).

The same gotcha applies to constraints and indexes: create_all() never adds
a UniqueConstraint (or any other index) to a table Postgres already has —
it only diffs for missing tables. INDICES_ESPERADOS below covers that case
the same way COLUMNAS_ESPERADAS does: check pg_indexes first, only issue
the CREATE if it's missing, so this is safe to rerun on every boot. Each
CREATE runs in its own SAVEPOINT (conn.begin_nested()) and is wrapped in
its own try/except — one index failing to apply (e.g. a transient lock, or
a UNIQUE index whose table still has violating rows DEDUP_ANTES_DE_INDICE
didn't anticipate) logs an error and lets the app boot without it, rather
than crashing startup and boot-looping the whole service.

A UNIQUE index backfilled onto a table that already has rows can fail if
any of those rows violate the new uniqueness — e.g. generation_jobs had no
duplicate protection at all before its index was added, so any
(customer_id, fecha, path) collision created before that shipped would
make a plain CREATE UNIQUE INDEX raise. DEDUP_ANTES_DE_INDICE runs a
dedup pass (delete all but the earliest row per key) before such an index
is attempted.

Search & AI's keyword search (app/api/routes/search.py) relies on the
plain (non-unique) GIN indexes below, which don't need deduping.
"""
import logging
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncEngine

logger = logging.getLogger(__name__)

# (table, column, SQL type + default)
COLUMNAS_ESPERADAS: list[tuple[str, str, str]] = [
    ("clientes", "intentos_fallidos", "INTEGER DEFAULT 0"),
    ("clientes", "reset_code_hash", "VARCHAR(255)"),
    ("clientes", "reset_code_expira", "TIMESTAMPTZ"),
    ("clientes", "reset_intentos", "INTEGER DEFAULT 0"),
    ("clientes", "bloqueado_hasta", "TIMESTAMPTZ"),
    ("clientes", "token_version", "INTEGER DEFAULT 0"),
    ("blocks", "word_timestamps", "JSON"),
    ("generation_jobs", "retry_count", "INTEGER DEFAULT 0"),
    # Audio capsules, Phase 1a. audio_url/duration_s/audio_status stay NULL for
    # existing rows (NULL status = legacy, counts as delivered).
    ("blocks", "audio_url", "VARCHAR(1000)"),
    ("blocks", "duration_s", "INTEGER"),
    ("blocks", "audio_status", "VARCHAR(20)"),
    ("blocks", "voice_attempts", "INTEGER DEFAULT 0"),
    ("blocks", "sequence", "INTEGER DEFAULT 0"),
    ("blocks", "voicing_started_at", "TIMESTAMPTZ"),
    ("episodes", "playlist_version", "INTEGER DEFAULT 1"),
    # Bilingual news: rows that predate the column were written in English.
    ("news_items", "language", "VARCHAR(5) NOT NULL DEFAULT 'en'"),
    ("news_runs", "language", "VARCHAR(5) NOT NULL DEFAULT 'en'"),
]

# (table, column, new varchar length): widening an existing VARCHAR. create_all()
# never alters a column that already exists, so a model that grows its length
# has to say so here or every write over the old limit fails with
# StringDataRightTruncationError. WIDENING ONLY -- the check below refuses to
# shrink a column, because that would truncate rows that are already stored.
ANCHOS_ESPERADOS: list[tuple[str, str, int]] = [
    # A news summary used to be a 70-char fragment that trailed off mid-word.
    # It is now a whole sentence (clamp_summary caps it at 110); 200 is
    # headroom so the next adjustment is a constant, not a migration.
    ("news_items", "summary", 200),
]

# (enum type name, value): a value added to an existing Postgres ENUM. Same
# gotcha as the two lists above -- create_all() never alters a type that
# already exists, so a model that gains an enum member fails on the first row
# that uses it with InvalidTextRepresentation. Adding a value is safe and
# irreversible; Postgres has no DROP VALUE, which is the other reason this is
# add-only.
VALORES_ENUM_ESPERADOS: list[tuple[str, str]] = [
    # Two-host episodes. See app/services/dialogue.py.
    ("narration_style", "dialogue"),
]

# (table, constraint name, replacement index name): the constraint is dropped
# AFTER the indexes are created, and only if the replacement index exists.
# news_runs' old unique key (topic_key, run_date, slot) is replaced by one
# that includes language.
CONSTRAINTS_A_ELIMINAR: list[tuple[str, str, str]] = [
    ("news_runs", "uq_news_runs_topic_date_slot", "uq_news_runs_topic_date_slot_lang"),
]

# (table, index name, "CREATE [UNIQUE] INDEX ... ON ..." statement, without "IF NOT EXISTS")
INDICES_ESPERADOS: list[tuple[str, str, str]] = [
    (
        "generation_jobs",
        "uq_generation_jobs_customer_fecha_path",
        "CREATE UNIQUE INDEX uq_generation_jobs_customer_fecha_path "
        "ON generation_jobs (customer_id, fecha, path)",
    ),
    # GIN indexes over the exact `to_tsvector('simple', ...)` expression the
    # search queries use in app/api/routes/search.py — the expression must
    # match verbatim for Postgres to use the index instead of a seq scan.
    (
        "news_runs",
        "uq_news_runs_topic_date_slot_lang",
        "CREATE UNIQUE INDEX uq_news_runs_topic_date_slot_lang "
        "ON news_runs (topic_key, run_date, slot, language)",
    ),
    (
        "episodes",
        "ix_episodes_headline_fts",
        "CREATE INDEX ix_episodes_headline_fts ON episodes "
        "USING GIN (to_tsvector('simple', coalesce(headline, '')))",
    ),
    (
        "blocks",
        "ix_blocks_summary_fts",
        "CREATE INDEX ix_blocks_summary_fts ON blocks "
        "USING GIN (to_tsvector('simple', coalesce(summary, '')))",
    ),
    (
        "requests",
        "ix_requests_raw_text_fts",
        "CREATE INDEX ix_requests_raw_text_fts ON requests "
        "USING GIN (to_tsvector('simple', raw_text))",
    ),
]

# Dedup statements to run before their matching index, keyed by index name —
# only needed for indexes backfilled onto a table that could already hold
# violating rows (i.e. UNIQUE indexes). Deletes every row except the
# earliest (by creado_en) per the index's key columns.
DEDUP_ANTES_DE_INDICE: dict[str, str] = {
    "uq_generation_jobs_customer_fecha_path": """
        DELETE FROM generation_jobs a USING generation_jobs b
        WHERE a.customer_id = b.customer_id
          AND a.fecha = b.fecha
          AND a.path = b.path
          AND (a.creado_en, a.id) > (b.creado_en, b.id)
    """,
}


async def _tabla_existe(conn, tabla: str) -> bool:
    result = await conn.execute(text(
        "SELECT 1 FROM information_schema.tables WHERE table_name = :tabla"
    ), {"tabla": tabla})
    return result.scalar() is not None


async def _columna_existe(conn, tabla: str, columna: str) -> bool:
    result = await conn.execute(text(
        "SELECT 1 FROM information_schema.columns "
        "WHERE table_name = :tabla AND column_name = :columna"
    ), {"tabla": tabla, "columna": columna})
    return result.scalar() is not None


async def _valor_enum_existe(conn, tipo: str, valor: str) -> bool:
    result = await conn.execute(text(
        "SELECT 1 FROM pg_enum e JOIN pg_type t ON t.oid = e.enumtypid "
        "WHERE t.typname = :tipo AND e.enumlabel = :valor"
    ), {"tipo": tipo, "valor": valor})
    return result.scalar() is not None


async def _tipo_existe(conn, tipo: str) -> bool:
    result = await conn.execute(
        text("SELECT 1 FROM pg_type WHERE typname = :tipo"), {"tipo": tipo})
    return result.scalar() is not None


async def _ancho_varchar(conn, tabla: str, columna: str) -> int | None:
    """Current character limit of a varchar column, or None if it is not a
    length-limited varchar (TEXT, or the column does not exist)."""
    result = await conn.execute(text(
        "SELECT character_maximum_length FROM information_schema.columns "
        "WHERE table_name = :tabla AND column_name = :columna"
    ), {"tabla": tabla, "columna": columna})
    return result.scalar()


async def _indice_existe(conn, tabla: str, indice: str) -> bool:
    result = await conn.execute(text(
        "SELECT 1 FROM pg_indexes WHERE tablename = :tabla AND indexname = :indice"
    ), {"tabla": tabla, "indice": indice})
    return result.scalar() is not None


async def ejecutar_migraciones(engine: AsyncEngine):
    async with engine.begin() as conn:
        for tabla, columna, tipo in COLUMNAS_ESPERADAS:
            if not await _tabla_existe(conn, tabla):
                continue  # new table — create_all() already created it with this column
            if not await _columna_existe(conn, tabla, columna):
                logger.info("Adding column %s to %s", columna, tabla)
                await conn.execute(text(f"ALTER TABLE {tabla} ADD COLUMN {columna} {tipo}"))

        for tipo, valor in VALORES_ENUM_ESPERADOS:
            if not await _tipo_existe(conn, tipo):
                continue  # new type — create_all() already created it complete
            if await _valor_enum_existe(conn, tipo, valor):
                continue
            logger.info("Adding value %r to enum %s", valor, tipo)
            # IF NOT EXISTS so a concurrent boot of a second instance cannot
            # make this raise; the check above already makes it a no-op.
            await conn.execute(text(
                f"ALTER TYPE {tipo} ADD VALUE IF NOT EXISTS '{valor}'"))

        for tabla, columna, ancho in ANCHOS_ESPERADOS:
            if not await _tabla_existe(conn, tabla):
                continue  # new table — create_all() already made the column this wide
            actual = await _ancho_varchar(conn, tabla, columna)
            if actual is None or actual >= ancho:
                continue  # already TEXT, already wide enough, or no such column
            logger.info("Widening %s.%s from varchar(%s) to varchar(%s)",
                        tabla, columna, actual, ancho)
            await conn.execute(text(
                f"ALTER TABLE {tabla} ALTER COLUMN {columna} TYPE VARCHAR({ancho})"))

        for tabla, indice, sql_create in INDICES_ESPERADOS:
            if not await _tabla_existe(conn, tabla):
                continue  # new table — create_all() already created it with this index
            if await _indice_existe(conn, tabla, indice):
                continue
            dedup_sql = DEDUP_ANTES_DE_INDICE.get(indice)
            try:
                # A SAVEPOINT (begin_nested), not the outer transaction directly — if
                # this specific index fails, only its own work rolls back; the outer
                # `async with engine.begin()` transaction (and anything COLUMNAS_ESPERADAS
                # already did in it) stays intact and still commits normally on exit.
                async with conn.begin_nested():
                    if dedup_sql:
                        result = await conn.execute(text(dedup_sql))
                        if result.rowcount:
                            logger.warning(
                                "Deleted %d duplicate row(s) from %s before adding unique index %s",
                                result.rowcount, tabla, indice,
                            )
                    logger.info("Adding index %s on %s", indice, tabla)
                    await conn.execute(text(sql_create))
            except Exception:
                # Don't let one unexpected index failure crash startup — see module
                # docstring. The app runs without this index's guarantee until the
                # next successful deploy retries it.
                logger.exception("Failed to add index %s on %s — continuing without it", indice, tabla)

        # Retire an old constraint only once its replacement index exists, so a failed
        # build above can never leave the table without uniqueness (_claim_run relies on it).
        for tabla, constraint, reemplazo in CONSTRAINTS_A_ELIMINAR:
            if await _tabla_existe(conn, tabla) and await _indice_existe(conn, tabla, reemplazo):
                await conn.execute(text(f"ALTER TABLE {tabla} DROP CONSTRAINT IF EXISTS {constraint}"))
