# Lucaku Audio

A personal research service delivered in audio: the customer says what they want to
know, Lucaku researches it, and delivers it spoken — the first time on demand, and
every day after that at the time the customer chose.

**This repo replaces Lucaku's previous focus** (a sales/purchasing/production platform
for manufacturing, now archived at `lucaku-ia/LUCAKU`, untouched). This is a new
product built from scratch.

This README is written as a handoff — read it top to bottom before making changes.

## Viewing the app on your iPhone without a Mac

No Mac and no Apple Developer Program membership needed. GitHub Actions builds an
unsigned `.ipa` on a free macOS runner; a free Windows tool called
[Sideloadly](https://sideloadly.io/) installs it on your iPhone via USB, signing it
with your own free Apple ID in the process.

1. Go to this repo on GitHub → **Actions** tab → **iOS sideload build (unsigned
   .ipa)** in the left sidebar → **Run workflow** (top right) → **Run workflow**
   again to confirm. It builds on a macOS runner — takes a few minutes.
   (`.github/workflows/ios-sideload-build.yml`, manual-only by design — macOS
   runner minutes are billed at 10x normal GitHub Actions minutes even on the
   free tier, so this doesn't run on every push.)
2. Once it finishes (green check), click into that run → under **Artifacts** at
   the bottom, download **LucakuAudio-unsigned-ipa** (a zip containing the
   `.ipa`).
3. Install [Sideloadly](https://sideloadly.io/) on Windows (also installs Apple's
   USB drivers if you don't already have iTunes/Apple Mobile Device Support).
4. Plug your iPhone into your PC via USB (trust the computer if prompted on the
   phone), open Sideloadly, drag the `.ipa` into it, enter your Apple ID (a free
   one is fine — Sideloadly doesn't need a paid Developer account) in the Apple
   ID field, and click **Start**.
5. On the iPhone: **Settings → General → VPN & Device Management** → tap your
   Apple ID under "Developer App" → **Trust**. Then open the Lucaku Audio app —
   it talks to the real production backend, so **Sign Up** creates a real
   account.

**Known limitation of the free-Apple-ID path**: apps installed this way expire
after **7 days** and need re-sideloading (re-run Sideloadly with the same `.ipa` —
no need to rebuild unless the code changed). This is an Apple platform limit, not
something fixable in this repo; it goes away once the founder enrolls in the paid
Apple Developer Program ($99/yr) and the app can be distributed via TestFlight
instead.

## TL;DR for anyone new to this repo

- **Backend**: fully built for every feature that doesn't need a new external credential. Live in production on Railway, real ElevenLabs TTS (word-level timestamps verified against a real live call, see "Episode Generator scope"), real web-grounded research (Claude's `web_search` tool). See the status table below.
- **Mobile**: a real native iOS app (SwiftUI, not a wrapper) exists. PR #27 (tab architecture fix + real Home/Search/Interests) is **merged** — #23–#26 are correctly closed without merging, superseded by it. Full detail in "Mobile app (iOS)" below.
- **Free-text AI-categorized interests: done, verified against production.** The previous session's isolated worktree (bad `ANTHROPIC_API_KEY`, never actually saw a categorization result) was abandoned rather than fixed — this was rebuilt directly against this repo's own working deployment instead, where the key already works. Backend: `RequestOut.structured` exposed, `GET /requests?kind=` filter added. iOS: a "Search for anything" field in Interests wired to `POST /requests`. Verified live: typing "Arsenal FC" categorizes to `{topic: "Arsenal FC", geography: null}`; "La Liga" to `{topic: "La Liga football", geography: "Spain"}` — exactly the two test cases the founder wanted to see. iOS changes are unverified by an actual Xcode build (no macOS access this session) — build-check before trusting in production.
- **Session-expiry gap: fixed.** An expired/invalid token used to leave every screen showing a silent "not signed in" error forever (`SessionStore.clear()` was only wired to the manual Log-out button). `APIClient` now posts a notification on any 401; `SessionStore` observes it and clears itself, so the app's existing auth-routing sends the customer back to Login automatically. Same Xcode-build caveat as above.
- **Design**: three screens (Home, Player, Search/Interests) are designed, approved, and share one consistent token system grounded in real Apple HIG/Spotify/Audible research rather than guesswork. Login has been through three rounds of direct founder feedback and the founder has said it's not the current priority — don't invest further there without checking first. Look-and-feel links are in "Design system" below.
- **What's blocking further progress that only the founder can unblock**: Google Cloud Console (OAuth client ID for Google Sign-In), and Apple Developer Program enrollment ($99/yr — needed for push notifications, real-device testing, and eventually App Store submission). Voyage AI is the decided embeddings provider (see "Suggested next steps") but the account/key still needs to be created.

## Current status (as of 2026-09-21)

Backend fully built (see table below); a real native iOS client now exists too — see
"Mobile app (iOS)" further down. Backend live in production on Railway:
`https://audio-production-2a77.up.railway.app` (`/health`, `/docs` for interactive API docs).

| Module | Status | Files | Source PRD |
|---|---|---|---|
| Login (signup/login/logout/me, JWT + revocation) | ✅ Built & deployed | `app/api/routes/auth.py`, `app/models/cliente.py` | Login PRD (Juan, Draft v2) |
| Request Management (CRUD + versioning) | ✅ Built & deployed | `app/api/routes/requests.py`, `app/models/request.py` | Request Management PRD (Andrés, Draft v1) |
| Profile (voice, narration style, delivery time, length) | ✅ Built & deployed | `app/api/routes/profile.py`, `app/models/profile.py` | Request Management / Onboarding |
| Onboarding — backend (resumable state, interests, seed-list suggestions, T-60 confirmation) | ✅ Built & deployed | `app/api/routes/onboarding.py`, `app/models/onboarding.py`, `app/data/onboarding_seeds.json` | Onboarding PRD (Andrés, Draft v4) |
| Onboarding — iOS (8-step guided flow, voice narration + dictation) | ✅ Built, compiles clean. **Not yet run on a device** | `Features/Onboarding/`, `Services/Voice/SpeechService.swift` | Onboarding PRD (Andrés, Draft v4) |
| AI Platform — `structure_request` + `research_and_write_block` (structuring, safety screen, research+writing) | ✅ Built & deployed | `app/services/ai_platform.py` | AI Platform PRD (Andrés + Juan, Draft v1) |
| AI Platform — prompt registry (DB-backed prompt versioning, fail-safe fallback, `GET /api/internal/prompts`) | ✅ Built & deployed | `app/models/prompt_registry.py`, `app/services/prompt_registry.py`, `app/api/routes/internal.py` | AI Platform PRD (Andrés + Juan, Draft v1) |
| Episode Generator — shared pipeline (load → research+write → assemble → trim → headline → voice → publish), on-demand and scheduled paths, idempotent per (customer, date, path) | ✅ Built & deployed, **with working TTS** | `app/services/episode_generator.py`, `app/api/routes/generation.py`, `app/services/scheduler.py` | Episode Generator PRD (Juan, Draft v1) |
| Event, AICall | Data model, actively written by the AI Platform and Generator; event names audited against the Instrumentation PRD's own catalogue | `app/models/instrumentation.py` | Instrumentation & Cost / AI Platform |
| Request refine() + Player rating | ✅ Built & deployed | `app/api/routes/requests.py` (`/refine`, `episodes_router`) | Request Management / Player PRD |
| Home — banner state machine (with real ETA + late-job detection) + recent episodes + shared-inventory empty-day matches | ✅ Built & deployed. Suggestions still deferred — needs the AI Platform's semantic index | `app/api/routes/home.py` | Home PRD (Andrés, Draft v1) |
| Instrumentation dashboard — cost/event/funnel endpoints, shared-secret gated | ✅ Built & deployed | `app/api/routes/instrumentation.py` | Instrumentation & Cost PRD (Andrés, Draft v1) |
| Notifications & Settings — Settings CRUD (voice/style/language/delivery time/max length, each with a "when it applies" message) + Account & data (export, cascading delete) | ✅ Built & deployed, push delivery and membership/biometrics deferred (see scope note) | `app/api/routes/profile.py` (PATCH), `app/api/routes/account.py` | Notifications & Settings PRD (Andrés, Draft v1) |
| Search & AI — history + PostgreSQL full-text keyword search (headlines/block summaries/request text) | ✅ Built & deployed. Natural-language Q&A deferred — needs the AI Platform's semantic index | `app/api/routes/search.py` | Search & AI PRD (Juan, Draft v1) |
| Player | Not started — no code anywhere yet, beyond the rating/refine backend above | — | — |

Everything above has been **tested end-to-end against the live production deployment**,
not just locally — see "Verifying a change" below for how to do the same. Most recently:
signup → create request → `POST /generation/run` against production on 2026-09-18,
confirming a real episode gets researched (live web search), written, trimmed, **voiced
via ElevenLabs**, and published — a real playable MP3, not just a script. See "Episode
Generator scope" below for exactly what's built vs. deferred.

**Durable audio storage**: `MEDIA_DIR` points at `/data/media`, a Railway persistent
volume attached to the Audio service — survives redeploys, unlike the plain container
disk it used before.

**Scheduled generation + idempotency** (merged via PR #1): a real T−60
per-customer-timezone scheduler (`app/services/scheduler.py`, in-process asyncio, no
new infra), plus a DB-level uniqueness fix so `/generation/run` can't produce two
episodes for the same customer/day. Included a critical migration-safety fix (verified
against a real local Postgres): backfilling a `UNIQUE` constraint onto a table with
pre-existing rows can crash startup if not handled carefully — it dedups first and
isolates the attempt in its own savepoint.

**Request refine() + Home + Instrumentation dashboard** (merged via PR #2),
**pending-version promotion + Search & AI + Notifications/Settings** (merged via
PR #3), the **AI Platform prompt registry** (merged via PR #4), and the
**Instrumentation event catalogue audit** (this branch, PR #5 — fixed event-naming
gaps against the Instrumentation PRD's own catalogue) are all reflected directly in
the status table above. As of this branch merging, every PR from this session's
batch of parallel work is in `main`.

PRs #1 through #4 were reviewed by a separate adversarial pass focused on security
and cross-customer data isolation before merging — findings from those reviews were
fixed in the branches themselves, not left as follow-up items, except where
explicitly noted as a documented, lower-priority gap. This branch's own contents
(the event catalogue audit) have not had that extra pass — worth one if anything
here is relied on for real cost/funnel decisions before it gets one.

**Still genuinely not started, PRD-read but no code**: the AI Platform's shared
semantic index (a design decision, not a quick patch — needs an embeddings-provider
choice), the actual mobile client, Google/Apple OAuth for Login, push notification
delivery (needs an APNs/FCM credential), and the mobile-platform decision itself
(§12 of the Umbrella PRD, still open).

## Read this before touching anything

1. **Find and read the PRD first.** Every module here was built from a PRD doc in the
   team's shared Drive folder (`Lucaku_<Module>_PRD.docx`), not improvised. Before
   extending a module or adding a new one, find its PRD and read it in full — PRDs are
   long (engineering notes at the bottom often matter more than the requirements table).
2. **Each module only implements what's buildable without epics that don't exist yet.**
   Every route/service file has a "scope note" docstring at the top explaining exactly
   what was deferred and why (usually: needs the AI Platform's shared index, or the
   Episode Generator, neither of which exists). Read that docstring before assuming
   something is missing by oversight rather than by design.
3. **All code, comments, and commits are in English.** Chat with the user can be in
   Spanish, but nothing written to this repo should be.
4. **Never run destructive git operations or push without being asked.**

## Architecture

FastAPI + SQLAlchemy 2.0 (async) + PostgreSQL — same stack as the archived
manufacturing project, reused for team familiarity. No client platform (mobile/web)
has been decided yet; several PRDs (Notifications, Login) assume a mobile app (iOS
with APNs, biometrics, `lucaku://play/{episode_id}` deep links) — that decision is
still open.

```
backend/app/
  models/       SQLAlchemy models — one file per System Contracts object
  api/routes/   FastAPI routers — one file per epic/module
  services/     Cross-cutting logic (ai_platform.py, episode_generator.py, scheduler.py, events.py)
  db/           session.py (engine + URL normalization), migraciones.py (schema migrations)
  core/         config.py (Settings), security.py (JWT/password hashing)
  data/         static config, e.g. onboarding_seeds.json
```

### Auth model

JWT with a `token_version` claim on `Cliente`. Logout increments `token_version` in the
DB, which instantly invalidates every previously issued token — no session/blocklist
table needed. `get_current_cliente` (`app/api/deps.py`) checks the claim against the DB
on every request.

### Request versioning

`raw_text` on a `Request` is sacred — the system never overwrites it silently. Every
edit creates a new `RequestVersion` row; the previous one is marked `superseded`, never
deleted (System Contracts §3).

### AI Platform scope

The AI Platform PRD describes a much bigger system (prompt registry, shared semantic
index for Home/Search, evals, multi-provider fallback, budgets). Only its **first
delivery-order item** is built: a call wrapper with cost telemetry
(`app/services/ai_platform.structure_request`), because the PRD itself says this is
what unblocks Onboarding and Request Management. It calls Claude
(`claude-opus-5` via the official `anthropic` Python SDK, `messages.parse` with a
Pydantic output schema) to both structure a raw request into
`{topic, scope, geography, depth}` and screen it for safety, and logs every call —
including rejected ones — as an `AICall` row. Building the next PRD-priority item
(the prompt registry, to unblock the Generator) is the natural next AI Platform step
when picked back up.

**Update:** the prompt registry is now built too — `app/models/prompt_registry.py`
(the `PromptVersion` table) and `app/services/prompt_registry.py`
(`get_active_prompt` / `seed_prompt_registry`). `structure_request` and
`research_and_write_block` now fetch their system prompt text and version from the
DB (the active `PromptVersion` row for their name) instead of the hardcoded
`*_SYSTEM`/`*_VERSION` module constants directly — those constants still exist and
are now the seed data (loaded into the table on first boot, in `app/main.py`'s
lifespan) and the safety fallback if a lookup ever comes up empty (missing/deactivated
row), which logs a warning and returns the hardcoded prompt rather than raising and
breaking request creation. `GET /api/internal/prompts` lists every prompt's active
version and full text, gated by `require_internal_dashboard_key`
(`app/api/deps.py`) — a shared-secret header pattern, fail-closed if
`INTERNAL_DASHBOARD_KEY` is unset, named to match the equivalent gate the
(separate, not yet merged) Instrumentation dashboard PR introduces. Still explicitly
NOT built: the shared semantic index (needs an embeddings provider decision — a new
external API credential or a local model — not made here) and evals (running a
prompt candidate against history before activating it); the registry's shape is
meant to make evals buildable later without a data-model change, but no eval-running
logic exists yet.

**Requires `ANTHROPIC_API_KEY`** to be set (Railway Variables in production, `.env`
locally) or every `POST`/`PATCH /requests` call will fail with a 500
(`anthropic.AuthenticationError`) — this bit us once already, see git history.

### Episode Generator scope

Built: **both PRD paths, sharing one pipeline** — load → research+write (per active
request, via `ai_platform.research_and_write_block`, which uses Claude's server-side
`web_search` tool) → assemble → trim to the customer's `max_length_minutes` ceiling →
headline → voice → publish.

- **On-demand**: `POST /api/generation/run` runs the pipeline synchronously, in one
  request, for the calling customer. Verified against production: an empty-news topic
  correctly returns `status: "empty"` with no episode (the PRD's "never fill" tenet); a
  genuinely current topic produces a real Episode with sourced, cited blocks.
- **Scheduled**: `app/services/scheduler.py` runs an in-process asyncio ticker (started
  from `app.main`'s lifespan, no new infra/dependency), waking up once a minute to find
  every onboarded customer with an active `Request` whose `Profile.delivery_time` is
  ~60 minutes away in their own `Profile.delivery_timezone`, and calling the same
  `run_generation(..., path=EpisodePath.scheduled)` the on-demand route uses — the PRD's
  "they share the pipeline and differ only in trigger and latency budget," confirmed by
  the fact that adding this path took zero pipeline-logic changes. See that module's
  docstring for what's simplified (closest-minute granularity; no distributed lock, so
  this would double-fire customers if this service is ever scaled past its current
  single Railway replica).
- **ETA + late-job watchdog**: every job gets a real `job.eta` on creation
  (`episode_generator._compute_eta` — on-demand: +60 min from creation; scheduled: the
  customer's actual `Profile.delivery_time`, not a relative offset). The same
  scheduler tick also runs `check_late_jobs`, which relabels (never cancels — there's
  no clean way to kill an in-flight synchronous `run_generation`) any non-terminal job
  past `eta` + the PRD's +30 min hard limit to `JobStatus.late`, with a fresh ETA and a
  `job_late` event — closing the PRD's "+30 min hard limit, stated plainly if missed"
  now that Home exists to show it.
- **Idempotent** per (customer, date, path): a second call for the same customer/day/path
  returns the existing job unchanged rather than creating a duplicate episode. Enforced
  both in-app (a SELECT before the INSERT, with the resulting race on concurrent calls
  caught and recovered rather than surfaced as a 500) and at the DB level (a
  `UniqueConstraint` on `generation_jobs`, backfilled onto the existing production table
  via `app/db/migraciones.py`'s `INDICES_ESPERADOS` list — see "The recurring migration
  gotcha" below, the same pattern applies to indexes as to columns). Since this table had
  zero duplicate protection before this shipped, the backfill migration also dedups any
  pre-existing (customer_id, fecha, path) collisions before adding the index, and the
  index attempt is isolated in its own savepoint so a problem there logs an error and
  boots without the index rather than crashing the app.

Voicing (TTS) is wired via ElevenLabs (`ai_platform.synthesize`) — **requires
`ELEVENLABS_API_KEY`** (Railway Variables / `.env`, see `.env.example`; the key needs
**Text to Speech** and **Voices: Read** access — the latter is used by
`_default_voice_id()` to pick a voice the account can actually use via the API, since
a hardcoded well-known voice ID can 402 on accounts without a paid plan or that voice
in their library). Without a key, `ai_platform.elevenlabs_configured()` is false and
the job degrades gracefully: the episode still publishes with its full script,
`audio_url` stays null, and the job parks at `status: "voicing"` instead of `"ready"`.
A TTS call that fails once the key *is* set is also non-fatal — the text episode still
publishes; check `job.stages` for a `{"stage": "voicing", "error": ...}` entry.
**Verified working end-to-end against production on 2026-09-18**: real ElevenLabs
audio, valid MP3, playable.

Audio is written to `settings.MEDIA_DIR` and served at `/media/{episode_id}.mp3`. In
production this is `/data/media`, a **Railway persistent volume** attached to the
Audio service (added 2026-09-18) — survives redeploys and restarts, unlike the plain
container disk it used before. Still single-instance storage, not object storage;
revisit with S3/R2/etc. only if this service ever needs more than one replica.

**Cost per stage**: `job.stages` entries (research/assemble/voicing) and their matching
`stage_completed` events now carry real `cost`, not just latency — summed from the
actual `AICall` rows each stage incurred (`ai_platform._log_call` returns the cost it
just logged; `research_and_write_block`/`synthesize` pass it back up, accumulated
across every call in a stage's loop). Surfaced in the Instrumentation dashboard's
`/generation-funnel` as `cost_by_stage`. No `ai_platform` function's public *business*
parameters changed — only what they return — so this didn't need the signature
changes an earlier pass judged out of scope.

**Shared inventory**: samples for common interest clusters now exist, generated by the
same pipeline with one persistent synthetic `Cliente` per tag
(`shared-inventory+{tag}@system.lucaku.internal`) — see
`app/data/shared_inventory_seeds.json` for the seed content, which is a **real,
usable placeholder**, not the team-curated set the PRD describes (no team was
available to curate real content in this session — that's still an open task).
Triggered manually via `POST /internal/generate-shared-inventory` (same gate as the
other internal-only endpoints). Home's empty-day state now returns up to 3 matching
shared episodes with an honest `reason` ("Because you follow {tag}"); customers with
no matching interest correctly get nothing, never a guess. Synthetic customers are
excluded from the Instrumentation dashboard's `by_customer` cost breakdown (their
spend still counts in `total_cost`) and from every other customer-facing list, by
construction. Onboarding's own day-zero sample wiring is a smaller follow-up, not
done in this pass — the same query Home uses is ready to be reused there.

Deferred, and why (see the relevant module's own docstring for detail):
- ~~Real per-block timestamp alignment~~ — **done, verified 2026-09-19.** The
  `/with-timestamps` endpoint variant is wired (`ai_platform.synthesize`,
  `with_timestamps=True` by default) and a real production run returned real
  word-level spans (`{"word": "El", "start_s": 0.0, "end_s": 0.151}`, ...) on
  `GET /generation/episodes/latest`'s `blocks[].word_timestamps` — not just
  code that looked right, an actual ElevenLabs response round-tripped correctly.
- **Real novelty judgment** ("new since we last told this customer") — needs the AI
  Platform's shared semantic index, which doesn't exist; today it only judges "new
  today" in isolation, so a slow-moving topic can repeat itself day to day.
- **Distributed locking for the scheduler** — fine at 1 replica (current), would
  double-fire customers at 2+; see `app/services/scheduler.py`'s docstring.
- **Real, team-curated shared-inventory content** — the pipeline and seed-list
  infrastructure exist; the actual content is still a placeholder (see above).

### Home in one call, and episode history

`GET /api/home` is purely additive for the iOS Home: besides `banner`, `recent`,
`shared_inventory` and `explore` it now also returns
`next_delivery` (`{at, local_time, timezone, is_today}`: next episode time from
the profile's `delivery_time` + `delivery_timezone`, `at` is an aware UTC ISO
datetime, null until a delivery time is set), `followed_topics`
(`[{id, topic, category, icon}]`: the active standing requests; `icon` is the
inferred category or `"topic"`) and `news` (page 1 of `GET /news`, same shape
and ordering, scope followed with a fallback to all when nothing matches; the
day grouping uses the profile's timezone). The query count is constant (guarded
by a test).

`GET /api/episodes?before=&q=&limit=20` lists the caller's own published
episodes, newest first, with keyset pagination (`next_cursor`; `before` takes
that cursor, a `YYYY-MM-DD` date or an ISO datetime). `q` is a case-insensitive
search over the headline and block summaries. Items:
`{id, date, headline, duration_s, style, state, blocks_count, published_at}`.
The detail endpoint already exists: `GET /api/generation/episodes/{id}`.

### Notifications & Settings scope

Built: `PATCH /api/profile` (Settings CRUD — partial updates to voice_id,
narration_style, language, delivery_time/delivery_timezone,
max_length_minutes, each returning a message stating when the change
applies, per the PRD tenet "every change says when it applies... never
silence"); `GET /api/account/export` (JSON of the customer's Requests with
version history and Episodes with Blocks); `DELETE /api/account`
(cascading deletion across Profile/OnboardingState/Request/RequestVersion/
Episode/Block/GenerationJob, with Events anonymized rather than deleted).
See the module docstrings in `app/api/routes/profile.py` and
`app/api/routes/account.py` for the exact deletion order and reasoning.

Deferred, and why:
- **Push notification delivery** (APNs/FCM) — needs an Apple/Google push
  provider credential that doesn't exist in this repo and isn't something
  that can be set up without those consoles, same pattern as Google/Apple
  OAuth below. The PRD's notification-permission-state flag is also
  deliberately NOT persisted server-side — the PRD itself says permission
  state should be read from the OS on open and never cached as truth.
- **Biometric toggle** — per-device Face ID/fingerprint state; this is a
  client/OS keychain concern, not a server-side preference. Nothing to
  build on the backend.
- **Membership row** — PRD says "visible, disabled, labelled Coming soon,"
  a pure client-side stub with no pricing/CTA. Nothing to build.
- **Confirmation email** on account deletion — needs an email-sending
  provider/credential that isn't configured (no SMTP/SES/Postmark
  settings exist anywhere in this repo). The deletion and cascade
  themselves are fully built; only the email notice is deferred.
- **Scheduler integration for delivery-time changes** — the PRD calls for
  "reschedules generation to T-60," but there's no scheduler in this repo
  yet (`app/services/scheduler.py` doesn't exist here; it's being built in
  a separate, not-yet-merged branch). That other design reads
  `Profile.delivery_time` fresh every tick rather than holding a schedule
  to invalidate, so writing the new time to the DB (already done) is the
  entire integration — there's nothing else to build against
  infrastructure this branch can't see.
- Verified locally against a real Postgres instance: seeded a full
  customer (Cliente, Profile, OnboardingState, Request, RequestVersion,
  Episode, Block, GenerationJob, Event) and ran the deletion logic for
  real — every table was cleaned up in the right order with no foreign-key
  violation, and the Event row ended up anonymized (`customer_id = NULL`)
  rather than removed.

### Onboarding (iOS)

Built 2026-09-21: the guided onboarding flow the app never had — signup used to
drop straight into the tab bar (no onboarding at all), which is what read as
"just a plain screen of text" to the founder. Now `ContentView` routes a
signed-in customer with `onboardingComplete == false` into `OnboardingView`
instead — matching the routing rule `TokenResponse`/`MeResponse` already carry.
A session restored from the Keychain (which only has the bearer token) confirms
the flag once via `GET /auth/me` (`SessionStore.refreshOnboardingStatus`) before
routing.

`OnboardingViewModel` is an 8-step state machine — consent (local-only, no
backend equivalent, gates `POST /onboarding/consent` per the PRD's Ley 1581 de
2012 requirement), interests, requests, delivery, sound, confirm, notifications,
tour — resumable against the real backend: `GET /onboarding/state` on launch
picks up wherever the customer left off, exactly like the PRD asks. One
asymmetry worth knowing: `delivery` and `sound` are two separate UI steps (per
the PRD's own two customer stories) but both write through the same
`PUT /api/profile` (`ProfileSetupBody` — a full write, not `SettingsBody`'s
partial PATCH), so each step's save resends every profile field the view model
is currently holding, not just its own — otherwise a later step's save would
silently blank out an earlier one's answer. Requests is the one non-skippable
step (≥1 standing request required, per the PRD's own tenet 3), backed by the
already-built `GET /onboarding/suggestions` per selected interest, plus a
free-text field for anything not on the list.

**Voice**, per the founder's explicit ask ("puedes poner voz... si uno no sabe
temas"): `Services/Voice/SpeechService.swift` wraps on-device
`AVSpeechSynthesizer` (every step's prompt has a speaker button that reads it
aloud) and `SFSpeechRecognizer` + `AVAudioEngine` (the free-text request field
has a mic button that dictates instead of typing). This is UI narration/
dictation only — not the Generator's ElevenLabs voice, which is what the
customer's actual daily episode sounds like. Requires
`NSMicrophoneUsageDescription` / `NSSpeechRecognitionUsageDescription` in
Info.plist (added alongside).

One real build error, found and fixed via the GitHub Actions sideload workflow
(see "Verifying a change" below) rather than a local Xcode build: `ContentView`'s
routing was written as `switch session.onboardingComplete { case true: ... case
false: ... case nil: ... }` — Swift's exhaustiveness checker doesn't accept bare
`true`/`false`/`nil` patterns as provably covering `Bool?`, even though they do
in practice. Rewritten as `if`/`else if`/`else`.

`SpeechService`'s `recognitionTask` completion handler updates `@Published`
state from inside a `Task { @MainActor in ... }` — written correctly the first
time by applying the lesson from an earlier build error in
`AudioPlayerService.swift`'s KVO observers (Swift 6's "reference to captured
var 'self' in concurrently-executing code"): `[weak self]` is captured fresh on
the inner `Task` itself, not carried in from an outer closure.

**Not yet done**: UI localization (every string is hardcoded English for a
Spanish-speaking customer base — see item 7c in "Suggested next steps"), and
this has never been run on a real device — the mic/speech pieces specifically
can't be verified any other way (Simulator has no real microphone input).

### The recurring migration gotcha

SQLAlchemy's `create_all()` (run on every startup, see `app/main.py` lifespan) only
creates **missing tables** — it never alters columns (or adds constraints/indexes) on
tables that already exist. This has caused a production crash twice already (once in
the manufacturing project, once here with `Cliente.intentos_fallidos`). The fix in
place: `app/db/migraciones.py` has a declarative `COLUMNAS_ESPERADAS` list of
`(table, column, sql_type)` applied as idempotent `ALTER TABLE` statements, and an
`INDICES_ESPERADAS` list of `(table, index_name, CREATE INDEX statement)` applied the
same idempotent, check-then-create way, and an `ANCHOS_ESPERADOS` list of
`(table, column, new_length)` for **widening** an existing `VARCHAR`, and a
`VALORES_ESPERADOS`-style `VALORES_ENUM_ESPERADOS` list of `(enum type, value)`
for adding a value to an existing Postgres `ENUM`. All four run after
`create_all()`.

**Any time you add a column to an existing model, add a row to `COLUMNAS_ESPERADAS`;
any time you add a constraint or index to an existing table, add a row to
`INDICES_ESPERADAS`; any time you raise a `String(n)` on an existing model, add a row
to `ANCHOS_ESPERADOS`; any time you add a member to an enum on an existing model,
add a row to `VALORES_ENUM_ESPERADOS`,** in the same commit — or the next deploy will crash (missing
column), silently not enforce what you added (missing index/constraint), or fail on
the first oversized write with `StringDataRightTruncationError` (unwidened varchar),
or fail on the first row using the new member with `InvalidTextRepresentation`
(unextended enum). Enum values are add-only: Postgres has no `DROP VALUE`.
Brand-new tables don't need an entry in any list — `create_all()` already creates them
complete. `ANCHOS_ESPERADOS` only ever widens: it skips a column that is already at
least that wide, because shrinking would truncate rows already stored.

The test fixtures (`tests/conftest.py`) run `ejecutar_migraciones` after `create_all`
for the same reason — the local test database persists between runs, so without it a
model change passes the suite and fails on the first real write.

## Running locally

```bash
cd backend
python -m venv venv
venv\Scripts\activate
pip install -r requirements.txt

copy .env.example .env
# fill in DATABASE_URL (a local Postgres), SECRET_KEY, and ANTHROPIC_API_KEY

uvicorn app.main:app --reload --port 8000
```

Interactive API docs at `http://localhost:8000/docs` once running.

## Email, and password reset (2026-12-15)

Until this, the product had no email of any kind and no way to recover an
account. Anyone who forgot their password was locked out permanently.

Worse, the app lied about it. `LoginView`'s "Forgot password?" button set
`notice = "Reset link sent to \(email)"` and called nothing at all -- no
request, no email, no endpoint, nothing anywhere in the backend. Every person
who tapped it was told their reset was on the way and then waited for an email
that was never going to exist.

### A code, not a link

The reset sends a **six-digit code typed back into the app**, not a link. A
link needs a web page to land on and there is no web frontend; universal links
into the app would be nicer and need an Apple Developer Program membership and
an associated domain, neither of which exists yet.

### Provider

Resend, chosen for an HTTP API needing no SDK (httpx was already a dependency)
and a free tier that covers this stage. `app/services/email.py` is the whole
integration: two messages, no templating engine, no queue.

**Unconfigured is a supported state.** With no `RESEND_API_KEY`, `send()` logs
what it would have sent and reports failure; every caller treats that as
non-fatal, so a provider outage can never cost somebody their signup. This is
the state in production right now.

**To actually deliver mail, two things are still needed, both human:** a Resend
account with `lucaku.com` verified (DNS records), and `RESEND_API_KEY` plus
`EMAIL_FROM` set on the Audio service. Until the domain is verified the default
sender is `onboarding@resend.dev`, which Resend only delivers to the account
owner's own address -- enough to test the flow, not enough to serve customers.

### Security properties, and why each one is there

- **The request endpoint never reveals whether an address has an account.**
  Identical response for a real account, an unknown address, and a
  Google/Apple account with no password. Otherwise the login form doubles as a
  way to ask "does this person use Lucaku?". The cost is that a typo'd address
  looks like success, which is why the copy says "If that email has an
  account". (Signup *does* leak existence, deliberately, per the Login PRD --
  that is a different trade and does not license leaking it here.)
- **The code is stored hashed**, with the same function as passwords. A
  database leak must not hand over live reset codes for every account.
- **Guesses are capped at 5, then the code is burned.** Six digits is a million
  combinations, so a 15-minute expiry alone is not a defence.
- **Resetting bumps `token_version`, signing out every existing session.** The
  reason this matters beyond tidiness: someone resetting may be doing it
  *because* another party has their old password, and access tokens last 30
  days -- so a surviving session would outlive the lock change by a month.
- **A reset also clears a login lockout**, so somebody locked out guessing
  their own forgotten password is not still locked out after proving they own
  the mailbox.
- **A social account cannot be converted into a password account** by this
  route, which would otherwise bypass the provider entirely.
- Requesting a new code invalidates the previous one; a used code cannot be
  reused. Both asserted.

`tests/test_password_reset.py` covers all of the above (11 tests). The flow was
additionally smoke-tested over real HTTP against a local server -- the direct
handler calls in the tests bypass FastAPI's request validation, so the 422s on
a five-digit code and a short password are only proven that way. Full round
trip verified: old password works, reset with the emailed code, old password
now 401, new password 200, code reuse 400.

### A finding from that smoke test: INFO logs go nowhere

The "email is not configured" diagnostic was originally `logger.info` and never
appeared. **This app configures no logging at all** -- no `basicConfig`, no
`dictConfig`, nothing -- so the root logger sits at WARNING and *every*
`logger.info` in the entire codebase is discarded. That is why production logs
have only ever shown errors.

That one line is now `logger.warning`, since in a deployed environment it means
password resets are silently not working. The broader gap is untouched and
worth a deliberate pass: there is useful INFO-level instrumentation throughout
the services layer that nobody has ever been able to read.

## Infrastructure assessment and hardening (2026-12-15)

A full review of what production actually is, prompted by the founder asking
whether the setup is any good and whether it can carry thousands of customers.
Short answer recorded here: the application architecture is better than the
infrastructure around it, the shape is the scaling constraint rather than the
machine, and one gap was serious enough to fix the same day.

### What production is

One Railway container in `iad` (1 replica, 24 vCPU / 24 GB limits, using
~0.17 GB and almost no CPU), auto-deploying from `main`. Postgres 18 as a
separate service (13.7 MB, 57 customers, 100% cache hit, 3 of 500 connections).
Audio on a 50 GB volume at `/data/media`, 0.82 GB used, served by
`StaticFiles` straight off the app container.

### Fixed here

**Backups did not exist.** Neither volume had a schedule and PITR was off, so
losing the database volume meant losing every account, topic and episode
permanently, with no copy anywhere. Now: DAILY + WEEKLY on both volumes, and
point-in-time recovery on Postgres (continuous WAL archiving to a bucket, so
recovery is to the second rather than to last night). Backups are billed as
incremental storage and do *not* consume the 50 GB the volume has for data.

**The healthcheck is deliberately still NOT configured, and that is the
correction to an outage this caused.** `/health` exists and answers 200, and
Railway is not told to poll it. Configuring it looked like free safety and was
not: it took production down for six minutes on 2026-12-15 (16:51-16:57 UTC).

The reasoning that was wrong, recorded because it is seductive: "Railway polls
/health, and if the new deploy does not answer, the previous version keeps
serving." That is true for a stateless service. **It is false for a service with
a volume.** The audio volume at `/data/media` can be mounted by exactly one
container, so Railway must stop the old container before the new one can start.
There is no old container left to fall back to. A failing healthcheck therefore
does not protect the deploy -- it converts a deploy that would have worked into
an outage, which is precisely what happened: the new container logged
`Application startup complete` and `Uvicorn running on http://0.0.0.0:8000`,
then all six healthcheck probes reported "service unavailable", the deploy was
marked FAILED, and the service served 502 until the healthcheck was removed and
the same commit redeployed.

Why the probes failed was never established. Railway's docs name the healthcheck
hostname as a known cause of exactly that error string, but the app runs no
TrustedHostMiddleware, so that was not confirmed. It is unresolved, and it must
be reproduced somewhere other than production before this is attempted again.

What would make it safe: `overlapSeconds` so the old container outlives the
probe, or a second (volume-free) replica, or simply not using a healthcheck on
a volume-backed single-replica service -- which is the state today. Note also
that `restartPolicyType: ON_FAILURE` with 10 retries, set in the same pass, is
still in place and is unrelated to this: it restarts a crashed container and
cannot cause an outage.

The one real benefit claimed for the healthcheck -- that it would catch a
SECRET_KEY boot-loop and keep the previous version serving -- is therefore also
false here, for the same reason. On this service a fail-closed boot error means
downtime, not a safe rollback. That is still the right trade (downtime is loud,
forgeable tokens are silent), but it should be understood as the actual
behaviour.

**`SECRET_KEY` failed open.** It fell back to `"change_this_in_production"` --
a value in this public repo -- so a deployed environment missing the variable
would boot successfully and issue forgeable tokens, silently.
`config.validar_secret_key()` now raises at startup when the placeholder is in
use and `RAILWAY_ENVIRONMENT_NAME` or `APP_ENV` is set; local and test keep the
default with a warning. This pairs with the healthcheck above: the boot-loop is
caught, the deploy is marked failed, and the previous version keeps serving.

**CI does not gate anything -- NOT yet fixed, needs a human.** `backend-tests.yml`
runs but `main` has no branch protection and Railway's `checkSuites` is off, so
a red build ships. Making the check required first requires deleting the
workflow's `paths: backend/**` filter, because a required check that never
reports blocks a pull request forever -- which is exactly what that filter does
to an iOS-only or docs-only change. The suite is ~20s, so running it on
everything costs far less than that class of bug.

That edit is blocked for Claude: the GitHub token here has `repo` but not
`workflow` scope, so pushes touching `.github/workflows/**` are rejected
outright. Someone with workflow scope must delete the two `paths:` blocks, and
branch protection requiring the `pytest` check goes on immediately after.

### Research now runs concurrently

Research is the long pole: one web-search model call per topic, previously
strictly sequential, so sixteen topics meant sixteen round trips end to end.
`RESEARCH_CONCURRENCY` (default 4) now bounds an `asyncio.gather` over them.

Two things made this more than a one-line change, both of which would have been
silent corruption rather than a crash:

- **Each task needs its own session.** An `AsyncSession` is not safe for
  concurrent use and `research_topic` does real DB work (prompt lookup,
  findings-cache read/write, AI-call logging, events). Tasks take their own
  from `AsyncSessionLocal`; per-request values are read into plain locals in a
  sequential pass first, so no lazy load can fire on the shared session from
  inside a coroutine. `_promote_pending_version` stays sequential too.
- **Each task must commit.** `findings_store` and `events` only ever flush --
  committing is the caller's job, and with the shared `db` it happened later in
  `run_generation`. Closing an own-session without committing would have rolled
  back every findings-cache write, quietly removing the one mechanism that
  stops research cost scaling linearly with customers. Committing per topic
  also makes paid research durable when a later stage fails, which is correct:
  the money is already spent.

`tests/test_research_concurrency.py` asserts peak simultaneous calls reach the
limit (counted, not timed), that out-of-order completion still lands each
topic's findings in its own slot, and that one failed topic still fails the
episode.

### Known and deliberately not fixed yet

- **No job queue.** Generation runs inline; the route's own comment says it
  should be queued. At ~10 min per episode, one container does ~6 per hour
  against a 60-minute scheduler lead, so the ceiling is single-digit customers
  per delivery slot.
- **A second replica would double-send.** The scheduler has no distributed
  lock (its module docstring says so), which is why scaling out needs the queue
  first.
- **Audio is local-disk and uncapped.** No object storage, no CDN, no retention
  policy; ~16 MB per episode against 50 GB.
- **Media URLs are unauthenticated capability URLs.** `/media/{uuid}.mp3` with
  a random UUIDv4 -- unguessable, never expiring, no auth. Verified: no
  directory listing, and the API itself correctly 401s anonymously.
- **Migrations are additive-only.** `migraciones.py` handles ADD COLUMN, widen
  varchar, add enum value and CREATE INDEX, with no version tracking and no
  down path. See "The recurring migration gotcha" above.
- **No query-level visibility.** `pg_stat_statements` is not installed and
  tracing is off. 13 unused indexes (417 KB), including never-touched FTS ones.
- **CORS is `allow_origins=["*"]`.** Harmless for a native iOS client; must be
  narrowed before any web frontend exists.

### Still nothing can generate

Separately from all of the above: the Anthropic account is out of credits as of
2026-12-15, so every model call returns `400 credit balance is too low`. The
scheduler fires correctly and the failure is now logged properly -- see PR #90
-- but no episode can be produced until the account is topped up.

## Deployment

Railway (backend service + a Postgres service), auto-deploys on push to `main`.

- The root-level `Dockerfile` is required — Railway looks for it at the repo root
  regardless of what `railway.json`'s `dockerfile` path says. Build context is the repo
  root, so `Dockerfile` does `COPY backend/ .`.
- `DATABASE_URL` gets normalized from Railway's plain `postgresql://` to
  `postgresql+asyncpg://` at startup (`_normalizar_database_url` in `app/db/session.py`)
  — without this, SQLAlchemy defaults to the sync `psycopg2` driver, which isn't
  installed, and startup crashes with `ModuleNotFoundError`.
- Railway service Variables needed in production: `DATABASE_URL` (usually
  `${{Postgres.DATABASE_URL}}`), `SECRET_KEY` (long random string — never reuse the
  placeholder in `.env.example`), `ANTHROPIC_API_KEY`. `ELEVENLABS_API_KEY` is optional
  — without it the Generator still runs, just without audio (see "Episode Generator
  scope" above); it needs **Text to Speech** and **Voices: Read** access when
  restricted. `MEDIA_DIR=/data/media` is set to match the `audio-media` persistent
  volume attached to this service — don't remove either without the other, or audio
  writes fall back to ephemeral disk again.

### Verifying a change

There's no test suite yet — every module so far has been verified by deploying and
exercising the real endpoints with `curl` against the live Railway URL (signup a fresh
test user, drive it through the flow, check the responses match the PRD's acceptance
criteria). Do the same for new work: deploy, then curl it for real rather than trusting
that it compiles. Watch Railway's deploy logs (Deployments tab → the active deployment →
View Logs, or export as JSON) for the actual traceback if something 500s — that's been
the fastest way to find the real cause every time so far (an invalid API key, a missing
migration column, a wrong Docker path) rather than guessing.

## PRD status

All PRDs live as `Lucaku_<Module>_PRD.docx` in the team's shared Drive folder. Read in
full so far:

- **Login PRD** (Juan, Draft v2, proposed by Andrés) — mandatory login, 3 methods
  (Google/Apple/email — only email+password is built; Google/Apple need OAuth
  credentials from their consoles, same pattern as Gmail in the manufacturing project),
  per-device biometrics, routing via `onboarding_complete`.
- **Request Management PRD** (Andrés, Draft v1) — standing/one-off requests, raw_text
  versioning, pause/resume/archive. `refine()` and `adopt()` are explicitly NOT built —
  they depend on the Player, which doesn't exist.
- **Onboarding PRD** (Andrés, Draft v4) — interest picker → shape into requests →
  delivery time/length → voice/style → confirm → notifications → tour. The AI-dependent
  parts (`structure_request`'s one-line preview, day-zero sample matching to shared
  inventory) are deferred; see the scope note at the top of `onboarding.py`.
- **AI Platform PRD** (Andrés + Juan, Draft v1) — see "AI Platform scope" above.
- **Home PRD** (Andrés, Draft v1) — status banner, last 3 episodes, explainable
  suggestions, empty-day state, re-entry. Not started.
- **Player PRD** (Juan, Draft v1) — persistent bar + full player, block/request
  navigation, refinement, offline mode, OS media session. Not started.
- **Episode Generator PRD** (Juan, Draft v1) — two paths sharing one pipeline, T−60
  freshness, never-fill, trim-to-ceiling, shared inventory, cost per stage. Both paths
  built, idempotent, voiced; see "Episode Generator scope" above for exactly what's
  still deferred (shared inventory, real novelty judgment, the +30 min late-job surface).

- **Notifications & Settings PRD** (Andrés, Draft v1) — one push a day tied to
  the episode, and a single settings screen for every "changeable later"
  decision from other PRDs, plus account export/delete. Settings CRUD and
  Account & data are built; push delivery, biometrics, and the membership
  stub are deferred — see "Notifications & Settings scope" above.

Not yet read in this pass: Search & AI, Instrumentation dashboard PRDs — find
and read them before starting that module.

## Mobile app (iOS)

**Platform decision made**: native iOS first (SwiftUI, not a hybrid/wrapper —
Android is planned later, not started). Lives at `ios/LucakuAudio/` in this repo, a
real Xcode project (not a stub) that builds clean (`xcodebuild ... build` →
`BUILD SUCCEEDED`) and has been run live in the iOS Simulator against the real
production backend (real signup, real login, Home rendering real API data).

**Screens built and merged to `main`** (PR #13, consolidating what were separately
PR #9/#10/#11): Home, Player, Settings. **Audio engine merged** (PR #18, superseding
an earlier #17 that hit a real pbxproj merge conflict against #13 — rebuilt cleanly
on top of current `main` rather than force-merged). **Audio engine + real transcript
timestamps wired into the real Player screen, merged** (PR #22, consolidating #20 and
#21 — this also carried forward #15's backend work since #21 had branched off #15;
see "PR #15's real fate" below). **Tab architecture fixed + Home/Search/Interests
wired for real — built, live-verified, currently an open PR awaiting merge** (PR #27;
see "The overnight architecture fix" below). **Screens built, PR open, explicitly
deprioritized by the founder for now**: Login/Sign Up (PR #12, on its third pass —
see "Design system" below).

### The overnight architecture fix (PR #27)

A real, founder-caught bug: the app's tab bar had drifted from the approved design
(Home / Search / Interests / Settings, with the Player as a persistent overlay that
is never its own tab) into leftover scaffold structure (Home / Library / Player /
Settings) that nobody had gone back and corrected. This wasn't cosmetic — it caused
a real, user-visible bug where Home's mini-player showed a static "Playing" label
while the separate Player tab correctly showed "Paused," because the two screens
were reading from two disconnected pieces of state.

Four branches were opened to fix pieces of this (#23 tab architecture, #24 Interests
screen, #25 real Home blocks, #26 Search screen) and all four overlapped on the same
files (`ContentView.swift`, `HomeView.swift`, `project.pbxproj`). Rather than merge
them sequentially and fight conflicts each time, they were hand-consolidated into one
integration branch, **PR #27**, which:
- Rebuilds `ContentView.swift` to the real Home/Search/Interests/Settings tab bar.
- Makes `PlayerViewModel` a single `@StateObject` at the app root, injected via
  `.environmentObject()` — one source of truth for play/pause state instead of two.
  Deleted `Features/Home/MiniPlayerBar.swift` entirely (the old, second source).
- Wires real per-block Home data (from #14's API) into `HomeView` — live-verified: 3
  real generated topics rendered as 3 real rows, live highlight tracking through
  blocks 1→2→3 as playback advanced, tap-to-open working.
- Adds a real Search screen (episode history + keyword search via `/search`, "add as
  new interest" via `POST /requests`) and a real Interests screen (onboarding-catalogue
  add/remove; cadence/pause correctly left as disabled stubs since no backend field
  exists for them yet).
- Restores "generate episode now" — which lived on the old, now-removed Library tab —
  into Home's empty-day state instead of silently dropping it, reusing the same
  unchanged `POST /api/generation/run` call.

**Live-verified end-to-end tonight**: fresh login, added a real standing request,
tapped "Generate today's episode now," confirmed via a direct API call that the
backend genuinely ran generation (that particular topic honestly came back
`no_news` for the night — matches the PRD's "never fill" tenet, not a bug). Search
and Interests both loaded cleanly with real data, no crashes.

A separate, adversarial code review (not the live walkthrough above) then found and
fixed one real bug before this was called done: `LibraryViewModel.runGeneration()`
had no re-entrancy guard, so a fast double-tap on "generate now" could fire two
concurrent `POST /api/generation/run` calls. The backend's own idempotency prevented
actual data corruption, but the "losing" request returning early could flip the UI to
a misleading "finished" state while generation was still actually running. Fixed with
a synchronous guard-and-set check before the first `await`, verified with a clean
rebuild, pushed directly to #27.

That same review found, confirmed, and **deliberately did not fix** (correctly
scoped as a separate, pre-existing issue) a real gap worth prioritizing soon: a
stale/expired auth token doesn't route the user back to the Login screen — every
screen just shows a generic "not signed in" error forever. `SessionStore.clear()` is
only ever wired to the manual Settings "Log out" button, never to an actual 401
response anywhere else in the app. A real customer will eventually hit token expiry
and get stuck on this.

Two more things flagged but not fixed, both low-urgency: pausing playback mid-block
makes Home's "currently playing" row highlight disappear entirely (cosmetic, not a
data bug); and `Features/Home/PlayerListView.swift` (the old Player-tab-specific
screen) is now dead code since the Player tab no longer exists — safe to delete
later.

**Where this actually stands right now**: verified via the GitHub API directly
(`gh` isn't installed on this machine — used `Invoke-RestMethod` against
`api.github.com/repos/lucaku-ia/Audio/pulls` instead): **PR #27 is MERGED**
(2026-09-18T14:58:47Z), and **#23, #24, #25, and #26 are all correctly CLOSED
without merging**, superseded by it as intended. The "next session" action item
that used to be here is done — nothing left to merge/close from that batch.

### PR #15's real fate

#15 (real word-level transcript timestamps via ElevenLabs' `with-timestamps`
endpoint, `Block.word_timestamps`) was never merged on its own — **#21** (wiring
those timestamps into the Player) branched off #15 before it merged, and #21 was
itself folded into **#22** alongside the audio-engine wiring. So #22's merge to
`main` carried #15's backend changes along with it, and #15 was correctly closed
without a separate merge — it's superseded, not lost. **The one thing this does NOT
mean**: the actual ElevenLabs `with-timestamps` API call is still unverified against
a real, live ElevenLabs response. That verification gap is real and outstanding —
see "Suggested next steps" below.

**What's real vs. still mocked in the mobile app — read this before assuming
something works:**
- Real: signup/login/logout against the live backend; Home fetching and rendering
  real episode data (including real per-block rows, see above); Settings reading/
  writing real profile fields (delivery time, timezone, narration style, voice,
  language) plus real account export/delete; Search and Interests against the live
  backend (pending #27's merge).
- Real: the audio engine (`Services/Audio/AudioPlayerService.swift`) wired into the
  actual Player screen as of #22 — genuinely streams and plays a real
  ElevenLabs-voiced MP3, background playback, lock-screen controls.
- Real transcript timestamps are wired client-side as of #22, riding on #15's
  backend `Block.word_timestamps` field — but see "PR #15's real fate" above: the
  underlying ElevenLabs call itself is still not verified live.
- Refine/follow-up/rate-this-answer buttons in the Player are inert UI — the
  backend endpoints exist (`/refine`, rating), the mobile screens don't call them
  yet.
- **Known gaps as of tonight** (see "The overnight architecture fix" above for
  detail): expired-session tokens don't route back to Login (real bug, worth an
  early priority); pausing mid-block drops Home's highlight (cosmetic); dead
  `PlayerListView.swift` (safe to delete, not urgent).

**PR list, current reality** (verified via `api.github.com/repos/lucaku-ia/Audio/pulls`
on 2026-09-19 — `gh` isn't installed on this machine; re-check before relying on
this, PR state moves fast):
- **#27** — MERGED. The real, consolidated architecture fix described above.
- **#23, #24, #25, #26** — CLOSED without merging, each correctly superseded by
  #27's consolidation (not individually merged, which would have reintroduced the
  file conflicts #27 already resolved by hand).
- **#22** — MERGED. Real audio engine + real transcript timestamps wired into the
  actual Player screen (consolidates #20 and #21).
- **#21, #20** — CLOSED, superseded by #22.
- **#18** — MERGED. Real AVFoundation audio engine (superseded #17, which hit a real
  pbxproj conflict against #13).
- **#15** — CLOSED, superseded by #22 (see "PR #15's real fate" above) — not lost,
  but its live-ElevenLabs-call verification is still outstanding.
- **#14** — MERGED. Real per-block Home API.
- **#13** — MERGED. Home + Player + Settings screens (consolidating #9/#10/#11).
- **#12** — OPEN, not urgent. Login/Sign Up, third round of founder feedback
  addressed (see "Design system" below); founder said explicitly this isn't the
  current priority.

**Verification method used so far**: real `xcodebuild` builds (this machine has
Xcode with an accepted license and an installed iOS 27 Simulator runtime), real
installs/launches in the Simulator, and real signup/login/Home-fetch/audio-playback/
generation round-trips against the live production API — not just "it compiles." Do
the same for new mobile work rather than trusting a compile check alone. Also worth
knowing: PR #17→#18 is a real example of why — two branches independently
hand-editing the same `project.pbxproj` (this Xcode project predates synchronized-
folder groups) produced a genuine merge conflict days apart; don't assume a clean
individual PR merges cleanly against a moving `main` without checking. #27's own
four-way consolidation is the same lesson at a larger scale.

## Free-text AI-categorized interests (done, verified against production)

The founder wanted customers to be able to type free text into Interests (e.g.
"Arsenal FC") and have it auto-categorized instead of only picking from the fixed
8-category onboarding catalogue. The architecture question was settled in an
earlier session, against the actual `Lucaku_Onboarding_PRD.docx`: standing
`Request`s (already built, already carrying a `structured` JSON column populated
by `ai_platform.structure_request`) already ARE the real interest model — **no new
"Interest" table exists.** That matters: this repo already hit one
duplicate-source-of-truth bug once (the tab-bar/player-state issue, see "Mobile app
(iOS)"), and a second, parallel interest model would have been the same bug class
again.

An earlier session built this in an isolated local worktree
(`/private/tmp/audio_work_free_text_interests`, on someone else's Mac) but never
actually saw it work end to end — that worktree's `ANTHROPIC_API_KEY` was
empty/invalid, so every real classification call 500'd. Rather than chase a key
into a worktree this session has no access to, it was **rebuilt directly against
this repo's own `main`**, against this repo's own working deployment (where the
key already works):

- Backend: `RequestOut.structured` exposed (`app/api/routes/requests.py`), plus a
  `GET /requests?kind=` filter so a client can list only standing requests.
- iOS: a "Search for anything" field in `InterestsView`/`InterestsViewModel`,
  wired to the already-existing `APIClient.createRequest`. Kept deliberately
  separate from the catalogue-based "Standing interests" list above it — they're
  two different sources (`OnboardingState.selected_interests` vs. a `Request`
  row) for the same underlying concept, and merging them risked reintroducing the
  exact bug class above.

**Verified live against production**, the founder's own two test cases:
`"Arsenal FC"` → `{topic: "Arsenal FC", scope: "daily club news...", geography:
null}`; `"La Liga"` → `{topic: "La Liga football", geography: "Spain"}`. Both
correctly categorized, no 500s.

**Not verified**: an actual Xcode build of the iOS changes (no macOS/Xcode access
this session) — build-check on a Mac before shipping.

## Design system

Three screens are designed and mutually consistent (same color/type/spacing/radius
tokens, reconciled after an initial mismatch was caught): Home, Player, and
Search/Interests. All three are grounded in real, cited research (not guessed
numbers) — see `RESEARCH_APPLE_MUSIC.md`, `RESEARCH_SPOTIFY.md`, and
`RESEARCH_AUDIBLE_PODCASTS.md` for the sourced findings (exact Apple HIG type
scale, the Apple Podcasts chapter-list pattern used as the model for Lucaku's
"list of answers, not a timeline" block navigation, etc.) and `DESIGN_SPEC_V3.md`
for the synthesized spec these screens were built from. These files aren't
committed to this repo (they were produced as local design artifacts this
session) — ask if you need them moved in.

### Where the episode lives (2026-12-11)

Founder feedback on Home, twice: *"It has so many things in one display.
Definitely move the 'your episode' to the profile section"*, and earlier *"I
think its better to move the 'your episode' section to the top on the profile
maybe?"*

Home was giving the episode 112 pt of artwork, a full-width Play button, and —
while one was being made — three checkbox rows (Researching N topics / Writing
your script / Recording your voice), a ticking countdown and a two-line
research-window sentence. That is a progress report. It sat above the news
every morning on the screen whose actual job is the news.

The split now:

- **Home gets one row.** `HomeTopCard(compact: true)`: 56 pt art, "Today's
  episode", the headline, `N stories · N min`, and a round Play. While playing
  it adds a 3 pt progress hairline that opens the player. Roughly 190 pt of
  screen became roughly 90 pt, and the first story is above the fold.
- **Profile gets the detail.** The steps, countdown and research window moved
  into `Features/Home/EpisodeProgressDetail.swift`, which Profile's "Your
  episode" section mounts above the existing Ready-at / Length / Style
  summary, under a one-line status ("Being made now, ready around 12:12 PM.").
  `HomeTopCard` composes the same view when `compact == false`, so there is one
  copy, not two.
- **`ProfileStore.loadBanner`** is new. `loadHistory` already called
  `/api/home`, but only as a fallback when `/api/episodes` is unavailable, so
  the banner could not be picked up there. Failure is silent: "Your episode"
  degrades to the settings summary it was before.

Kept deliberately: the "Generate my episode now" button survives `compact`,
because with no episode yet it is the only control on Home that starts one.

### The strip-back pass (2026-12-04)

Founder feedback on the shipped app: *"The look and feel still feels like an AI
app with low to non design. Not sure how to improve tbh. Like maybe white
background? Not sure tbh."*

The diagnosis was not the colour. It was that **every element had the same
visual weight** — the episode card, each day of news, every settings group and
every chip arrived as the same white rounded panel on the same light-grey
ground, with the same radius. Nothing was louder than anything else, so nothing
led, and a screen with no hierarchy reads as generated rather than designed.

The fix is one token plus its consequences. Light `bg` went from `#EFF2F3` to
`#FFFFFF` — the same value as `surface` — so in light mode a card's background
now matches the page behind it and **every one of those panels disappears at
once**. What is left is type, space and hairlines. Then:

- **`surfaceRaised` is new**, and is the only surface still allowed to sit above
  the page: today's episode card, and the pre-iOS-26 mini player. One raised
  object per screen.
- **Controls moved to `fill`** (the system's control-track grey) wherever they
  were using `surface` and would otherwise have become invisible shapes on
  white: the Interests search bar, the "Today" capsule, the onboarding chips.
- **Home's news list is `.plain`, not `.insetGrouped`.** Grouped wrapped each
  day in its own rounded card — the exact thing being removed. Plain puts the
  stories straight on the page with hairline separators, like Mail and Apple
  News. The swipe-to-mark-read arbitration survives the change untouched,
  because it comes from `.swipeActions` being *declared*, not from the list
  style; verified by swiping in the Simulator after the switch.
- **`ProfileCard` is no longer a card.** It was a 16 pt rounded white panel; on
  a white page that is an invisible rectangle that also pushed its rows 32 pt
  off the screen edge. It now cancels the page's side padding and draws a
  hairline above and below, so rows run edge to edge with their labels on the
  same 16 pt margin as the page title — which is how Settings marks a group.

**The shadows were not the problem, and none were removed.** An audit found
exactly seven in the app, and six are on controls or genuinely floating
elements that earn them (the segmented control's selected segment, the scrubber
thumb, the play button, the mini player, two on Login). Only the Interests save
bar's was changed — from 25% to 12% black, because 25% was tuned against the old
grey ground and reads as someone else's drop shadow on white.

Two things only dark mode could catch, both fixed in the same pass: the news
rows were painting `surface`, which was invisible in light (it equalled `bg`)
but in dark turned the feed into a grey slab starting at the first story — they
are on `bg` now; and the day header, which a plain list pins, picked up the
system's own grey material as it slid, so it paints `bg` too.

**player_v3.html's `:root` token block is the canonical source of truth** for
every color and radius value used anywhere in the app — the Swift translation
(`ios/LucakuAudio/LucakuAudio/DesignSystem/`) was derived directly from it.
Do not introduce a new accent color or background value without updating that
file first.

Look and feel, live (click through, toggle light/dark and content states in the
top-right control on each):
- Home: https://claude.ai/artifact/X6Hp5ns1kpVpi3ktj81zoZ
- Player: https://claude.ai/artifact/JvLPUDmZNZ6kZdh3zbbecn
- Search & Interests: https://claude.ai/artifact/RtEp2cpi65gtpurbXDKLi4

**Login/Sign Up has been through three rounds of direct, sharp founder feedback**:
round one criticized the bare, unstyled scaffold entirely (no logo, no hierarchy);
round two criticized the first redesign for a duplicate mode-switch control (a
segmented toggle at top AND a same-labeled button at bottom) and the lack of a
real Google Sign-In option — both fixed, including a follow-up fix for the
Google "G" mark itself rendering blurry (it was hand-drawn with overlapping
SwiftUI `Canvas` strokes; replaced with Google's actual vector mark asset).
Round three feedback was more specific: it still "feels weird organized" despite
the components themselves being right — this is a composition/hierarchy problem,
not a missing-component problem, and the current pass is grounded in real research
on how Spotify/Apple/Duolingo structure login-screen layout rather than guessing
again. There is **no real Lucaku logo/brand mark yet** — the login screen uses a
typography-led wordmark treatment deliberately, since an earlier low-fidelity
brand system found in a sibling repo was explicitly rejected as not-good-enough
to reuse. If a real logo file exists or gets made, it should replace the wordmark.
The founder has said this screen is not the current top priority — don't over-invest
further polish here without checking first.

## Founder feedback from the first real-device install (2026-09-18)

The app was installed on a real iPhone for the first time (free/personal-team
signing via Xcode — expires after 7 days, needs the "Trust developer" step in
Settings → General → VPN & Device Management after each reinstall). This is the
founder's own feedback after using it, reproduced close to verbatim, plus what
investigation found for each point. **Read this before picking up work** — several
items that read like bugs turned out to be one shared root cause, and one item that
read like polish is actually the most important thing in the list.

### What he liked
- The colours, and the motion/transitions between screens ("the interaction in the
  screens or moving to another screen is so smooth"). **Do not change the palette**
  — `#1E647E` / `#74B9D1` accent and the existing surfaces are approved and liked.

### 1. "Login is terrible. we need a logo, and basically a brand style"
There is no logo, no brand mark, and **no app icon** (the app ships with the blank
default icon, which is a large part of why it reads as unfinished on a real home
screen). He wants a real brand identity built — logo, icon, style — while keeping
the current colours. Related: *"still feel a bit of [lacking] 'live' in the app...
maybe with the branding style you can do this."*

### 2. Onboarding / interest selection — "this window is critical, and needs a lot of work"
**This is the biggest gap in the product right now: there is no onboarding UI at
all.** A customer who signs up lands on an empty Home with no guidance, and the
Settings tab is hard-blocked ("Finish setup to see Settings — Your profile hasn't
been created yet — complete onboarding first") with no way to actually complete
that setup. The backend for onboarding is fully built and unused by any client.

His specific requirements:
- **Autocomplete**: *"when looking for Arsenal I should be able to see the arsenal
  team and select it. then it will appear as an 'active' interest in the screen."*
- **A running, visible list**: *"I can search for another thing but still can see the
  arsenal."* He hit a real bug where adding one interest made it disappear from view.
- **Per-item categorisation**: *"every single time I add another item, the system
  recognize the category (like sports, or political news or whatever)."*
- **Voice input** — he called this *"insane critical"*: *"what if a person truly dont
  want to type everything? just listening to the person interest should be good to
  capture their ideas."* The reasoning is the product's whole premise: *"the goal of
  this app is to make as personalize as possible, almost that no podcast will be the
  same."* Needs `SFSpeechRecognizer` + mic/speech Info.plist permissions.
- **Delivery setup is missing from the flow**: *"no section for voice selection,
  timing, speed, nothing."*

Note the Onboarding PRD's own constraint when designing autocomplete: *"The
customer's words become the request. We structure what they said; we do not replace
it with a category"* — it explicitly criticises category-list pickers as *"exactly
the shallow personalization every news app already offers."* There is no entity
database of football clubs etc., and building one would contradict that tenet.

### 3–6. "no player bar", "home is not giving me anything", "no audio at all, critical as hell"
**These three are not bugs.** Investigated live: the persistent mini-player, Home's
real per-block content, and real audio playback all work correctly. Verified on
2026-09-18 with a real account that had real content — audio played and advanced
(0:01 → 0:19 of 0:52), the mini-player bar appeared above the tab bar on every
screen, and Home rendered the real episode with its topic breakdown.

The actual cause was that **his account had zero content**, so there was nothing to
show or play. That is itself a serious problem, and it has two compounding causes:

1. **The "no news" dead end.** His standing request ("Premier League title race")
   honestly returned `no_news` — correct "never fill" behaviour. But the on-demand
   path is idempotent per `(customer, fecha, path)`, so every later attempt that day
   returns that same empty job **even after the customer adds a different standing
   request** (verified: a re-run after adding a new request returned the original
   job with a 16ms research stage — it never re-researched). The customer is stuck
   with an empty app until the next day, with no explanation and no recourse.
2. **No day-zero fallback content.** `shared_inventory` returns `[]`. The mechanism
   exists but matches on `OnboardingState.selected_interests`, so a customer who
   hasn't onboarded gets nothing. The Onboarding PRD is explicit that this must not
   happen: *"The first session has to end with audio playing, even if that audio is
   not yet fully theirs."*

### Confirmed bug found while investigating: a customer without a profile is trapped

`SettingsView.swift` renders `signOutSection` only inside `settingsList`, which only
renders in the `.loaded` case. An account in the `.noProfile` state (i.e. anyone who
signed up but hasn't completed onboarding — which today is *everyone*, since there is
no onboarding UI) sees the "Finish setup to see Settings" placeholder and **has no
sign-out button anywhere in the app**. They cannot sign out, cannot switch accounts,
and cannot reach any setting. The only escape is deleting and reinstalling the app.

Fix regardless of the onboarding work: sign-out must be reachable from every Settings
state, not just `.loaded`. It is the one control that must never be gated behind the
thing the customer is stuck on.

### 7. Settings — deliberately not being worked on
*"no settings, need to discuss this."* He wants to discuss the Settings surface
before anyone builds against it. Onboarding work will unblock the existing Settings
screen as a side effect (it's gated on Profile existing), but **don't redesign
Settings itself without talking to him first.**

### Also worth a product decision: content language
Generated content came back in **Spanish** (`"Hoy: Artificial intelligence industry
news"`, `"Resumen diario de IA..."`). That follows the backend's default language
setting and is not a bug, but nobody has explicitly decided whether Spanish-by-default
is the intended behaviour for all customers.

## AI budgets and kill switch

Every paid call (Anthropic and ElevenLabs) goes through one guard,
`ai_platform.guard_paid_call`, **before** money is spent. `AICall.cost` is the only
ledger: the guard sums today's (UTC day) `AICall` rows for the customer.

| Env var | Default | Meaning |
|---|---|---|
| `AI_GLOBAL_KILL_SWITCH` | off | `true`/`1`/`yes`/`on` refuses every paid call, news included |
| `AI_DAILY_BUDGET_PER_CUSTOMER_USD` | `1.50` | per account per UTC day; `0` disables |
| `AI_DAILY_BUDGET_GLOBAL_USD` | `0` (off) | total across all accounts per UTC day; refuses customer calls only |

All three are read from the environment on every call, so changing one needs no code
change. News calls (`customer_id` None or the zero-UUID sentinel) are governed by
`NEWS_DAILY_COST_CEILING_USD`, not the per-customer budget, but they do obey the kill
switch.

**Why 1.50.** A measured single-request episode is about $0.58 ($0.43 research, $0.15
voicing); a research+write block is roughly $0.11 and ElevenLabs about $0.18/1k chars,
so a customer with several requests lands around $0.6 to $1.0 a day. 1.50 leaves room for
one extra regeneration or a few one-off requests, and still caps a runaway loop at about
2.5 episodes. (The old per-job empty-day retry cap alone could reach about $1.74.)
The check is "spent so far >= budget", so a run that starts under the limit may finish
slightly over it; it is a brake, not an exact meter.

**What happens when a call is refused**
- `BudgetExceededError` (code `budget_exceeded`) or `AIKillSwitchError` (code
  `ai_paused`). A `budget_exceeded` event is emitted (scope, purpose, spent_usd,
  limit_usd; no free text).
- HTTP routes: budget returns `429` `{"detail": ..., "code": "budget_exceeded"}`; the
  kill switch returns `503` with `"code": "ai_paused"`.
- Episode generation: the job ends `failed` with `stages = [{"error": code, "code": code}]`
  (no exception text). `POST /generation/run` additionally returns an additive
  `failure_code`. Home still shows the existing `making` state (it never exposes
  `failed`). Nothing retries in a loop: the failed job is returned as is until the guard
  would allow it (switch flipped back, limit raised), then it re-runs in place, bounded
  by the per-day retry cap. A job that already has scripts and only failed in voicing is
  re-voiced instead of re-researched.

**Known limits (by design)**
- The check is not atomic: it reads today's spend, then the call happens. Concurrent
  calls for one customer can each pass and overshoot, bounded by the calls in flight.
- The day boundary is UTC. A customer far from UTC sees the budget reset mid-afternoon
  or evening local time, not at their midnight.
- Shared research is booked to whoever misses the findings cache: that customer's
  budget carries the research cost, and later customers get cache hits at zero cost.
- `AICall` rows are added to the work session as usual. When generation, a news run or
  `_mark_answered` rolls back, the discarded rows are re-inserted right after the
  rollback (`ai_platform.rescue_ai_rows`, best effort, never masks the original
  failure), so a failed run still counts toward the budget. Other routes that roll back
  (for example a failed `POST /requests`) do not rescue.

**Flipping the switch in Railway.** Service `Audio` -> Variables -> add
`AI_GLOBAL_KILL_SWITCH` = `true` -> Deploy (Railway restarts the service with the new
variable; no code change). Set it to `false` or delete it to resume. To change a limit,
edit `AI_DAILY_BUDGET_PER_CUSTOMER_USD` the same way. Look for `budget_exceeded` in the
`events` table (or the Instrumentation dashboard) to see who is hitting the limit.

## What an episode costs, and the model routing that changed it

Measured against production on 2026-09-24, then re-costed after routing.

**The two inputs, measured not estimated:** 782 ElevenLabs credits for 66
seconds of speech (11.8 credits/second), and $0.348 of Claude for one
researched block on `claude-opus-5`.

### The routing

Every call in `ai_platform.py` used to run on one Opus model regardless of the
job. The four jobs have very different shapes, and paying one rate for all of
them was the largest avoidable cost in the product:

| Purpose | Shape | Model now |
|---|---|---|
| `research_topic` | ~50K input tokens of search results, real judgment | Sonnet 5.5 |
| `write_block` | small input, no web access, facts into a paragraph | Haiku 5.5 |
| `structure_request` | one sentence in, a few fields out | Haiku 5.5 |
| `refine_request` | a block plus an intent | Haiku 5.5 |

| | Before (all Opus 5) | Routed | |
|---|---|---|---|
| One researched + written block | $0.3050 | **$0.1106** | −64% |
| 10-min daily listener, Claude only | $92/mo | **$33/mo** | |
| 5-min daily listener, Claude only | $46/mo | **$17/mo** | |
| One classify | $0.0125 | $0.00025 | |

The default model also moved `claude-opus-5` → `claude-opus-5-5` — same tier,
$4/$20 instead of $5/$25.

**Research is deliberately not on Haiku.** The `web_search_20260209` tool this
module declares is not available there, so routing research to Haiku would
silently fall back to a weaker search variant — a quality change disguised as
a cost change. There is a test asserting research never lands there.

### This flips the earlier finding

Before routing, research was ~73% of what an episode cost and voice was the
smaller half. **After routing, ElevenLabs is the larger half.** For a 10-minute
daily listener: ~$33/month of Claude against ~$38/month of voice.

That matters for what to work on next. The findings cache attacks what is left
of the Claude side and gets better as customers share topics. Voice does not
amortise the same way — every listener's audio is their own — and ElevenLabs
barely gets cheaper with scale ($0.142/audio-minute on Starter, $0.117 on the
$299 Scale tier). **Voice is now the thing to look at**, not research.

### Escalation, and what it deliberately does not do

A cheap model whose output cannot be parsed is retried once on a stronger one.
The trigger is narrow on purpose: **not** "the cheap answer looks weak" —
nobody can judge that in this code, and a model reporting an honestly quiet day
is giving the *correct* answer, which must not be second-guessed into a
fabricated one. Only `parse_failed`.

That needed a new flag. Until now an unparseable response and a genuinely quiet
day both produced `no_news=True` and were **indistinguishable**, so a malformed
response silently became an empty episode. Both attempts log their own `AICall`
row with their own model, so the dashboard shows what escalation costs instead
of hiding the retry inside one row.

### Why the research/writing split had to come first

`research_and_write_block` did both jobs in one call and took `customer_id`,
`style` and `language`. Fused, neither half could be cached *or* routed — you
cannot send "the expensive customer-neutral half" to one model and "the cheap
per-listener half" to another when they are the same request. The split
(`research_topic` / `write_block`) is the prerequisite for both.

**The facts are shared, the episode never is.** Two customers on one topic share
a research pass and still get their own script, in their own style and language,
voiced into their own audio file.

### What the $5/customer/month target needs

With routing, Claude for a 10-minute daily listener is ~$33/month. Voice is
~$38. $5 therefore still needs the episode to be short — roughly a minute of
*bespoke* audio a day — or shared audio for shared blocks, which is a product
decision about whether anyone hears the same recording as anyone else.

Both figures are cost of goods only: no Railway, storage or bandwidth, and they
assume every customer is daily.

### Still unverified

The prompts have never faced a real model on the cheaper tiers — there is no
Anthropic key in the local environment and Railway deploys only `main`.
Structure, wiring, parsing, routing and the invariants are covered by 24 tests;
**prompt quality on Haiku and Sonnet is not.** Compare a Haiku-written block
against an Opus one before trusting the saving.

## The findings store, and the two bugs found building it (2026-11-11)

### What it is

Research is now shared between customers. Episodes never are.

The founder's requirement, verbatim: *"if 2 people are researching for same
thing, then the info is there and no need to research again"* — alongside the
constraint stated just as plainly: *"I don't want the same podcast for
everyone. never."*

Both hold, because the two halves of block production were separated first
(PR #36): `research_topic` produces customer-neutral **facts**, `write_block`
turns those facts into **one listener's segment**. Only the first is cached.
A script is never shared. Audio is never shared.

Two customers following the same topic now pay for that research once between
them, and still receive two different episodes.

A cache hit costs **zero**, not less — `research_topic` consults the store
before the model call rather than routing to something cheaper.

| | |
|---|---|
| Key | `(topic, scope, geography)`, normalized |
| Normalization | casefold + accent-fold + whitespace-collapse |
| Fresh TTL | hours (findings with news) |
| Empty TTL | well under an hour (`no_news`) |
| Never cached | parse failures; anything customer-specific |

Normalization is deliberately conservative — no stemming, no synonyms, no
translation. A false miss costs one research call. A false hit serves a
customer findings about something they did not ask about.

Accent folding exists because customers write in Spanish: *Elecciones Bogotá*
and *elecciones bogota* must be one entry.

### Why the two TTLs differ so much

`no_news` is the most time-sensitive answer in the system. A quiet topic at
7am can be the day's story by 10am. Caching an empty result for hours would
reintroduce the empty-day lockout that PR #31 fixed — by the back door, and
for every customer at once rather than one at a time.

### The honest caveat about the cache key

`research_topic`'s prompt also includes the customer's own `raw_text`, because
the structured fields lose intent (*"how did Arsenal do"* wants results, not
transfers). So a cached entry was researched from **somebody's** phrasing.

This is accepted deliberately: `topic/scope/geography` **is** this system's own
normalization of `raw_text` — producing a canonical form is precisely what the
structure step exists for. Two requests that normalize alike were judged
equivalent by our own classifier; if that judgement is wrong, the bug is there,
not in the cache. `researched_from` stores the originating text so a bad hit
can be diagnosed rather than guessed at.

### Bug 1 — the cache would never have expired anything

`datetime.utcnow()` returns a **naive** datetime. asyncpg encodes a naive
datetime for a `timestamptz` parameter by assuming it is in the **process's
local timezone**. On a machine running UTC-8, a row stamped "now" was stored
eight hours **in the future**:

```
sent naive : 2026-11-11 17:20:48
echoed     : 2026-11-12 01:20:48+00:00    (TZ unset, machine on Pacific)
echoed     : 2026-11-11 17:20:48+00:00    (TZ=UTC)
```

Every age computed negative. Every entry looked fresh forever. The cache would
have served yesterday's news indefinitely **while appearing to work
perfectly** — no error, no warning, no failing test.

**What does not fix it:** pinning the DB session's timezone. That was the first
attempt and it looks obviously right; the conversion happens client-side inside
asyncpg, before Postgres is involved. It failed the round-trip test, which is
the only reason the real cause was found instead of a one-line non-fix shipping
on top of the bug. (The session setting is kept for a different, real reason —
server-side `func.date()` day-bucketing in instrumentation.)

**Why production never showed it:** Railway's containers already run UTC, so
naive-local happens to equal UTC there. The convention has been correct **by
luck, not by construction** — and wrong in local development the whole time,
meaning every time-dependent behaviour has been untestable locally.

Two comments already in this repo warned the hazard existed
(`check_late_jobs`, instrumentation's day-bucketing note). Both were right.

What depends on it: the late-job watchdog, token expiry, the login rate
limiter, cost day-bucketing, findings freshness.

The real fix is aware UTC at all 31 `utcnow()` call sites — a larger sweep,
listed in next steps. The process-level pin makes the existing convention
correct everywhere meanwhile.

### Bug 2 — how close it came to shipping

The first expiry test **passed in isolation and failed through the real
fixture**. The difference was whether the row was re-read from Postgres or
served from SQLAlchemy's **identity map**, which returned the value just
assigned in Python and hid the conversion completely.

Worth remembering generally: an ORM identity map can conceal a storage-layer
bug entirely until something forces a reload. Tests that assert on an object
they just wrote, in the same session, are not testing persistence.

### Why `main` went red on 2026-11-11, and what it says about merging

After nine PRs merged in one sitting, 12 of 38 tests failed on `main` with
no new code involved:

```
AttributeError: module 'app.services.ai_platform' has no attribute
'research_and_write_block'
```

PRs #31 and #36 were **each individually reported MERGEABLE**, git merged the
text with **zero conflicts**, and the breakage was purely semantic: #36 deleted
a function #31's tests patched by name. Neither PR's suite was ever run against
the other's merged result.

No tooling in this repo would have caught it. Only running the combined result
would — which nobody did, including the agent that flagged the collision in
advance and then failed to verify the outcome.

The runtime was never affected (only comments referenced the old name), but a
red suite that everyone knows is red stops being a signal at all.

Fixed in PR #42 by moving the pipeline fakes into one module,
`backend/tests/fakes.py`, so the next change to the pipeline's shape updates one
file instead of four.

## Recovery and continuity (2026-11-11)

### Re-voicing instead of re-researching

A job that dies in voicing keeps its episode and its finished block scripts,
unpublished (PR #43). When the customer generates again, the pipeline now
**re-voices those scripts** rather than running the whole day again.

Research and writing are the larger share of a run's cost and are already
spent. The usual cause of a voicing failure is a quota since topped up or a
provider 5xx — neither is worth paying for the day twice. This is the path
that matters the moment ElevenLabs is topped up: every job that failed for
lack of credits becomes recoverable for the price of the audio alone.

The synthesis stage is shared (`_synthesize_episode`), not duplicated — two
implementations of "turn scripts into the published episode" is how an
episode ends up published one way and re-published another.

It refuses in four cases, and the first is the one that matters:

| Refuses when | Because |
|---|---|
| the job failed **before** voicing | there are no scripts; it would publish an empty episode |
| the job is `ready` | re-billing the most expensive half for no benefit |
| TTS is still unconfigured | nothing to retry with |
| no unpublished episode with a script | nothing to recover |

A failed re-voice stays `failed` — dropping back to a non-terminal status
would recreate the "stuck on voicing forever" bug this chain began by fixing.

### Continuity: each episode as the next instalment

`write_block` now receives what this listener already heard on **this**
request (`app/services/told_log.py`), so a segment can move a story forward
instead of restarting it.

The asymmetry with the findings cache is deliberate and load-bearing:

| | Findings cache | Told-log |
|---|---|---|
| Scope | shared across customers | per customer |
| Key | topic | that customer's own request |
| Lives in | `research_topic` | `write_block` only |
| Buys | cost | continuity |

`research_topic` does not accept a listener history, and a test asserts it
never will. If one listener's history reached research, cached findings would
be coloured by a stranger's past episodes and the split would collapse.
**Findings are common; memory is personal.**

No new table — every `Block` already carries a `request_id` and a one-line
summary, so this is a read rather than a second source of truth that could
drift from what was actually said.

**Only published episodes count.** An episode that died in voicing has
finished scripts in the database and reached nobody; treating it as told
would open tomorrow with "yesterday we covered the rate decision" to someone
who heard silence. `published_at` is the only honest record of what was
delivered — which is why PR #43 stopping it being stamped before the audio
exists is what makes this correct.

History is capped at three segments, and the prompt forbids recap: no
re-explaining, no opening summary, and no padding to reach the word target —
if today adds little, today is short.

### Verified by actually booting it

The whole stack was booted against an empty database and exercised, not just
unit-tested:

- `create_all` builds `findings_cache` with its unique constraint and both
  indexes
- the process-level UTC pin applies at import without breaking startup
- `POST /api/auth/signup` → token → `GET /api/auth/me` → `GET /api/home`, all 200

`/api/home` on a fresh account returns `shared_inventory: []` and
`explore: []` — the empty-shelves problem is still exactly as described in
next steps, and still waiting on `INTERNAL_DASHBOARD_KEY` in Railway.

## Three bugs from one screenshot (2026-11-11)

The founder ran the app on a real iPhone, tapped through onboarding, and sent
back one screenshot of the Details step. It contained three separate defects,
plus a fourth hiding behind them in the backend.

### "More ideas" could not show a new idea

`OnboardingCategories.pageSize` is 6. Every single topic list — all five
countries' cities, politics, markets and sports, and all seven fixed category
lists — held **exactly 6** items. `page(offset:)` wrapped with
`% topics.count`, so `(6 + i) % 6 == i`: page two was page one, verbatim.

The button therefore could not work, in any category, in any country, ever.
Four taps produced four "Here are a few more." bubbles above an unchanged set
of chips. Nothing errored, nothing logged, and the only evidence it was broken
was a customer counting chips.

The wrap was the kind of mistake that looks careful. It is defensive — it can
never index out of bounds — and it reads as "cycle through the list". It only
fails when the list is exactly one page long, which is the case nobody writes a
test for and, as it happens, the case every list in the file was in.

Three changes, because one would not have been enough:

- `page(offset:)` clamps instead of wrapping, so exhaustion is *visible* to the
  caller rather than disguised as an endless supply of the same six.
- `hasMore(after:)` reports it, and `DetailCard` hides "More ideas" when it is
  false. The app no longer offers what it cannot deliver.
- Every list is now twelve long, so there is a real second page to show.

### Tapping a chip and then "More ideas" silently discarded the chip

`detailChoices` was replaced wholesale on each page, and `addSelectedDetails`
only ever submits chips still in `detailChoices`. "New York", then "More
ideas", and New York was gone — from the card and from the submission — with
nothing said.

The card is now appended to rather than swapped. That fixes the loss, and it
makes the sentence literally true: "Here are a few more" now describes
something the customer can see happen.

### "I'm done, skip the rest" announced success it had not had

```swift
for label in covered {
    _ = await vm.addRequest(...)   // result discarded
}
await flushError()
if !covered.isEmpty { await say("Okay, I'll cover the top stories for ...") }
```

Every add's result was thrown away, and the reassuring line was said whether or
not a single request had been saved. In the founder's screenshot all three
failed, so the chat read:

> Server error (500): Internal Server Error
> Okay, I'll cover the top stories for Local news, World and Personal finance.
> I need at least one topic to build your first episode. What do you want to follow?

A raw stack-trace string, then a promise, then the promise disowned — three
bubbles, in the assistant's own voice, one after another.

Each add is checked now. Only what saved is claimed, what failed is named, and
when nothing lands at all the flow stays on the card to be retried rather than
advancing into "I need at least one topic" — which was true, but only because
the step had just failed, and so read as the app contradicting itself.

### Underneath all of it: nothing caught anything

The 500 was real. `POST /requests` calls `ai_platform.structure_request`, and
there was no error handling anywhere around the model call. One rate limit, one
529, one dropped connection became an uncaught exception and FastAPI's generic
500 — which `APIError` then rendered verbatim into a speech bubble.

Two fixes, in `ai_platform._invoke`:

- **Transient failures retry** with backoff; anything that survives the retries
  is raised as `ModelUnavailable`, which `app/main.py` maps to a 503 carrying a
  sentence a person can act on. The provider's own error string stays in the
  logs. A permanent failure is deliberately not retried — it cannot succeed,
  and retrying only lengthens the wait before the same answer.
- **The call no longer blocks the event loop.** `_client` is
  `anthropic.Anthropic`, the *synchronous* client, called from `async def`
  handlers. For the length of every round trip this process served nobody: not
  another customer, not `/health`, not the scheduler. With generation still
  running inline on the request path that is tens of seconds of total freeze per
  episode, and it makes exactly the timeouts above far more likely under any
  concurrency. Every call now goes through `asyncio.to_thread`.

The sync client is kept on purpose. Every test fake patches `_client` with
plain synchronous callables, and `to_thread` runs those unchanged; switching to
`AsyncAnthropic` would mean rewriting every fake to be awaitable for no
behavioural gain.

### What the first version of that fix got wrong

`_invoke` originally caught `anthropic.APIError`. Running a local server with
no `ANTHROPIC_API_KEY` showed that an unconfigured key raises a plain
`TypeError` from inside the SDK's header builder — not an `APIError` at all —
so it went straight back to being the 500 the function exists to prevent. It
now catches `Exception`, logs the traceback, and reports `ModelUnavailable`.

That was found by running the thing, not by reading it. The same is true of the
event-loop fix: its test was checked against the bug it describes by removing
`to_thread`, where it reports 0 ticks instead of the 5+ it requires. A guard
that has never failed is not known to work.

### Verified by driving the app

`Config.apiBaseURL` now accepts a `LUCAKU_API_BASE_URL` override in DEBUG
builds (release ignores it), which is what made this checkable at all:

```
SIMCTL_CHILD_LUCAKU_API_BASE_URL=http://127.0.0.1:8077 \
  xcrun simctl launch --terminate-running-process booted com.lucaku.audio
```

The `SIMCTL_CHILD_` prefix is not optional — anything after the bundle id is
passed as a launch *argument*, not an environment variable, so
`simctl launch ... KEY=VALUE` silently leaves the app talking to production.

Pointed at a local backend with no Anthropic key, so every call genuinely
failed, the Simulator showed: the card growing by six new cities, the selected
chip surviving the page change, "More ideas" disappearing once all twelve were
shown, and the failure producing one honest error, a named list of what did not
save, and an offer to retry.

## Where a topic gets filed (and why "NU" was in Other)

A followed topic's section used to be decided on the phone, by `InterestCatalog.categoryId` matching keywords against the request text. The list had company names (`tesla`, `amazon`) but no ticker symbols, so `NU` matched nothing and fell to "Other" — and no keyword list was ever going to have every symbol.

`structure_request` (v2) now returns a `category` alongside topic/scope/geography/depth. It is already reading the request to structure it; naming the section costs nothing extra, and it judges the *subject* rather than the words — the prompt says so explicitly, with the ticker case as the example. `_structured_dict` keeps the value only if it is one of `news_pipeline.CATEGORIES`, otherwise falls back to the pipeline's own `infer_category`, otherwise `None`.

The app prefers `structured.category` and keeps `InterestCatalog.categoryId` as the fallback, because requests structured before this field exists do not carry one. The only name that differs between the two vocabularies is `personalFinance` / `personal_finance`, mapped in `InterestCatalog.normalize`.

## Two-host episodes ("dialogue" narration style)

`NarrationStyle.dialogue` makes an episode sound like two people talking rather than one person reading. It is one style among the existing four, selectable in onboarding and in Delivery & voice.

**The script carries the structure.** `write_block` appends `_DIALOGUE_FORMAT` to its system prompt for this style only, naming the two hosts after the voices that will actually speak them (`Valentina` and `Andrés` for `es`), and requires every turn to start on its own line as `Name: what they say`. The rules are deliberately restrictive — short alternating turns, the second host asks what it means, every fact still from the findings, no chit-chat, no stage directions — because the failure mode of "make it conversational" is padding, and padding is what the listener is paying for in seconds.

**The labels are load-bearing, not decoration.** `app/services/dialogue.py` parses them to decide which voice says which line:

- `parse_turns` returns `[]` unless the script is a conversation *throughout*: two or more turns, exactly two distinct speakers, and no prose before the first label. Half a dialogue voiced as a dialogue is worse than none. The label pattern is narrow enough that `In other news:` and `9:30` are not speakers.
- `assign_voices` maps speakers to voices by **order of appearance**, not by name, so the writer's choice of names cannot break the mapping. Whoever speaks first gets the customer's own voice; the other gets `voices.co_host_key(...)`, which is simply the other voice in the same language (each language's catalogue is a pair).

**Synthesis.** `ai_platform.synthesize` is now a dispatcher: a script with turns is voiced one turn at a time by `_synthesize_one` and joined with `dialogue.concat_mp3` (the later parts' ID3/Xing containers stripped, the same way the episode file is built); anything else takes the single-voice path with its body unchanged. Word timestamps are offset by the running duration of the preceding turns, so the Player's highlighting stays in sync across speaker changes. **The return shape is identical either way, so no caller knows which happened** — `capsules._voice_one` was not touched.

**Cost is unchanged; request count is not.** ElevenLabs bills per character and the turns are the same characters as the whole script, so a two-host block costs what a one-host block costs. It does make one HTTP request per turn instead of one per block.

**When the model does not comply** — no labels in the script — `parse_turns` returns `[]`, the block is voiced by one voice, and the episode is still correct. That is a silent downgrade of something the customer explicitly chose, so `write_block` logs a warning naming the `request_id`.

## First episode: always now

`POST /api/onboarding/confirm` generates the first episode immediately, whatever delivery time was chosen. The daily schedule starts from the next occurrence of that time.

This used to branch on the clock: a delivery time more than 60 minutes away took a `scheduled` path and waited for `app.services.scheduler`'s ticker to create the job at T-60. For someone finishing onboarding at 11pm having picked 7am, that is an eight-hour wait before the app contains anything at all — on the screen where they decide whether the product does anything. The `scheduled` path is gone from this endpoint; `ConfirmationOut.path` is always `on_demand`. It costs one extra episode per customer, once.

## News feed

Backs the iOS Home news section (replaces `SampleNewsRepository`). News is **topic-keyed, not customer-keyed**: items are written once per topic and shared by every follower, so cost does not grow with follower count. Only read state is per customer.

**Tables** (`app/models/news.py`, created by `create_all`): `news_items` (topic_key, category, title, `summary` <= 110 chars (column `varchar(200)`), short_version, body, `sources` JSON `[{name,url}]`, image_hint, published_at, slot, cluster_id; index `(topic_key, published_at)`), `news_read_states` (unique `(cliente_id, news_id)`), `news_runs` (unique `(topic_key, run_date, slot)`, the idempotency record).

**Pipeline** (`app/services/news_pipeline.py`): research through `ai_platform.research_topic` (web_search + shared `findings_store`) -> cluster near-duplicate headlines -> drop stories already published for the topic in the last 3 days -> `ai_platform.write_news_items` (prompt `news_write` in the prompt registry, max 3 items) -> grounding check: every cited URL must come from the research, and an item with no source URL is never stored. Research uses Claude web search, not a licensed news API.

**The summary is a finished sentence, and it is not the headline again.** Two rules, because the summary is the only thing a scanning reader gets beyond the title:

- *It ends.* `clamp_summary` never appends an ellipsis. Over `SUMMARY_MAX` (110) it drops whole sentences from the end; only when the first sentence alone is too long does it cut inside one, preferring the last comma or semicolon over a bare word boundary, and it always closes with a full stop. The old behaviour — a hard 70-char cut plus `…` — made every card read like a headline that got truncated.
- *It adds something.* `news_write` (v2) is told the summary must carry the story forward from the title and never restate it. The pipeline checks: `title_similarity(title, summary) >= SUMMARY_ECHO_THRESHOLD` (0.7, looser than the 0.6 dedup threshold because a summary legitimately shares the headline's subject) falls back to the first sentence of `short_version`, which is written separately and opens on the next fact. If that also echoes, the item is dropped like any other shape failure.

The iOS row gives the summary three lines (`HomeNewsViews.swift`), sized so a 110-char sentence never clips.

**Slots (per customer timezone)**: the scheduler (`NEWS_SCHEDULER_ENABLED`, default on; `NEWS_MAX_TOPICS_PER_SLOT`, default 60 per `(date, slot)`) checks every 10 min. For each distinct follower timezone (`Profile.delivery_timezone`, an IANA name; a customer with no profile or an invalid zone counts as UTC) it finds the slot open in that zone's local time: `0500` (local 05:00-12:59) and `1300` (local 13:00-23:59); local 00:00-04:59 is quiet and schedules nothing. The unit of work stays `(topic_key, date, slot)` where `date` is the local date in the zone that opened the slot. Zones landing on the same `(date, slot)` are merged, so a topic followed by 50 customers in Bogota is researched once, and a topic followed in Bogota and Madrid runs once per distinct `(local date, slot)`, never per customer. A `(topic, date, slot)` runs once, so repeated ticks and restarts are safe. The first claim is the unique insert into `news_runs`; re-claims (a `failed` run after a 45 min backoff, or a `running` run stale for 30 min) are one atomic conditional `UPDATE ... RETURNING`, capped at 3 attempts per key, so two replicas never both run a slot and failures cannot loop on paid searches. A research parse failure is reported as `failed` and is never cached. `NEWS_SCHEDULER_ENABLED` is read at every tick (runtime kill switch) and `NEWS_DAILY_COST_CEILING_USD` (default 15) stops a slot once the day's recorded run cost reaches it. On demand: `POST /api/internal/news/run?topic=...&slot=0500|1300|adhoc&timezone=America/Bogota` (internal key, same as other internal routes; `timezone` picks the default slot and run date, UTC if omitted).

**Endpoints** (auth required; `/api` prefix):

| Method | Path | Notes |
|---|---|---|
| GET | `/news?day=YYYY-MM-DD&tz_offset_minutes=&cursor=&limit=&scope=followed\|all` | Last 7 days, newest first. Each item has `day` (calendar day in the caller's tz via `tz_offset_minutes`, e.g. -300 for Bogota; when the param is absent the stored profile timezone is used, UTC if none; `day=` filters in that same tz), `read_minutes` (body words / 200 wpm, min 1) and `read`. Matches followed topics or their categories. If nothing matches: `items: []` and `no_follow_match: true`; the app then calls `scope=all`. |
| GET | `/news/{id}` | One item. |
| PUT / DELETE | `/news/{id}/read` | Mark read / unread (idempotent). |
| POST | `/news/read-all` | Marks the visible feed read (falls back to everything if nothing matches). |

## Feedback and signals

Persists the iOS "Useful / Not quite" ratings (T-402). Code: `app/models/feedback.py`, `app/api/routes/feedback.py`; tables are created by `create_all` (no migration needed).

**Tables**: `feedback` (unique `(cliente_id, target_type, target_id)`, `rating` useful|not_quite, `reasons` JSON, `suggestion`, `effects` JSON, created_at/updated_at), `feedback_signals` (unique `(cliente_id, subject_type, subject_key)`; counters `useful, not_quite, too_long, too_short, not_relevant, needs_more_detail, too_technical, stop_topic` plus `score = useful - not_quite`), `problem_reports`.

**Targets**: `story` = a block id, `episode` = an episode id (both must belong to the caller or be shared; else 404), `news` = a news item id. Signal subjects: a story bumps its block's request, an episode bumps every request that has a block in it, a news item bumps its `topic_key`. Reasons are snake_case: `too_long, too_short, not_relevant, needs_more_detail, too_technical, stop_topic`.

| Method | Path | Notes |
|---|---|---|
| POST | `/feedback` | Body `{target_type, target_id, rating, reasons?, suggestion?}`. Returns `{removed, feedback}`. Upsert; useful and not_quite are exclusive (switching replaces). Sending the identical payload again toggles it OFF (row deleted, signal contribution reversed: `removed: true`). Same rating with different reasons/suggestion updates. Counters change in the same transaction (atomic upsert) and never go below zero. |
| GET | `/feedback?target_type=&target_ids=a,b,c` | Saved state for up to 100 ids; only the caller's rows. |
| POST | `/feedback/report` | `{target_type, target_id, text}` -> 201 `{id}`. |

**Generation wiring (minimal)**: `stop_topic` on a story pauses that story's request (status `paused`, same as the pause endpoint); toggling the feedback off or changing it resumes it only if feedback itself paused it. Nothing else changes generation, and no prompts were touched. **Follow-ups**: `too_long`/`too_short` could nudge `profiles.max_length_minutes` or a per-request depth hint, `not_relevant`/`needs_more_detail` could steer the request `structured.depth`, and news `stop_topic` could unfollow the topic; for now they are only stored in `feedback_signals` for the generator to read. Events: `feedback_submitted` (target_type, rating, reasons, has_suggestion, action created|updated|removed; never free text) and `problem_reported`.

## Audio capsules (Phase 1a)

Design: `docs/capsules-design.md` (rev 3, branch `docs/capsules-design`). Phase 1a is backend only and invisible to the shipped iOS build: `Episode.audio_url` is still one concatenated mp3, `blocks[]` still carries `start_s`/`end_s`, job statuses, Home banner states and `search.py`'s `ready iff audio_url` are unchanged.

- **A capsule is a `Block` with its own audio.** New columns: `blocks.audio_url`, `duration_s` (REAL length), `audio_status` (`pending|voiced|failed|blocked`; NULL = legacy row, counts as delivered), `voice_attempts`, `sequence`, and `episodes.playlist_version` (1 legacy, 2 built from capsules). All are in `COLUMNAS_ESPERADAS` with defaults safe for existing rows. Capsule files are `/media/capsule-<random uuid>.mp3`, never derived from user data. `word_timestamps` are capsule-relative, as before.
- **Failure isolation.** Each block is voiced separately (`app/services/capsules.py`). A failure marks only that capsule `failed` after `VOICE_MAX_ATTEMPTS` (3) tries with exponential backoff; the others stay voiced. The job stays `voicing` until the concatenated file exists, then `ready`; it fails only if no capsule could be voiced. Lifetime cap per capsule: `VOICE_MAX_TOTAL_ATTEMPTS` (6). Job-level re-voice (`_revoice_failed_job`) now voices only unvoiced capsules and is capped (`_MAX_REVOICE_ROUNDS`).
- **Concatenation.** Only voiced capsules go into the legacy file; `start_s`/`end_s` come from real durations (mp3 frame walk, else last word-alignment end, else 128 kbps byte estimate, else 150 wpm). The file and `audio_url` are written once with `published_at`, never rewritten. A capsule that fails keeps a zero-length span and is hidden from legacy `blocks[]`, Home banner blocks and search block matches.
- **Atomic claim.** Before every paid call a capsule is claimed with `UPDATE blocks SET audio_status='voicing', voice_attempts=voice_attempts+1, voicing_started_at=now WHERE <claimable> RETURNING`, committed before the provider is contacted, so overlapping requests/scheduler ticks never pay twice (`blocks.voicing_started_at` is the lease; a claim older than `VOICE_LEASE_S` is reclaimable). Job-level re-voice claims the failed job the same way. `voicing` capsules are hidden from legacy surfaces and are not "delivered".
- **Retry policy.** 4xx (except 408/409/425/429) is not retried; two consecutive capsules that exhaust their tries end the pass; a timeout writes an estimated-cost `AICall` row so the budget sees possibly-billed calls.
- **Late retry (flag, default OFF).** `CAPSULE_LATE_REVOICE_ENABLED=1` lets a failed/blocked capsule of a published episode get one more try per `run_generation` poll (one capsule per call, backoff `LATE_REVOICE_BACKOFF_S` x tries, lifetime cap, only while the guard allows). It gets its own audio (playlist only); the published file is untouched. A late capsule is outside the file the shipped client plays, so it is never marked answered/told. Keep it OFF until the Phase 1b iOS client ships.
- **Budget.** Every capsule goes through `ai_platform.synthesize`, which calls `guard_paid_call`. A refusal marks the current and remaining capsules `blocked` (not an attempt, no retry loop); capsules already voiced still publish. Nothing voiced means the existing failed job with the stable `budget_exceeded`/`ai_paused` code.
- **Continuity.** `told_log` counts only legacy (NULL) or `voiced` blocks. One-off requests are marked fulfilled (and `request_answered` emitted) only when their capsule is delivered.
- **New endpoint** `GET /api/generation/episodes/{id}/playlist` (own episodes only, 404 otherwise, works before publish): `{episode_id, playlist_version, published, audio_url, items:[{block_id, request_id, sequence, title, summary, duration_s, audio_url, audio_status, start_s, end_s}]}`. `audio_status` also has `legacy` (audio only inside the episode file). `start_s`/`end_s` are null for capsules not in the concatenated file. `GET /episodes/{id}` only gains `playlist_version`.
- **Not in 1a:** the 3 h research-age rule (design 3.1), `episode_items`, intro/transitions, priority ordering, `POST /blocks/{id}/voice`, retention of per-capsule files, deleting media files on account deletion.
- **Tests:** `backend/tests/test_capsules.py`, `test_capsule_migration.py` (fakes only; the migration test drops the new columns from a legacy-populated DB and runs `ejecutar_migraciones`). Still manual: real mp3 concatenation drift and real ElevenLabs durations.

## Discovery audio and news<->capsule link (capsules Phase 2)

Design: `docs/capsules-design.md` rev 3 sections 8.2/9 and `docs/cx-decisions.md`. All additive; the shipped iOS build ignores the new fields.

**Endpoints** (auth required, 401 otherwise; 404 unknown item)
- `POST /api/news/{id}/audio` body `{"voice": "<key>"}` optional. Voices the item's own text (title + short_version) once per (item, voice) and shares the file. The voice must be in the allowlist of the language the ITEM is written in (else 422, `code: voice_not_allowed`); default is the profile voice if allowed there, else that language's default voice.
- `GET /api/news/{id}/audio?voice=` status/url only. Never spends, never starts anything. Use it to poll.
- Response (both): `{news_id, status, url, duration_s, voice, language, code, message, retry_after_s}`.

**Status contract.** HTTP 200 unless voicing; every "not now" is a body state, not an HTTP error.
- `voiced` (200): play `url` (mp3, random file name). Free and unlimited for everyone, no guards.
- `voicing` (202): being made. Poll `GET` every `retry_after_s` (3 s). The paid call runs in a background task, so the POST returns immediately; typical voicing takes a few seconds. One voicing per (item, voice) no matter how many users tap at once (atomic claim).
- `failed` (200): `code: discovery_failed`, localized `message`. `retry_after_s` = seconds until a new POST may retry: 45 min backoff between tries, and after 3 failed attempts a 24 h pause (then the row is tried afresh). A POST inside the wait does not spend.
- `blocked` (200): nothing was started. `code` is one of `discovery_rate_limited` (default 10 new voicings per user per UTC day), `discovery_too_old` (item older than 48 h and not voiced yet), `discovery_ceiling` (platform discovery spend of the UTC day reached $10), `ai_paused` (global kill switch). `message` is localized (es/en by the caller's language).
- `none` (GET only): nothing voiced yet; a POST would start it.

**News fields** (`GET /api/news`, `GET /api/news/{id}`, `GET /api/home` news page; both optional, `null` when absent)
- `audio`: `{status, url, duration_s, voice, ...}` for the caller's voice, present only when a row exists (voicing/voiced/failed/blocked). No spend.
- `related_capsule`: `{episode_id, block_id, audio_status, audio_url}`: the caller's OWN capsule (published episode, last 2 days) on the same topic. Matching is the request's structured `topic` normalised like `findings_store.normalize` against the item's `topic_key`; a secondary hint is another item of the same `cluster_id`. A miss gives `null` (no guessing). `audio_status` is `voiced|voicing|pending|failed|blocked`, or `legacy` (the block is only inside the episode file: play the episode at that block's offset). `audio_url` is present when the capsule has its own file. Client rule: `related_capsule` set -> play/jump to it; else Listen = `POST /news/{id}/audio`, poll, play.
- Both are computed with a constant number of queries per page (no N+1).
- `listen_source` ("capsule" | "discovery") and `listen_capsule_ready` (bool): draw the Listen button from these. `capsule` only when `related_capsule.audio_status` is `voiced`: play it. In every other case (no related capsule, or it is failed/blocked/pending/voicing/legacy) it is `discovery`: `POST /news/{id}/audio`, poll, play.
- `blocked` also has `discovery_busy` (too many voicings in flight platform-wide; retry in a minute). Spend is reserved when a voicing starts, so the $10 daily ceiling is a bound (at most one item over). Voices that map to the same provider voice share one audio (paid once); the API still echoes the voice key.

**`GET /api/home?include_news=false`** returns `news: null` and skips the news queries, for the 10-second polls. Default true.

**Server config (env):** `DISCOVERY_DAILY_CEILING_USD` (10), `DISCOVERY_MAX_VOICINGS_PER_USER_DAY` (10), `DISCOVERY_ITEM_MAX_AGE_HOURS` (48). Kill switch `AI_GLOBAL_KILL_SWITCH` applies. Spend is attributed to `DISCOVERY_SENTINEL` (`UUID(int=2)`), a distinct branch of `ai_platform.guard_paid_call` (kill switch + ceiling summed from the committed `discovery_voicing_log.cost`), not the news sentinel and not a customer.

**Data.** New tables via `create_all` (no new column on an existing table, nothing in `COLUMNAS_ESPERADAS`): `news_item_audio` (shared, no user data, unique (news_item_id, voice_key), lease 8 min, attempts cap 3) and `discovery_voicing_log` (customer_id, news_item_id, voice_key, cost, created_at: rate-limit counter and spend ledger). Account export lists the caller's `discovery_voicings`; deletion sets the ledger's `customer_id` to NULL (the cost stays so the ceiling is honest); shared audio is not deleted.

**Tests:** `backend/tests/test_discovery.py` (fakes only).

## Capsules and two-host episodes

A two-host ("dialogue") block is still ONE block and therefore ONE capsule. The
script holds `Name: line` turns; `ai_platform.synthesize` voices it turn by
turn (host voice, then its co-host, one request per turn) and returns the same
`(mp3, cost, word_timestamps)` tuple as a one-voice script, with timestamps
shifted by the real duration of the turns before. Capsule voicing
(`capsules._voice_one`) only calls `synthesize`, so nothing changes for it:
the claim, lease token and attempt counting wrap the whole block; `duration_s`
comes from the probed mp3 of the concatenated block (`real_duration_s`), and
timestamps stay capsule-relative; `audio_url` is written once; the
concatenated legacy file still joins capsule audio with the same
`strip_mp3_container`. Invariants hold. Discovery audio reads one item with ONE
voice (the item language's voice), unchanged.

Risks for the Phase 1b iOS queue (documented, not redesigned):
- A capsule can contain two speakers. `Block.script` keeps the `Name:` labels,
  so any UI that shows the capsule text/transcript should strip or style them.
- Word timestamps do not mark speaker changes; highlighting works, speaker
  attribution is not available.
- Voicing cost and latency scale with the number of turns (N provider calls per
  capsule). A capsule failing or being blocked mid-dialogue leaves earlier
  turns paid (AICall rows exist) but `VoicingOutcome.spent` is not incremented,
  and a retry pays those turns again.
- Duration is only known after voicing; dialogue pauses/overlaps are not
  modelled, so the queue must use `duration_s`, never a words-per-minute guess.

## Suggested next steps

**Status as of 2026-11-11, after the autonomous backend session.** Everything
is merged and nothing is open: #42 (test suite repair), #43 (voicing failures +
pool), #44 (signup error messages), #45 (findings store), #46 (timestamp
correctness), #47 / #50 / #53 (these docs), #48 (re-voice), #49 (continuity),
#51 (cache-savings metric), #52 (consent prompt removed from onboarding), #54
(model-call resilience) and #55 (the three onboarding-chat bugs). #41 was
superseded by #43 and is closed. `main` is green — 94 tests.

Two things to know about that merge, because both cost time and will recur.
Deleting a base branch on GitHub **closes** the stacked PR above it rather than
re-pointing it, and a closed PR cannot be re-based or reopened while its base
branch is gone — #43 had to be recovered by pushing the deleted branch back.
Retarget every PR in a stack to `main` *first*, then merge bottom-up. And two
docs branches that each appended a section at the same point in this README
merged cleanly against `main` individually and conflicted the moment the first
one landed; the resolution keeps both, in the order the work happened.

Blocked on the founder, not on code:

- **ElevenLabs credits.** Nothing produces audio until the plan is topped up.
  Every code path around voicing is now correct and tested, and not one real
  episode has been verified end to end, because none can be.
- **An Anthropic key usable locally.** The 64% routing saving is measured on
  price, not on quality: no Haiku-written block has ever been compared against
  an Opus one. That number should not be trusted until someone checks the
  writing did not get worse.
- **`INTERNAL_DASHBOARD_KEY` in Railway Variables.** Until it is set, Home's
  "For you" and "Explore" shelves render nothing in production — the pipeline
  and the seeds exist, the content does not.
- **A Voyage AI key**, for the semantic index (item 6 below).

Code work, highest value first:

- **Aware UTC at all 31 `utcnow()` call sites.** PR #46 makes the naive
  convention correct from one place; this removes the hazard rather than
  containing it. See "The findings store, and the two bugs found building it".
- **Get generation off the request path.** `POST /generation/run` still awaits
  the whole pipeline inline, holding a DB connection for ~40s; the iOS client
  carries a 300s timeout and a spinner to match. PR #43's pool sizing is a
  stopgap for the symptom. The real fix is a job queue plus client polling, and
  it changes an API contract the shipped app depends on, so it needs the app
  rebuilt in the same change. Onboarding already does this correctly (PR #31's
  `_trigger_first_episode_in_background`) and is the pattern to copy.
- ~~**A re-voice path.**~~ **Done** (PR #48). A failed voicing retries from the
  stored scripts without paying for research again. See "Recovery and
  continuity" above.
- ~~**Continuity between episodes.**~~ **Done** (PR #49). The writer now
  receives what this listener was already told and writes today's block as the
  next instalment. See "Recovery and continuity" above.


1. ~~Finish the free-text-interests worktree~~ — **done**, rebuilt directly against
   `main` and verified against production. See "Free-text AI-categorized interests"
   above.
2. ~~Verify the ElevenLabs `with-timestamps` integration against a real live call~~ —
   **done**. See "Episode Generator scope" above.
3. ~~Fix the session-expiry gap~~ — **done**. `APIClient` posts `.sessionExpired` on
   any 401; `SessionStore` observes it and clears itself. Unverified by an actual
   Xcode build (no macOS access this session) — build-check before shipping.
4. ~~Merge PR #27, close #23–#26~~ — **already done** (verified via the GitHub API,
   see "Mobile app (iOS)" above) — nothing left to do here.
5. **Build-verify this session's iOS changes on a real Mac** — the free-text-interests
   UI and the session-expiry fix were both written without Xcode access; a clean
   `xcodebuild ... build` plus a Simulator smoke test (type "Arsenal FC" into
   Interests, confirm the real category comes back; force a 401 — e.g. log out
   server-side via another client — and confirm the app routes to Login) hasn't
   happened yet.
6. **The AI Platform's shared semantic index** — the prompt registry is now built (see
   "AI Platform scope" above); the semantic index is the one remaining AI Platform
   piece, and it's the real blocker for novelty judgment, Search & AI's Q&A, and
   Home's suggestions.
   **Embeddings provider decided: Voyage AI** (voyage-3.5 — chosen for meaningfully
   better retrieval quality than OpenAI's text-embedding-3-large on real benchmarks,
   less than half the price at $0.06/1M tokens, and a longer 32K-token context window
   that comfortably fits a full block transcript without chunking). **Not yet set
   up as of this writing** — the founder needs to create a Voyage AI account and
   API key (same pattern as the existing Anthropic/ElevenLabs keys) before this can
   be built; founder said tomorrow. Once that key exists, this becomes buildable:
   wire it into the AI Platform, build the embedding/indexing step for
   episodes+blocks, and the shared semantic index itself.
7. **Populate the shared inventory in production — currently EMPTY, so Home's
   "For you" and "Explore" shelves render nothing.** The pipeline, the seed list
   and Home's shelves are all built; production simply has zero shared episodes,
   and `INTERNAL_DASHBOARD_KEY` is unset on Railway (the route answers 503, and
   the gate fails closed by design). To fill it: set `INTERNAL_DASHBOARD_KEY` to
   a long random value in Railway Variables, then per tag (each is ~1 min and
   ~$0.5 of Claude + ElevenLabs; running all tags in one call can outlive an
   HTTP timeout, hence the `tag` param):
   `curl -X POST "$BASE/api/internal/generate-shared-inventory?tag=technology"
   -H "X-Internal-Dashboard-Key: <the key>"`. Tags are the `tag` values in
   `app/data/shared_inventory_seeds.json`. Note `app/api/deps.py` defines
   `require_internal_dashboard_key` twice (two merged branches); the second
   definition shadows the first, so the header is `X-Internal-Dashboard-Key` —
   worth deleting the dead first copy. The seed content itself is still a
   placeholder, not team-curated (see "Shared inventory" above).
7b. ~~Guided, voice-led onboarding in the iOS app~~ — **built** (2026-09-21), see
   "Onboarding (iOS)" below. **Not yet seen on a device** — the mic/speech pieces
   specifically need one (Simulator has no real microphone input).
7c. **UI localization.** Every string in the iOS app is hardcoded English while
   the founder and customers are Spanish-speaking (`Cliente.idioma` defaults to
   `es`); the backend already localizes catalogue labels and suggestions.
8. **Google/Apple OAuth for real** — the login screen's Google Sign-In button is
   currently a visual stub. Needs the founder to create an OAuth client ID in
   Google Cloud Console, and separately enroll in the Apple Developer Program
   ($99/yr — also required for push notifications and real-device testing, not
   just Sign in with Apple). Neither can be done by an agent; both need the
   founder's own accounts.
9. **Push notifications** — blocked on the Apple Developer Program enrollment above
   (APNs) plus, for Android later, Firebase Cloud Messaging.
10. **Wire refine/follow-up/rating actions** in the Player screen to the backend
    endpoints that already exist.
11. **Two low-urgency cleanups from an earlier review**: Home's "currently playing"
    highlight disappears when playback is paused mid-block (cosmetic only), and
    `Features/Home/PlayerListView.swift` is now dead code since the Player tab no
    longer exists (safe to delete).

Done as of 2026-09-21: guided, voice-led Onboarding built for iOS — the app had no
onboarding at all before this (signup dropped straight into the tab bar), which was
the real cause behind "it's just text" feedback. 8-step resumable flow, on-device
speech narration (prompts read aloud) and dictation (the free-text request field),
per-interest curated suggestions for anyone unsure what to ask. See "Onboarding
(iOS)" above for the full breakdown, including two Swift 6 build errors hit and
fixed via the CI sideload workflow. Not yet run on a real device — the mic/speech
pieces specifically need one.

Done as of 2026-09-19 (evening, after the first real-device build): Home redesigned
(dark-first, generated cover art, topic grid, hero card, shelves, tinted floating mini
player). The founder's two complaints had real causes beyond styling: (1) the floating
player only rendered once TODAY's episode existed, and a fresh account never got one —
the backend maps "no job yet today" to banner `making` with no ETA, so Home said
"being put together" while nothing was, and the only "Generate now" button lived in
another banner state; Home now offers it whenever `making` has no ETA, polls while a job
runs, and loads today's (else the latest past) episode into the shared player, paused,
so the mini player is present from the first moment there's anything to play.
(2) `URLSession`'s 60s default timeout made "generate now" report failure while the
server was fine — `runGeneration` now uses 300s. Backend: `GET
/generation/episodes/{id}` (own or shared episodes, else 404 — verified a second
customer gets 404 for someone else's episode), `HomeOut.explore`, `episode_id` on the
banner and Recent, `tag` on shared items, optional `tag` param on
`/internal/generate-shared-inventory`. Compile-verified by the GitHub Actions sideload
build (green); NOT yet seen on a device. See items 7/7b/7c above for what remains.

Done as of 2026-09-19: PR #27 merge + #23-26 cleanup confirmed complete; free-text
AI-categorized interests rebuilt against `main` and verified live (both founder test
cases); ElevenLabs word-level timestamps verified against a real live call; the
session-expiry-doesn't-route-to-Login gap fixed. All four unverified by an actual
Xcode build — see item 5 above.

Done as of 2026-09-18: ElevenLabs TTS verified working end-to-end in production; audio
storage moved to a durable Railway volume; Episode Generator scheduled path and
idempotency built (see "Episode Generator scope" above); real audio engine + real
transcript timestamps wired into the Player screen (#22); tab-bar architecture fixed
and real Home/Search/Interests wired end-to-end, live-verified, with a re-entrancy
bug caught and fixed (#27).

## iOS redesign — status after the first Simulator run (2026-11-11)

The app was rebuilt to the design on branch `feat/redesign` (PR #40), which
integrated #37–#39. **PR #40 states plainly: "Nothing has been run on a device
or simulator."** It has now been run, against production, and this section is
what that turned up plus the work done since.

**The source of truth is the clickable prototype** — `Main.dc.html` in the
Design canvas, 66 scenes behind `startScreen` / `homeState` / `profileStyle`
props. The deck slides and the per-screen review frames in the same canvas are
older and were not used. The frames are thin wrappers that import `Main` with a
`scene` name, so they render the prototype but their annotations can lag it.

Tabs are **Home, Interests, Profile**; Settings lives inside Profile. Profile
ships as **option A** (the canvas offers A/B/C; B and C were never built).

### What running it found, that reading it did not

**The tab bar was the system accent — blue.** Nothing ever set a tint, so the
one control always on screen was not the brand colour.

**Tab switching often needed two taps.** The mini player was a `ZStack` overlay
with `.padding(.bottom, 50)` commented "clears the system tab bar". It does
not: an overlay floats over the bar's *hit area*, so taps near its top edge were
swallowed. This was the "transitions don't feel native" complaint, and it was a
hit-testing bug rather than an animation one.

**Every screen guessed the bar's height separately** — ContentView 50, HomeView
96, PlayerListView 110, SettingsView and ProfileComponents 140, NewsDetailView
96. Six guesses at one layout, so content clipped behind the bar on every tab.

Both are the platform's job now. On iOS 26+ the mini player sits in
**`tabViewBottomAccessory`**, the API Music and Podcasts use: it supplies the
glass, places the player above the bar, morphs it with the bar, leaves the bar's
hit area alone, and removes its height from every tab's safe area so no screen
needs to know it exists. Before iOS 26 there is no accessory slot, so a bottom
`safeAreaInset` gives the same layout against the classic opaque bar
(`MiniPlayerHost` in `ContentView.swift`). Every magic number is gone, and
`MiniPlayerView` grew a `drawsOwnChrome` flag because the system draws the
surface in the accessory and our card on top of it was a panel inside a panel.

**This is a deliberate deviation from the prototype**, and the one place the two
disagree: the prototype draws a classic full-width 83pt bar, because it is a web
page. On iOS 26 the floating Liquid Glass bar *is* the native control, and the
brief was not to lose the native feel. The prototype's bar is an approximation
of a native tab bar; the native one is the better realisation of the same intent.

### Screens brought to the prototype

**Login.** The three-row promises card is gone. The prototype has one line — "A
short daily audio episode about only what you follow." — and an episode drawn in
the accent colour: a filled play circle, "Your episode" against "7:00 AM · 8
min", and a 32-bar waveform at the prototype's exact heights, the first 11 solid
and the rest at 35%. It is an episode part-way through, not a live meter, so it
does not animate, and it is hidden from VoiceOver because the line above says the
same thing. The card had pushed the sign-in form below the fold; it fits on one
screen now. "Continue with Apple" removed — the prototype offers Google only.

**Home** is the greeting, one state card, and the news by day. Two sections were
removed because the prototype does not have them: "Your Lucaku" (delivery time
and topics — Interests is a tab now, so this was a second, lesser copy of it on
the screen you see most) and "Previous episodes" (history is in Profile, as a
list rather than a shelf you scroll sideways past the news).

**Interests** was the furthest off. Its own file comment admitted "the overall
direction is still under review, spec alternatives A-D"; the prototype settled
it. It was a library browser — search field, "Your topics" gradient tiles,
"Suggested for you", "Browse all", "Recently removed". It is now an extension of
the onboarding chat:

1. **Your episode as four tiles** — ready at, length, style, voice. These four
   decide what arrives tomorrow, so they sit above what you follow. Time opens a
   wheel; the rest are inline menus, one tap each.
2. **You follow, grouped by category**, as chips in one card. Edit makes them
   removable; removing offers Undo. A category followed wholesale shows one muted
   "Top stories" chip rather than repeating its own name underneath itself, and
   only counts when it has no questions of its own.
3. **Lucaku docked above the tab bar** — the composer with mic, in the screen's
   own bottom safe area so it sits above the mini player without either knowing
   about the other.

Browsing a catalogue was the old model; telling Lucaku what you want in words
replaced it. `voiceId` is new on `InterestsViewModel` (the backend already had
the field) and reports the first catalogue voice when nothing is stored, which is
what the generator actually uses — "Default" named a voice nobody could identify.

**Profile** (option A) already matched: identity, history, Downloads, three drill
rows with the prototype's own subtitle formats, centred sign out.

**Notifications** was a settings page with a short list under it. The prototype
inverts that — the screen *is* the inbox, and what you get notified about sits
behind one row at the bottom (`ProfileNotificationSettingsPage`). Filter pills
All / Episodes / Your topics / Updates; "You're all caught up" when nothing is
unread; "Nothing here yet" when a *filter* hides everything, which is a different
sentence for a different situation and was previously collapsed into one empty
state; "Mark all as read" only when the current filter has unread in it.

**Now Playing** gained the prototype's "Episode options" panel: the speed row
with its "Tap to reset to 1×" hint, five speed pills, download, share, and the
line that sends rating back to Useful / Not quite so there is one place for
feedback instead of two.

**Article** gained the share button its top bar was missing and "More from
today" at the foot, so finishing a story offers the next instead of a dead end.
That needed the navigation fixed first: Home used
`.navigationDestination(item:)`, a single slot, so a story opened from inside
another would have replaced the one you were reading. It is value-based on a
`NavigationPath` now.

**Share sheet** gained Save to Files.

### Onboarding: the country is a variable now

The `local` category was named **"Colombia & your city"** — a label nobody
outside Colombia can use — and the lists under it carried Ecopetrol, CDTs,
Millonarios, Karol G and "Colombian president". The same label was in Interests'
fallback map and Home's category names.

The fix is **not** to make it generic. The backend's own clarity screen rejects
vague requests — "How did my favourite team do?" comes back asking which team —
so generic suggestions produce requests that fail a step later. Instead:

- Category names are place-neutral: **"Local news"**, **"World"**.
- Only the four categories that genuinely depend on where you are read from
  `OnboardingPlace`: local, politics, markets, sports. Technology, science,
  health, climate, culture and lifestyle are the same everywhere and were never
  the problem.
- Tables for Colombia, Mexico, Spain, the United States and Argentina. Anywhere
  else still works: `generic` templates the same shapes off the country's own
  name, so the app is not broken in a market nobody has thought about yet.
- **"World" leaves out the country you are in.** Where you live is Local news.
- The place comes from **the device region, not a new question.** Onboarding has
  enough steps, the region is right for almost everyone, and Interests changes any
  of it afterwards in a sentence.
- Free-text guessing matches the listener's own country and cities first, so
  "Medellín" lands in Local news for a Colombian and "Guadalajara" does for
  someone in Mexico.

Colombia stays the fallback when the region is unknown — first market, and a
better default than a template for an app shipping in Spanish.

### Still open on the front end

- **The onboarding chat script** still differs from the prototype's wording. The
  category and suggestion *data* is fixed; the dialogue is not.
- **Profile options B and C** (Netflix- and Spotify-style) were never built.
- **The flat Settings screen** in the prototype (`Plan`, `Downloads & playback`,
  `Audio quality`, `Data & Privacy`, `Help & about`, `Save Changes`) is not
  built, because option A reaches those through its three grouped pages instead.
  If Profile ever moves to option B, that screen becomes real work.
- **Episode options has no trigger in the prototype.** It defines `openTuning`
  and never references it in markup, so the panel is only reachable there via the
  `np-tuning` scene. The ellipsis in the player's top bar is this app's choice —
  the conventional iOS spot for per-item options. **Worth confirming the
  placement.**
- Nothing has been run on a **real device** this round; the Simulator has no
  microphone, so the mic paths in onboarding and Interests remain untested
  anywhere.

### Still true from before

- **Design tokens:** `DesignSystem/LucakuColor.swift`, `StatusBarFade.swift`
  (`StatusBarFadeAnchor` + `.statusBarFade()`), `FlowLayout.swift`. Shared
  feedback UI in `Features/Feedback/`.
- **Brand rule:** the accent is for the wordmark dot, the primary action and the
  spoken word. Everything else is neutral (`textPrimary` / `fill`).
- **TODO(backend):** Home news uses a sample repository (no news endpoint);
  share links, feedback, downloads and ratings are local stubs; Google/Apple
  sign-in are visual only; forgot password confirms locally; the chosen voice is
  not sent.
- **CI:** `.github/workflows/ios-sideload-build.yml` runs on `macos-15` and
  produces the unsigned `.ipa` for Sideloadly.
- **Onboarding** ends straight at Home and submits notifications as off; push
  permission is requested from the Profile toggle.

### How to work against the prototype cheaply

The prototype is one 304KB file and the app is ~8,000 lines of Swift, so reading
both into a model's context is the expensive way to do this. What worked:
extract the prototype's markup to disk, split it by its own section comments,
strip inline styles, and diff the *literal UI strings* against the Swift source
by script. That finds divergence in seconds and costs almost nothing. Screenshots
at 26–32% scale are enough to judge layout. Scripts are disposable; the method
is what to keep.

Two traps when reading a string diff: Material Symbols icon names
(`ios_share`, `fast_forward`, `content_copy`) never match because the app uses SF
Symbols, and Swift escapes (`\u{00D7}` for ×) hide literals that are really there.

## CX review (2026-12-15)

Two passes over the real app in the Simulator against production -- signup, the
whole onboarding conversation, Home, Interests, Profile, and an episode end to
end. Not a code read.

- `docs/cx-assessment-2026-12-15.md` -- the assessment, with what was verified
  working and why each problem matters.
- `docs/cx-changes-backlog.md` -- every change the two passes produced, 19
  items, prioritised, with status.

Confirmed working during the review: the full pipeline ran in production and the
episode played back, which settles that **ElevenLabs is funded and working** --
the last unverified dependency. Account deletion and data export are correctly
implemented.

Two items are already fixed:

**Home now says when the feed is not yours.** The backend answers
`no_follow_match` and the app re-asks for `scope=all`; that fallback was silent,
so stories picked for nobody in particular appeared under the heading "Your
news". `APINewsRepository` computed the flag, used it to choose the scope and
discarded it. It is now carried through to the UI, which reads "Today's news"
and names the topics it found nothing on. `NewsStore` keeps the customer's topic
labels for that message, not just the categories inferred from them.

**The onboarding avatar is recognisable again.** It drew the accent dot in
`accent` on a circle filled with `primaryFill`, and `primaryFill` *is* `accent`
-- the dot was invisible, leaving a bare "l" that reads as a capital I.

The largest open item is the one this section's neighbour already decided:
the language setting is documented as driving the app UI, and the backend
implements that, but the iOS app has no localisation at all -- no `.strings`,
no `NSLocalizedString`, 321 hardcoded English literals, and no Spanish
onboarding copy. A Spanish-defaulted customer is onboarded in English. See
item 13 of the backlog.

## Language (es/en)

**Decision:** one language setting per customer drives the app UI, the audio voice,
the episode script, the news and every server-originated message. Both `es` and
`en` are offered for everything. (A separate audio language may come later; the
old "UI is English only" rule is superseded.)

### Audit (before this change)
- `Cliente.idioma` (default `es`, signup accepts `es|en`) was the source of truth; `Profile.language`
  mirrored it and `PATCH /profile` wrote both. The generator read `Profile.language`, others read `Cliente.idioma`.
- Onboarding labels and seed suggestions already followed `idioma` (`onboarding_seeds.json` has `_es/_en`).
- Episode scripts: `write_block(language)` was already language-aware; research is English and shared by design.
- **Hardcoded / inconsistent:** news was English only (`write_news_items(language="en")`, no `language` column,
  `NewsRun` key had no language); shared inventory (Home samples) was always generated by an `es` system customer,
  so English users saw Spanish samples; `Profile.voice_id` was free text, never validated, and the app sends logical ids
  ("valentina") that ElevenLabs does not know; the ElevenLabs default voice ignored language; English-only server texts:
  429 `budget_exceeded`, 503 `ai_paused`, model-unavailable 503, Profile PATCH "applies from next episode" messages,
  onboarding confirm message, Home suggestion `reason` ("Because you follow", "Explore"), refine "Applied from tomorrow.",
  request validation errors, `structure_request` `rejected_reason` (model text). Feedback reasons are codes (language-neutral).
- No intro/outro/transition scripts exist yet (only durations); when added they must use `language_for` + the catalog.
- `eleven_multilingual_v2` speaks both languages, so no model change is needed.

### Server design
- `app/core/i18n.py`: `language_for(cliente | profile | str)` -> `"es"|"en"` (default `es`, allowlist, region suffix tolerated),
  `validate_language`, and the message catalog `msg(code, language, **fmt)` (es/en).
  `Cliente.idioma` is the single source of truth; `PATCH /profile` updates it and `Profile.language` together.
- **News per language.** `news_items.language` and `news_runs.language` (migrated, default `en` for existing rows);
  run key is `(topic_key, date, slot, language)`. The scheduler writes only the languages that have followers of the
  topic; research is called **once per topic** whatever the languages (only the cheap write step runs per language).
  Internal `POST /internal/news/run?languages=en,es`.
- **Voices.** `app/core/voices.py`: allowlist per language, logical keys (`valentina`, `andres`; English keys are
  PLACEHOLDERS `en_voice_female_1`, `en_voice_male_1`). Real ElevenLabs ids come from env
  `ELEVENLABS_VOICE_ID_<KEY>` (e.g. `ELEVENLABS_VOICE_ID_VALENTINA`); while unset the key resolves to the account's default voice
  (previous behaviour). Profile PUT/PATCH reject other values (422 `voice_not_allowed`), except `null` and the value already stored.
- **Shared inventory.** English samples: `POST /internal/generate-shared-inventory?language=en` (seeds have `seed_request_text_en`).

### Contract for the iOS developer
- **Switch language:** `PATCH /api/profile {"language": "es"|"en"}` (422 on anything else). Effect is immediate for news,
  messages and onboarding text; episodes from the next generation. If the stored voice belongs to the other language it is reset
  to `null` (default of the new language) and a message says so. `GET /api/auth/me` and `GET /api/profile` return the language.
- **Voices:** `GET/PUT/PATCH /api/profile` now include `available_voices: [{id,label,detail,language}]` for the customer's language;
  send one of those `id`s as `voice_id` (or null). Do not send free text.
- **News:** `GET /api/news` and `GET /api/home` (`news`) return items in the caller's language. Additive fields: `language`
  (language of the items served) and `language_fallback` (true = nothing exists yet in the caller's language, the other one is served);
  each item has `language`. Single-item `GET /api/news/{id}` returns the item as stored.
- **Home samples** (`shared_inventory`, `explore`): the caller's language when available, else any; each has `language`;
  `reason` is localized server-side.
- **Server-localized (es/en by customer language):** `detail` + new `message` on 429 `budget_exceeded`, 503 `ai_paused`,
  503 `model_unavailable` (new `code`); `failure_message` next to `failure_code` on jobs; `PATCH /profile` `messages`;
  onboarding `POST /onboarding/confirm` `message`; onboarding interest labels/suggestions; request "too short" and refine message;
  Home `reason`. Unauthenticated errors use the `Accept-Language` header, else `es`.
- **Client-side (iOS must localize):** all static UI strings, weekday/date formatting, enum/code labels (`state`, `style`,
  feedback reasons, news categories, `failure_code`), the voice `label` fallback, plain 4xx `detail` texts not listed above
  (404s, validation), and user-written request text (stays as typed).
- Episode/news content: scripts and news are written in the customer's language; research sources stay in whatever language they publish.

### Open questions for the founder
Real ElevenLabs voice ids/names for both languages; whether existing English-only news should be kept for Spanish users
(today it is served as a flagged fallback until Spanish items exist); whether to generate English shared inventory now (extra cost per tag per day);
when to split audio language from UI language.

### Language (es/en): the iOS half (2026-12-15)

The decision above was only ever implemented server-side. The app had **no
localisation at all** -- no `.strings`, no `.xcstrings`, no `NSLocalizedString`,
321 hardcoded English literals, and an onboarding conversation with no Spanish
in it. Since `Cliente.idioma` defaults to `es`, the typical customer got
Spanish audio and Spanish news wrapped in an English app, and was onboarded
entirely in English. That is now done.

**How it works.** `DesignSystem/LucakuLanguage.swift` swaps the class of
`Bundle.main` so `localizedString(forKey:value:table:)` reads from the chosen
`.lproj`. Every lookup funnels through that one method, so hundreds of existing
`Text("…")` call sites localise untouched, and the language follows the
customer's setting rather than the phone's. `.environment(\.locale,)` was
rejected: it governs formatting, and whether it also redirects
`LocalizedStringKey` lookup has varied between SwiftUI releases.

`Localizable.xcstrings` holds 217 keys. The key *is* the English string, so
anything untranslated falls back to English rather than showing a raw key --
which makes partial coverage safe.

**Which language.** Spanish phone → Spanish; English phone → English;
**anything else → English** (a Brazilian customer should not land in Spanish).
`LucakuLanguage.deviceDefault` is the single rule, used both for the interface
and for the `idioma` sent at signup, so the two cannot drift. A choice made in
Profile overrides the phone permanently, and is applied only after the server
confirms the save.

**Three things that do not localise, by design:**
- The customer's own words (`userSays(raw:)`) -- already in their language.
- Backend-localized messages (`say(raw:)`) -- the server did it.
- `OnboardingCategories.Spec.label` -- it travels to the backend as `category`
  and is matched against English names there. `displayLabel` is the screen
  half.

**Gotcha worth remembering:** Swift maps an `Int` interpolation to `%lld`, not
`%@`. Getting the specifier wrong means the key never matches at runtime and
the string silently stays English. Three keys shipped wrong this way before
being caught on screen.

### "Local news" is now named for the country

"Local" never said local to *what* -- someone in Bogotá could read it as their
city, their department or the country, and those are three different products.
The category is now `<Country> news` / `Noticias de <País>`, from
`OnboardingPlace.current.localCategoryLabel`, with the country name itself
localised (`Estados Unidos`, not `United States`, in a Spanish interface).
Onboarding and Home share the one accessor so the same feed cannot end up with
two names. The wire value stays `"Local news"`.

### Episode length is a ceiling, not a promise

`maxLengthMinutes` is a maximum, and the UI showed it as a flat "10 min". On a
quiet day the pipeline has two minutes of material, so Profile read
"Length: 10 min" directly above a card stamped "2 min" -- which looks like the
app failed rather than like the news was thin. Every *setting* now reads
"Up to 10 min", and onboarding asks how long it should be "at most … a ceiling,
not a target". Real episode durations (`ProfileComponents.minutesLabel`,
`HomeComponents.minutes`) stay flat numbers -- those are measurements.

### Onboarding: pick the areas, then say it in your own words (2026-12-18)

Onboarding used to open with an empty question -- "What do you want to follow?"
-- and a **Guide me** button for anyone who stalled. Inside each category it
then offered six tappable chips. Both halves are gone.

**The opening.** Everyone now gets the same first screen: the greeting, then
the 12 categories, then **Continue with N**. Guide me asked the customer to
self-assess ("do I know what I want?") before they had seen a single thing we
cover, and almost nobody arrives knowing that answer; the open question asked
for the hardest input a screen can ask for as the very first act. The composer
is dimmed on this step (`inputPlaceholder` reads "Pick above to start") so
nobody starts by typing. It still works for anyone who insists -- `addTopicAside`
catches a typed topic at any step and puts them back where they were.

**The deep dive.** `Spec.exampleSentence` renders the first six of a category's
`topics` as one sentence: "For example: Millonarios FC, Atlético Nacional,
National team, Copa Libertadores, Egan Bernal, World Cup." A row of chips reads
as *these are the options*, which is the opposite of what the step means -- the
list is illustrative, and someone who follows a player we never listed should
feel invited, not boxed out. A sentence also holds names of any size side by
side, which a grid of equal boxes quietly cannot.

**Moving on.** After each add: "Anything else in X? Write it. If not, tap Next."
Both exits named in the same breath. `DetailCard` is now a single
`PrimaryButton` -- **Next: <category>**, or **Done with topics** on the last one.
"More ideas", "Show ideas" and "I'm done, skip the rest" are gone, and there is
no early exit: the customer picked these categories themselves seconds earlier,
and the header counter (`1 of 3`) shows how short the remainder is. Tapping Next
with nothing named still covers that category's top stories, so a picked
category always shows up tomorrow.

Removed with the chips: `detailChoices`, `selectedDetails`, `detailOffset`,
`detailChipsCollapsed` (and their fields in the resume snapshot -- old saved
states decode fine, `JSONDecoder` ignores the extra keys), `toggleDetail`,
`showDetailIdeas`, `moreDetailIdeas`, `addSelectedDetails`, `skipRestOfDetails`,
`hasMoreDetailIdeas`, `Spec.page(offset:)`, `Spec.hasMore(after:)`,
`OnboardingCategories.pageSize`, and `Spec.example` (the composer's placeholder
now takes two entries from `placeholderExamples`).

**Four Spanish gaps the sentence exposed**, all pre-existing and all fixed here:
- `joined()` hardcoded `" and "`, so every list Lucaku read back put an English
  word mid-sentence: "Economy & business and Sports". The conjunction is a
  catalogue key now.
- `confirmCategories` echoed `Spec.label` (the English **wire** value) instead of
  `displayLabel`.
- `Spec.example` was a plain `String`, never a catalogue key, so the composer
  hinted "like inflation" under a Spanish question.
- The ~90 example topics themselves ("Savings", "Climate change", "National
  team", "White House", "Interest rates", …) had no Spanish. They were already
  English on the chips; the sentence just made it obvious. Display-only -- the
  backend still receives `Spec.label`, so nothing on the wire changed. Proper
  nouns (Millonarios FC, Ecopetrol, Netflix, Nvidia) have no entry and come back
  unchanged, which is right for a name.

Also dropped: "Thanks for adding X." It repeated the customer's own bubble word
for word, and in Spanish the conjunction collided with the category names --
"Ciencia y espacio y Clima y medio ambiente".

### Language (es/en): review follow-ups
- **Voice validation is transitional.** `PUT/PATCH /profile` accept a catalogue key of EITHER language (the shipped iOS picker hardcodes
  `valentina`/`andres` and a free-text field exists); a key of the other language is mapped to the customer's language default at
  synthesis. Unknown values get 422 with a plain-string `detail` plus top-level `code: "voice_not_allowed"` (and `message`). Tighten
  once iOS builds its picker from `available_voices`.
- **Before release set the voice env vars:** `ELEVENLABS_VOICE_ID_VALENTINA`, `..._ANDRES`, `..._EN_VOICE_FEMALE_1`, `..._EN_VOICE_MALE_1`.
  Until then all voices sound the same (account default). English placeholders are hidden from `available_voices` until their id is set
  (an English customer then sees the Spanish pair, each entry carrying `language`).
- `Cliente.idioma` always wins: `GET/PUT/PATCH /profile` report `language` from it and repair a drifted `Profile.language`.
- News runs are per language: one language failing marks only its own run failed; the others are kept.
- iOS follow-up (pre-existing): onboarding does not persist the chosen voice (`selectedVoice` is display-only); it should send `voice_id` via PUT/PATCH /profile.
