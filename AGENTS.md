# Project Overview

Touch Grass is a social app for friend groups that turns real-life hangouts into a game and a
shared archive. Groups plan a hangout with a simple poll; once it's live, "photographer roulette"
gives everyone who's attending exactly one secret, randomly-timed turn to capture a 5-minute,
back-camera-only photo. Photos, captions, and comments land in the event thread, visible to
everyone invited — including people who bailed. Over time each group builds a timestamped photo
history of its friendship. The thesis: BeReal proved people love authentic, time-pressured photo
capture; Touch Grass anchors that mechanic to moments that actually matter — real plans with real
friends — instead of a random Tuesday at a desk.

# Repository Structure

- `PRODUCT.md` — the product contract: audience, core loop, screen-by-screen layout, MVP roadmap,
  data model overview, go-to-market, and open decisions. Read this first for *why* a feature works
  the way it does.
- `EVENT_ENGINE.md` — the normative backend specification: event state machine, turn scheduling,
  notification outbox, and the trusted write boundary. Authoritative for all lifecycle/timing
  behavior.
- `SCHEMA.sql` — the living reference for the database schema, RLS policies, storage rules, and
  seed data. Executable migrations under `supabase/migrations/` are derived from it.
- `build-plan.md` — the prompt-by-prompt V1 build sequence (one vertical slice per prompt) and the
  working rules for collaborating with an AI coding agent on this repo.
- `supabase/` — Supabase project scaffold:
  - `config.toml` — local stack configuration (ports, auth, storage, edge runtime).
  - `migrations/` — ordered SQL migrations (executable source of truth once applied).
  - `tests/database/` — pgTAP tests (currently `rls_isolation.test.sql`).
- `.env` — local environment variables (gitignored, see Security & Compliance).
- `.gitignore` — excludes `node_modules/`, `.expo/`, `dist/`, `.env*`, and Supabase local/temp
  dirs.

> TODO: the Expo/React Native app itself (`app/`, `package.json`, etc.) has not been scaffolded
> yet. It is planned as Prompt 1 in `build-plan.md`.

# Build & Development Commands

Supabase local stack (per `supabase/config.toml`):

```sh
supabase start                    # boot the local stack (API, DB, Studio, Realtime, Storage)
supabase db reset                 # reapply all migrations + seed.sql from scratch
supabase migration new <name>      # create a new migration file
supabase test db                  # run pgTAP tests under supabase/tests/database
supabase db push                  # push local migrations to the linked remote project
```

Local ports: API `54321`, DB `54322`, shadow DB `54320`, Studio `54323`, inbucket/email `54324`,
analytics `54327`, pooler `54329`, edge function inspector `8083`.

> TODO: install/lint/type-check/run/debug/deploy commands for the Expo app are not yet defined —
> no `package.json` exists yet.

# Code Style & Conventions

From `SCHEMA.sql`'s own header conventions:

- All IDs are random UUIDs (unguessable, safe in URLs).
- All times are `timestamptz` in UTC; never plain `timestamp`. Clients localize only for display.
- Every table has row-level security (RLS) enabled — this is the trust foundation of the app, not
  an afterthought.

From `build-plan.md`'s working rules:

- One vertical slice per prompt/change. Don't bundle unrelated features into one diff.
- A slice is done when it runs on a real device (not just simulator), is committed, and
  `SCHEMA.sql` is updated if tables changed.
- If a change doesn't work after ~3 rounds of fixes, revert and retry smaller rather than
  debugging a mess forward.

> TODO: no JS/TS lint config, formatter config, or commit-message template exists yet.

# Architecture Notes

```text
client-local DRAFT
       │ publish poll                 publish fixed time
       ▼                                      │
    POLLING ───────── lock ───────────────► LOCKED
       │ cancel                                │ cancel
       ▼                                       ▼
   CANCELLED                               CANCELLED
                                               │ starts_at
                                               ▼
                                             LIVE
                                               │ ends_at; expire pending turns
                                               ▼
                                           CAPTURED
                                               │ finalize exactly once
                                               ▼
                                           ARCHIVED
```

Postgres + RLS is the trust boundary: even a buggy client can only see/touch rows its RLS
policies allow. A single `event-engine` Edge Function runs every minute (invoked by Supabase Cron
via `pg_cron` + `pg_net`, guarded by a secret stored in Vault) and drives every scheduled
transition in bounded, idempotent batches: recovering expired notification leases, resolving poll
deadlines, starting due LOCKED events into LIVE (generating capture turns), scheduling late-going
attendees, expiring missed turns, transitioning ended events to CAPTURED then ARCHIVED, and
delivering due notification-outbox jobs. Clients and agents never write event status, turn
status, capture rows, or notification jobs directly — narrow, transactional RPCs do, each with a
status precondition so concurrent workers race safely via compare-and-swap. See `EVENT_ENGINE.md`
§§1–3 for the full invariants and runtime shape.

# Testing Strategy

- Database: pgTAP tests in `supabase/tests/database/` (currently `rls_isolation.test.sql`,
  covering cross-group/event isolation and forbidden direct writes). Run locally with
  `supabase test db`.
- `EVENT_ENGINE.md` §10 defines the target test catalog for backend work as it lands: scheduling
  unit/property tests (every attendee gets exactly one turn, opens/closes fall in the permitted
  interval, gaps ≥15 min at normal capacity, deterministic under a seeded RNG), database/RLS tests
  (cross-group isolation, direct-write rejection, idempotent transitions), and Edge Function
  integration tests (auth/cron-secret rejection, lease recovery, view-once concurrency).
- Weekly per `build-plan.md`: "review the codebase for security issues, especially RLS gaps and
  unsigned photo URLs."

> TODO: no RN/Expo app-side unit or e2e test tooling exists yet.

# Security & Compliance

- RLS is enabled on every table; a user can only read data for groups they're a member of, plus
  events they were invited to (an RSVP row is the access grant — current group membership alone
  never reveals an event).
- Photos live in private storage buckets; all access goes through signed URLs from `capture-view`
  — there is no direct read policy on the bucket.
- `.env` holds `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY` and is gitignored.
  These are client-bundled by Expo convention (`EXPO_PUBLIC_*`), not server secrets — never add
  service-role keys or other secrets to a client-bundled `EXPO_PUBLIC_*` variable.
- The project targets EU users from day one (GDPR); the Supabase project must use an EU region,
  chosen at creation (`PRODUCT.md` §13).
- View-once photos are a social convention, not a security guarantee: signed URLs remain
  shareable until expiry, so product copy must never promise screenshot-proof protection
  (`EVENT_ENGINE.md` §7).
- Never log phone numbers, JWTs, invite codes, captions, signed URLs, or photo paths
  (`EVENT_ENGINE.md` §11).

# Agent Guardrails

- Clients and agent-written code never write event status, turn status, capture rows, chat "card"
  messages, reports, or notification jobs directly — only the narrow transactional RPCs defined
  alongside `EVENT_ENGINE.md`/`SCHEMA.sql` may do so.
- `PRODUCT.md`, `SCHEMA.sql`, and `EVENT_ENGINE.md` must agree. If implementing a change reveals
  they disagree, stop and reconcile all three documents before writing code — do not silently
  follow just one.
- One vertical slice per change; verify it works on a real device before moving to the next.
  Update `SCHEMA.sql` in the same change whenever migrations add/alter tables.
- Service-role (RLS-bypassing) code belongs only inside trusted server functions. User-initiated
  Edge Functions must create a user-scoped Supabase client from the caller's bearer token so RLS
  stays part of authorization.
- Every scheduled/cron operation must be idempotent — duplicate invocations, overlapping workers,
  and retries must be safe by construction, not by luck.
- Never read `.env` values into commits, logs, or generated files — only reference variable names.

# Extensibility Hooks

Environment variables currently in use:

- `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_ANON_KEY` — client Supabase connection
  (`.env`).
- [NOT CURRENTLY ADDED - TELL ME IF NEEDED] `OPENAI_API_KEY` — optional, powers Supabase AI in local Studio  (`supabase/config.toml`).
- [NOT CURRENTLY ADDED - TELL ME IF NEEDED]`SUPABASE_AUTH_SMS_TWILIO_AUTH_TOKEN` — Twilio auth token if SMS auth is enabled. 
- [NOT CURRENTLY ADDED] `S3_HOST`, `S3_REGION`, `S3_ACCESS_KEY`, `S3_SECRET_KEY` — experimental S3 storage backend.

Group accent colors (`groups.accent_color`) are a per-group extensibility point already in the
schema — each group can visually distinguish itself, including tinting glass UI panels per
`build-plan.md`'s Liquid Glass notes.

> TODO: no application feature-flag system exists yet.

# Further Reading

- [PRODUCT.md](PRODUCT.md) — product contract, roadmap, decisions log.
- [build-plan.md](build-plan.md) — prompt-by-prompt V1 build sequence.
- [EVENT_ENGINE.md](EVENT_ENGINE.md) — event lifecycle, scheduling, and notification contract.
- [SCHEMA.sql](SCHEMA.sql) — database schema and RLS policies.
