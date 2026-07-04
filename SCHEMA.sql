-- ============================================================================
-- TOUCH GRASS — V1 DATABASE SCHEMA (SCHEMA.sql)
-- ============================================================================
-- This file is BOTH:
--   1. The living reference for what the database looks like right now.
--      Every backend prompt should start with
--      "read SCHEMA.sql and EVENT_ENGINE.md".
--   2. The basis for the first Supabase migration
--      (supabase/migrations/0001_initial_schema.sql).
--
-- Conventions used throughout:
--   * All ids are UUIDs (random, unguessable — safer in URLs than 1,2,3...).
--   * All times are `timestamptz` (timestamp WITH time zone). Postgres stores
--     them in UTC and converts on read. Never use plain `timestamp`.
--   * Every table has row-level security (RLS) enabled. RLS = Postgres itself
--     decides, per row and per logged-in user, whether a query may see or
--     touch that row. Even if app code has a bug, the database refuses to
--     leak other groups' data. This is the trust foundation of the app.
--   * Edge Functions use the "service role" key, which BYPASSES RLS. That is
--     deliberate: the turn scheduler, auto-lock, recap generator etc. are
--     trusted server code. Users' phones use the "anon" key + their session,
--     which is fully subject to RLS.
--
-- Sections:
--   0. Extensions
--   1. Enums (fixed sets of allowed values)
--   2. Tables
--   3. Indexes
--   4. Helper functions (used by RLS policies + the join-by-code flow)
--   5. Row-level security policies
--   6. Realtime publication
--   7. Storage buckets + policies
--   8. Seed data (launch badges)
--   9. Things NOT enforced here (must live in RPCs/Edge Functions) — read this!
-- ============================================================================


-- ============================================================================
-- 0. EXTENSIONS
-- ============================================================================
create extension if not exists pgcrypto;   -- gen_random_uuid(), gen_random_bytes()
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;
-- Vault is provided by hosted Supabase. The deployment step stores the
-- project URL and dedicated cron secret there; secrets never enter git.


-- ============================================================================
-- 1. ENUMS
-- ============================================================================
-- An enum is a column type that only accepts values from a fixed list.
-- The database physically cannot store an event status of "banana".

-- Full event state machine from PRODUCT.md §7:
create type event_status as enum (
  'draft', 'polling', 'locked', 'live', 'captured', 'archived', 'cancelled'
);

-- rsvps double as the INVITE record (design decision):
-- every group member gets a row with 'invited' when the event is created,
-- which flips to 'going' or 'cant' when they respond. There is no separate
-- "not attending" value: a row left at 'invited' (no response by go-live)
-- is treated exactly like 'cant' by the turn scheduler — only 'going' rows
-- get a capture_turn. Non-responders still count as invitees for FOMO
-- purposes (thread visibility, first-photo push), same as explicit 'cant'.
create type rsvp_status as enum ('invited', 'going', 'cant');

-- Turn lifecycle. There is no 'open' status — a turn is "open" when
-- status = 'pending' AND now() is between opens_at and closes_at.
create type turn_status as enum ('pending', 'fulfilled', 'missed', 'bowed_out');

-- 'keep' = permanent archive (default). 'view_once' = sealed envelope,
-- burns per viewer via capture_views. Photographer always keeps access.
create type capture_visibility as enum ('keep', 'view_once');

-- Chat message types (Prompt 5). poll_ref / event_ref messages carry an
-- event_id and render as interactive cards.
create type message_type as enum ('text', 'poll_ref', 'event_ref');

create type membership_role as enum ('owner', 'member');

create type report_status as enum ('open', 'resolved');

create type notification_kind as enum (
  'poll_needs_vote',
  'poll_needs_decision',
  'event_locked',
  'event_starting_soon',
  'capture_turn_open',
  'first_capture'
);

create type notification_status as enum (
  'pending',
  'processing',
  'sent',
  'failed'
);


-- ============================================================================
-- 2. TABLES
-- ============================================================================

-- ---------------------------------------------------------------------------
-- users — public profile. One row per real person.
-- ---------------------------------------------------------------------------
-- Supabase already has a private `auth.users` table (phone number, OTP state,
-- sessions). We never touch that directly. This table holds the PUBLIC
-- profile and shares the same id. Account deletion removes user-owned content
-- but preserves shared group/event shells with nullable creator provenance.
-- Storage files never cascade; see section 9.
create table public.users (
  id              uuid primary key references auth.users (id) on delete cascade,
  -- Invite-link onboarding deliberately allows a user to vote before filling
  -- in a profile. The auth trigger below creates this row immediately; name
  -- remains null until onboarding is completed.
  name            text check (name is null or char_length(name) between 1 and 50),
  avatar_url      text,                          -- path in the public 'avatars' bucket
  onboarding_completed_at timestamptz,
  -- Streaks are STORED, not computed (decision). Updated by the archive
  -- Edge Function on ARCHIVED (Prompt 14). Rules per §8: only fulfilled
  -- turns count; bow-outs and skipped hangouts never break a streak.
  capture_streak  int not null default 0,
  longest_streak  int not null default 0,
  created_at      timestamptz not null default now(),
  check (onboarding_completed_at is null or name is not null),
  check (
    avatar_url is null
    or split_part(avatar_url, '/', 1) = id::text
  )
);

-- ---------------------------------------------------------------------------
-- groups — a friend group.
-- ---------------------------------------------------------------------------
create table public.groups (
  id           uuid primary key default gen_random_uuid(),
  name         text not null check (char_length(name) between 1 and 60),
  accent_color text not null default '#4CAF50'
               check (accent_color ~ '^#[0-9A-Fa-f]{6}$'), -- tints screens + GlassView
  -- Short shareable code for touchgrass://join/CODE and the https link.
  -- A bearer credential, not a friendly room number. 128 random bits make
  -- online guessing impractical; the join RPC is the only lookup surface.
  invite_code  text not null unique default encode(gen_random_bytes(16), 'hex'),
  -- Provenance only; ownership lives in memberships.role. Account deletion
  -- promotes another owner and then this safely becomes null.
  created_by   uuid references public.users (id) on delete set null,
  created_at   timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- memberships — who is in which group.
-- ---------------------------------------------------------------------------
create table public.memberships (
  id        uuid primary key default gen_random_uuid(),
  group_id  uuid not null references public.groups (id) on delete cascade,
  user_id   uuid not null references public.users (id) on delete cascade,
  role      membership_role not null default 'member',
  joined_at timestamptz not null default now(),
  unique (group_id, user_id)                     -- can't join twice
);

-- ---------------------------------------------------------------------------
-- events — a hangout. The unit of content in this app.
-- ---------------------------------------------------------------------------
-- Poll events retain the winning option explicitly. This is useful for
-- auditing a lock decision and avoids guessing by matching timestamps.
create table public.events (
  id            uuid primary key default gen_random_uuid(),
  group_id      uuid not null references public.groups (id) on delete cascade,
  created_by    uuid references public.users (id) on delete set null,
  title         text not null check (char_length(title) between 1 and 80),
  place_text    text check (char_length(place_text) <= 120), -- free text; no Places API
  -- Event links may admit an event-only participant without granting access
  -- to the group's chat or archive.
  invite_code   text not null unique default encode(gen_random_bytes(16), 'hex'),
  status        event_status not null default 'draft',
  poll_deadline timestamptz,                     -- default min(24h, first option - 1h); null if fixed
  locked_option_id uuid,                         -- null for fixed-time events
  starts_at     timestamptz,                     -- set at creation (fixed-time) or on lock
  -- Capture window end. If not explicitly set at lock time, the LOCKED→LIVE
  -- Edge Function (Prompt 7) defaults it to starts_at + 3 hours before
  -- writing this column — ends_at is expected to be non-null by the time an
  -- event goes LIVE, since the turn scheduler (Prompt 9) needs a concrete
  -- window to spread turns across.
  ends_at       timestamptz,
  locked_at     timestamptz,
  captured_at   timestamptz,
  archived_at   timestamptz,
  cancelled_at  timestamptz,
  created_at    timestamptz not null default now(),
  check (
    starts_at is null
    or ends_at is null
    or ends_at >= starts_at + interval '45 minutes'
  ),
  check (
    status in ('draft', 'polling', 'cancelled')
    or (starts_at is not null and ends_at is not null and locked_at is not null)
  ),
  check (
    status <> 'polling'
    or (
      poll_deadline is not null
      and starts_at is null
      and ends_at is null
      and locked_at is null
      and locked_option_id is null
    )
  ),
  check (locked_option_id is null or poll_deadline is not null),
  check ((status in ('captured', 'archived')) = (captured_at is not null)),
  check ((status = 'archived') = (archived_at is not null)),
  check ((status = 'cancelled') = (cancelled_at is not null))
);

-- ---------------------------------------------------------------------------
-- event_options — proposed time slots for the poll (2–4 per event).
-- ---------------------------------------------------------------------------
create table public.event_options (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid not null references public.events (id) on delete cascade,
  starts_at  timestamptz not null,
  ends_at    timestamptz,
  created_at timestamptz not null default now(),
  unique (event_id, id),
  unique (event_id, starts_at),
  check (
    ends_at is null
    or ends_at >= starts_at + interval '45 minutes'
  )
);

-- The composite key proves that the locked option belongs to this event.
alter table public.events
  add constraint events_locked_option_fk
  foreign key (id, locked_option_id)
  references public.event_options (event_id, id);

-- ---------------------------------------------------------------------------
-- votes — one vote per member per option.
-- ---------------------------------------------------------------------------
create table public.votes (
  id         uuid primary key default gen_random_uuid(),
  option_id  uuid not null references public.event_options (id) on delete cascade,
  user_id    uuid not null references public.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (option_id, user_id)
);

-- ---------------------------------------------------------------------------
-- rsvps — invite record + response, one row per invitee per event.
-- ---------------------------------------------------------------------------
-- Created in bulk (status 'invited') for all group members when an event is
-- made. People who respond 'cant' STILL see the thread and get the
-- first-photo push — that is the FOMO engine (Prompt 12), and it works
-- because visibility keys off having a row here, not off saying yes.
create table public.rsvps (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid not null references public.events (id) on delete cascade,
  user_id    uuid not null references public.users (id) on delete cascade,
  status     rsvp_status not null default 'invited',
  updated_at timestamptz not null default now(),
  unique (event_id, user_id)
);

-- ---------------------------------------------------------------------------
-- capture_turns — the photographer roulette. This table IS the product.
-- ---------------------------------------------------------------------------
-- Rows are created ONLY by the turn-scheduler Edge Function (service role)
-- when an event goes LIVE — there is intentionally no INSERT policy for
-- users. Scheduling rules (Prompt 9): uniform-random inside the window,
-- skip the first 20 min, ~15 min minimum gap, closes_at = opens_at + 5 min.
--
-- SECRECY IS ENFORCED HERE, NOT IN THE UI: the select policies below stop
-- you from reading your own turn before it opens, and others' turns before
-- they close. Someone inspecting API traffic cannot spoil the roulette.
create table public.capture_turns (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid not null references public.events (id) on delete cascade,
  user_id    uuid not null references public.users (id) on delete cascade,
  opens_at   timestamptz not null,
  closes_at  timestamptz not null,
  status     turn_status not null default 'pending',
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (event_id, user_id),                    -- one turn per attendee per event
  check (closes_at > opens_at),
  check ((status = 'pending') = (resolved_at is null))
);

-- ---------------------------------------------------------------------------
-- captures — a posted photo. At most one per turn.
-- ---------------------------------------------------------------------------
-- One row = one photo. Back camera only (design decision) — there is no
-- front-camera field and no dual-capture pairing here. storage_path points
-- at a single image.
create table public.captures (
  id              uuid primary key default gen_random_uuid(),
  turn_id         uuid not null unique references public.capture_turns (id) on delete cascade,
  event_id        uuid not null references public.events (id) on delete cascade, -- denormalized for cheap queries/RLS
  photographer_id uuid not null references public.users (id) on delete cascade,
  storage_path    text not null,                 -- 'captures' bucket: {event_id}/{user_id}/{capture_id}.jpg — single back-camera photo
  caption         text check (char_length(caption) <= 140),
  visibility      capture_visibility not null default 'keep',
  hidden          boolean not null default false, -- report auto-hide
  lat             double precision,              -- permission-gated; for the future map (V2)
  lng             double precision,
  taken_at        timestamptz not null default now(),
  check ((lat is null) = (lng is null)),
  check (lat is null or lat between -90 and 90),
  check (lng is null or lng between -180 and 180)
);
-- NOTE: everyone invited can read the capture ROW (that's how the sealed
-- envelope renders in the thread). The photo BYTES are only reachable via a
-- signed URL from an Edge Function, and THAT function enforces view-once by
-- checking capture_views first. See section 9.

-- ---------------------------------------------------------------------------
-- capture_views — who has opened a view-once photo (the burn record).
-- ---------------------------------------------------------------------------
create table public.capture_views (
  id         uuid primary key default gen_random_uuid(),
  capture_id uuid not null references public.captures (id) on delete cascade,
  viewer_id  uuid not null references public.users (id) on delete cascade,
  viewed_at  timestamptz not null default now(),
  unique (capture_id, viewer_id)
);

-- ---------------------------------------------------------------------------
-- comments — on the event thread (Prompt 12).
-- ---------------------------------------------------------------------------
create table public.comments (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid not null references public.events (id) on delete cascade,
  author_id  uuid not null references public.users (id) on delete cascade,
  body       text not null check (char_length(body) between 1 and 500),
  hidden     boolean not null default false,     -- set true when reported (auto-hide)
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- reactions — emoji on captures or comments (Prompt 12).
-- ---------------------------------------------------------------------------
-- Not in the original table list; added now so the read rules are consistent
-- from day one. Exactly one target must be set.
create table public.reactions (
  id         uuid primary key default gen_random_uuid(),
  capture_id uuid references public.captures (id) on delete cascade,
  comment_id uuid references public.comments (id) on delete cascade,
  user_id    uuid not null references public.users (id) on delete cascade,
  emoji      text not null check (char_length(emoji) between 1 and 8),
  created_at timestamptz not null default now(),
  check (num_nonnulls(capture_id, comment_id) = 1),
  unique (capture_id, user_id, emoji),
  unique (comment_id, user_id, emoji)
);

-- ---------------------------------------------------------------------------
-- messages — lightweight group chat (Prompt 5). "This is not WhatsApp."
-- ---------------------------------------------------------------------------
create table public.messages (
  id         uuid primary key default gen_random_uuid(),
  group_id   uuid not null references public.groups (id) on delete cascade,
  -- Event/poll cards survive creator account deletion as system history;
  -- delete-account removes authored text first, then this becomes null only
  -- for retained card rows.
  sender_id  uuid references public.users (id) on delete set null,
  type       message_type not null default 'text',
  body       text check (char_length(body) <= 1000),
  event_id   uuid references public.events (id) on delete cascade, -- for poll_ref / event_ref cards
  hidden     boolean not null default false,
  created_at timestamptz not null default now(),
  check (
    (type = 'text' and sender_id is not null and body is not null and event_id is null)
    or
    (type in ('poll_ref', 'event_ref') and body is null and event_id is not null)
  )
);

-- ---------------------------------------------------------------------------
-- badges + user_badges — sticker-style patches (Prompt 14).
-- ---------------------------------------------------------------------------
create table public.badges (
  id          uuid primary key default gen_random_uuid(),
  slug        text not null unique,              -- stable key for code: 'first_capture'
  name        text not null,
  description text not null,
  icon_url    text                               -- artwork from the design track
);

create table public.user_badges (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.users (id) on delete cascade,
  badge_id   uuid not null references public.badges (id) on delete cascade,
  awarded_at timestamptz not null default now(),
  unique (user_id, badge_id)
);

-- ---------------------------------------------------------------------------
-- push_tokens — Expo push tokens per device (Prompt 8).
-- ---------------------------------------------------------------------------
-- Not in the original list; Prompt 8 needs it. One user can have several
-- devices; a token that starts erroring gets deleted by the push function.
create table public.push_tokens (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.users (id) on delete cascade,
  token      text not null unique,
  platform   text not null check (platform in ('ios', 'android')),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- notification_outbox — durable, retryable push delivery.
-- ---------------------------------------------------------------------------
-- Product mutations enqueue rows here in the SAME transaction as the state
-- change. The event engine claims due rows with a lease, sends them through
-- Expo, and records the result. dedupe_key makes every logical notification
-- idempotent even when cron or a function invocation is retried.
create table public.notification_outbox (
  id             uuid primary key default gen_random_uuid(),
  dedupe_key     text not null unique check (char_length(dedupe_key) between 1 and 200),
  kind           notification_kind not null,
  user_id        uuid not null references public.users (id) on delete cascade,
  event_id       uuid references public.events (id) on delete cascade,
  turn_id        uuid references public.capture_turns (id) on delete cascade,
  payload        jsonb not null default '{}'::jsonb
                 check (pg_column_size(payload) <= 8192),
  due_at         timestamptz not null default now(),
  status         notification_status not null default 'pending',
  attempts       int not null default 0 check (attempts >= 0),
  lease_until    timestamptz,
  provider_tickets jsonb not null default '[]'::jsonb,
  provider_receipts jsonb not null default '[]'::jsonb,
  receipt_checked_at timestamptz,
  last_error     text,
  sent_at        timestamptz,
  created_at     timestamptz not null default now(),
  check ((status = 'processing') = (lease_until is not null)),
  check ((status = 'sent') = (sent_at is not null))
);

-- ---------------------------------------------------------------------------
-- reports — UGC moderation queue (Prompt 16, Apple requirement).
-- ---------------------------------------------------------------------------
create table public.reports (
  id          uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.users (id) on delete cascade,
  capture_id  uuid references public.captures (id) on delete cascade,
  comment_id  uuid references public.comments (id) on delete cascade,
  message_id  uuid references public.messages (id) on delete cascade,
  reason      text not null check (char_length(reason) between 1 and 500),
  status      report_status not null default 'open',
  created_at  timestamptz not null default now(),
  check (num_nonnulls(capture_id, comment_id, message_id) = 1),
  unique (reporter_id, capture_id),
  unique (reporter_id, comment_id),
  unique (reporter_id, message_id)
);

-- ---------------------------------------------------------------------------
-- blocks — user blocking (Prompt 16). "Hides content both ways."
-- ---------------------------------------------------------------------------
-- Added now (not in original list) because "both ways" is a READ rule: the
-- select policies on captures/comments/messages consult this table. Bolting
-- that on after 15 policies exist is how gaps happen.
create table public.blocks (
  id         uuid primary key default gen_random_uuid(),
  blocker_id uuid not null references public.users (id) on delete cascade,
  blocked_id uuid not null references public.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);


-- ============================================================================
-- 3. INDEXES
-- ============================================================================
-- Postgres auto-indexes primary keys and unique constraints. Foreign keys
-- used in joins/filters need explicit indexes or queries get slow at scale.
create index idx_memberships_user      on public.memberships (user_id);
create index idx_memberships_group     on public.memberships (group_id);
create index idx_events_group_status   on public.events (group_id, status);
create index idx_events_poll_due       on public.events (poll_deadline)
  where status = 'polling';
create index idx_events_start_due      on public.events (starts_at)
  where status = 'locked';
create index idx_events_end_due        on public.events (ends_at)
  where status in ('live', 'captured');
create index idx_event_options_event   on public.event_options (event_id);
create index idx_votes_option          on public.votes (option_id);
create index idx_rsvps_event           on public.rsvps (event_id);
create index idx_rsvps_user            on public.rsvps (user_id);
create index idx_rsvps_event_status    on public.rsvps (event_id, status);
create index idx_turns_event           on public.capture_turns (event_id);
create index idx_turns_due             on public.capture_turns (status, opens_at); -- scheduler: "which turns fire now?"
create index idx_turns_expire          on public.capture_turns (status, closes_at);
create index idx_captures_event        on public.captures (event_id);
create index idx_capture_views_capture on public.capture_views (capture_id);
create index idx_comments_event        on public.comments (event_id);
create index idx_reactions_capture     on public.reactions (capture_id);
create index idx_reactions_comment     on public.reactions (comment_id);
create index idx_messages_group        on public.messages (group_id, created_at desc);
create index idx_push_tokens_user      on public.push_tokens (user_id);
create index idx_notification_outbox_due
  on public.notification_outbox (status, due_at);
create index idx_notification_outbox_lease
  on public.notification_outbox (lease_until)
  where status = 'processing';
create index idx_blocks_blocker        on public.blocks (blocker_id);
create index idx_blocks_blocked        on public.blocks (blocked_id);


-- ============================================================================
-- 4. HELPER FUNCTIONS
-- ============================================================================
-- `security definer` = the function runs with its creator's (admin) rights
-- instead of the caller's. Used for two things: (a) letting RLS policies
-- check membership without recursive policy loops, (b) the join-by-code
-- flow, where a non-member must act on a group they can't yet read.
-- Every definer function uses an empty search_path and schema-qualified names.
-- This prevents caller-controlled objects from shadowing trusted tables.

-- Create the minimal public profile as soon as phone auth succeeds. This is
-- what lets an invite-link user vote before choosing a name/avatar.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.users (id) values (new.id)
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- Is the current user a member of this group?
create or replace function public.is_group_member(gid uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.memberships m
    where m.group_id = gid and m.user_id = auth.uid()
  );
$$;

-- Is the current user a participant of this event?
-- Invitation is snapshotted in rsvps when the event is created or an event
-- invite is redeemed. Joining a group later does NOT reveal old events.
create or replace function public.is_event_participant(eid uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.rsvps r
    where r.event_id = eid and r.user_id = auth.uid()
  );
$$;

-- Do the current user and `other` share at least one group?
-- (Needed so members can read each other's names/avatars — and nobody else's.)
create or replace function public.shares_group_with(other uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.memberships a
    join public.memberships b on a.group_id = b.group_id
    where a.user_id = auth.uid() and b.user_id = other
  );
$$;

-- Event-only invitees must be able to resolve each other's display names.
create or replace function public.shares_event_with(other uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.rsvps a
    join public.rsvps b on a.event_id = b.event_id
    where a.user_id = auth.uid() and b.user_id = other
  );
$$;

-- Is there a block in EITHER direction between me and `other`?
create or replace function public.is_blocked_either(other uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.blocks b
    where (b.blocker_id = auth.uid() and b.blocked_id = other)
       or (b.blocker_id = other and b.blocked_id = auth.uid())
  );
$$;

-- Create a group and its owner membership atomically.
create or replace function public.create_group(
  group_name text,
  group_accent_color text default '#4CAF50'
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  gid uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  if not exists (
    select 1 from public.users u
    where u.id = auth.uid() and u.onboarding_completed_at is not null
  ) then
    raise exception 'profile_required';
  end if;

  insert into public.groups (name, accent_color, created_by)
  values (group_name, group_accent_color, auth.uid())
  returning id into gid;

  insert into public.memberships (group_id, user_id, role)
  values (gid, auth.uid(), 'owner');

  return gid;
end;
$$;

-- Join a group by invite code. Solves the chicken-and-egg: RLS hides groups
-- from non-members, but joining requires finding one. This definer function
-- does the lookup + insert atomically and returns the group id so the app
-- can navigate into it. Called from Prompt 4's join flow.
create or replace function public.join_group_with_code(code text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  gid uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  if not exists (
    select 1 from public.users u
    where u.id = auth.uid() and u.onboarding_completed_at is not null
  ) then
    raise exception 'profile_required';
  end if;

  select id into gid
  from public.groups
  where invite_code = lower(trim(code));

  if gid is null then
    raise exception 'invalid_invite_code';
  end if;

  insert into public.memberships (group_id, user_id)
  values (gid, auth.uid())
  on conflict (group_id, user_id) do nothing;   -- re-joining is a no-op

  return gid;
end;
$$;

-- Anonymous event previews reveal only what the bearer-link screen promises:
-- event/group names, options, RSVP counts, and first names of people who
-- explicitly said "going". The 128-bit invite code is the access credential.
create or replace function public.get_event_invite_preview(code text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'event_id', e.id,
    'title', e.title,
    'place_text', e.place_text,
    'status', e.status,
    'starts_at', e.starts_at,
    'ends_at', e.ends_at,
    'group_name', g.name,
    'options', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', o.id,
          'starts_at', o.starts_at,
          'ends_at', o.ends_at,
          'vote_count', (
            select count(*) from public.votes v where v.option_id = o.id
          )
        )
        order by o.starts_at
      )
      from public.event_options o
      where o.event_id = e.id
    ), '[]'::jsonb),
    'going_count', (
      select count(*) from public.rsvps r
      where r.event_id = e.id and r.status = 'going'
    ),
    'going_names', coalesce((
      select jsonb_agg(u.name order by u.name)
      from public.rsvps r
      join public.users u on u.id = r.user_id
      where r.event_id = e.id
        and r.status = 'going'
        and u.name is not null
    ), '[]'::jsonb)
  )
  from public.events e
  join public.groups g on g.id = e.group_id
  where e.invite_code = lower(trim(code))
    and e.status <> 'cancelled';
$$;

-- Redeeming an event link grants access to this event only, not its group.
create or replace function public.join_event_with_code(code text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  eid uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  select e.id into eid
  from public.events e
  where e.invite_code = lower(trim(code))
    and e.status in ('polling', 'locked', 'live', 'captured')
    and (e.ends_at is null or e.ends_at > now());

  if eid is null then
    raise exception 'invalid_or_expired_event_invite';
  end if;

  insert into public.rsvps (event_id, user_id)
  values (eid, auth.uid())
  on conflict (event_id, user_id) do nothing;

  return eid;
end;
$$;

-- Event-only participants need safe group presentation fields without being
-- able to select the groups row (which contains its private invite code).
create or replace function public.get_event_group_context(eid uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'name', g.name,
    'accent_color', g.accent_color
  )
  from public.events e
  join public.groups g on g.id = e.group_id
  where e.id = eid
    and public.is_event_participant(e.id);
$$;

-- Definer functions are not public APIs unless explicitly granted.
revoke all on function public.handle_new_auth_user() from public;
revoke all on function public.is_group_member(uuid) from public;
revoke all on function public.is_event_participant(uuid) from public;
revoke all on function public.shares_group_with(uuid) from public;
revoke all on function public.shares_event_with(uuid) from public;
revoke all on function public.is_blocked_either(uuid) from public;
revoke all on function public.create_group(text, text) from public;
revoke all on function public.join_group_with_code(text) from public;
revoke all on function public.get_event_invite_preview(text) from public;
revoke all on function public.join_event_with_code(text) from public;
revoke all on function public.get_event_group_context(uuid) from public;

grant execute on function public.is_group_member(uuid) to authenticated;
grant execute on function public.is_event_participant(uuid) to authenticated;
grant execute on function public.shares_group_with(uuid) to authenticated;
grant execute on function public.shares_event_with(uuid) to authenticated;
grant execute on function public.is_blocked_either(uuid) to authenticated;
grant execute on function public.create_group(text, text) to authenticated;
grant execute on function public.join_group_with_code(text) to authenticated;
grant execute on function public.get_event_invite_preview(text) to anon, authenticated;
grant execute on function public.join_event_with_code(text) to authenticated;
grant execute on function public.get_event_group_context(uuid) to authenticated;


-- ============================================================================
-- 5. ROW-LEVEL SECURITY POLICIES
-- ============================================================================
-- Enable RLS everywhere. With RLS on and no policy, the default is DENY —
-- so anything not explicitly allowed below is impossible from the app.
-- Edge Functions (service role) bypass all of this by design.
alter table public.users         enable row level security;
alter table public.groups        enable row level security;
alter table public.memberships   enable row level security;
alter table public.events        enable row level security;
alter table public.event_options enable row level security;
alter table public.votes         enable row level security;
alter table public.rsvps         enable row level security;
alter table public.capture_turns enable row level security;
alter table public.captures      enable row level security;
alter table public.capture_views enable row level security;
alter table public.comments      enable row level security;
alter table public.reactions     enable row level security;
alter table public.messages      enable row level security;
alter table public.badges        enable row level security;
alter table public.user_badges   enable row level security;
alter table public.push_tokens   enable row level security;
alter table public.notification_outbox enable row level security;
alter table public.reports       enable row level security;
alter table public.blocks        enable row level security;

-- users -----------------------------------------------------------------
create policy users_select on public.users for select
  using (
    id = auth.uid()
    or (
      not public.is_blocked_either(id)
      and (public.shares_group_with(id) or public.shares_event_with(id))
    )
  );
create policy users_update on public.users for update
  using (id = auth.uid());
-- No delete policy: account deletion goes through the Edge Function (§9).

-- groups ----------------------------------------------------------------
create policy groups_select on public.groups for select
  using (public.is_group_member(id));
create policy groups_update on public.groups for update
  using (exists (
    select 1 from public.memberships m
    where m.group_id = id and m.user_id = auth.uid() and m.role = 'owner'
  ));

-- memberships -------------------------------------------------------------
create policy memberships_select on public.memberships for select
  using (public.is_group_member(group_id));
-- leave_group()/remove_group_member() preserve the invariant that a non-empty
-- group always has an owner; there is no direct delete policy.

-- events ------------------------------------------------------------------
create policy events_select on public.events for select
  using (public.is_event_participant(id));
-- No client insert/update policy: creation and every state transition are
-- multi-row atomic operations exposed through narrow RPCs (§9).

-- event_options -------------------------------------------------------------
create policy event_options_select on public.event_options for select
  using (public.is_event_participant(event_id));

-- votes ---------------------------------------------------------------------
create policy votes_select on public.votes for select
  using (exists (
    select 1 from public.event_options o
    where o.id = option_id and public.is_event_participant(o.event_id)
  ));
create policy votes_insert on public.votes for insert
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.event_options o
      join public.events e on e.id = o.event_id
      where o.id = option_id
        and public.is_event_participant(o.event_id)
        and e.status = 'polling'
        and e.poll_deadline > now()              -- no voting after deadline
    )
  );
create policy votes_delete on public.votes for delete
  using (
    user_id = auth.uid()
    and exists (
      select 1
      from public.event_options o
      join public.events e on e.id = o.event_id
      where o.id = option_id
        and e.status = 'polling'
        and e.poll_deadline > now()
    )
  );                                             -- change your vote before lock

-- rsvps ---------------------------------------------------------------------
create policy rsvps_select on public.rsvps for select
  using (public.is_event_participant(event_id));
-- RSVP writes use respond_to_event(); direct updates could otherwise mutate
-- event_id/user_id and manufacture access to an event.

-- capture_turns — THE SECRECY RULES -------------------------------------------
-- Your own turn: visible only once it has opened.
create policy turns_select_own_open on public.capture_turns for select
  using (user_id = auth.uid() and opens_at <= now());
-- Everyone else's turns: visible only after they closed (skipped tiles,
-- photographer credit). Before that, the roulette stays a surprise.
create policy turns_select_closed on public.capture_turns for select
  using (public.is_event_participant(event_id) and closes_at <= now());
-- No write policies: complete_capture() and bow_out_turn() are atomic RPCs;
-- only the event engine can create turns or mark them missed.

-- captures ---------------------------------------------------------------------
-- Metadata rows visible to all participants (minus blocks). The photo BYTES
-- are gated separately by the signed-URL function — see §9.
create policy captures_select on public.captures for select
  using (public.is_event_participant(event_id)
         and not public.is_blocked_either(photographer_id)
         and (hidden = false or photographer_id = auth.uid()));
-- complete_capture() validates the turn/event/user/path tuple and updates the
-- turn in the same transaction. There is no direct insert policy.

-- capture_views ------------------------------------------------------------------
create policy capture_views_select on public.capture_views for select
  using (
    viewer_id = auth.uid()
    or exists (select 1 from public.captures c    -- photographer sees who opened it
               where c.id = capture_id and c.photographer_id = auth.uid())
  );
-- capture-view uses a claim RPC so concurrent requests cannot receive two
-- URLs for a view-once capture.

-- comments ------------------------------------------------------------------------
create policy comments_select on public.comments for select
  using (public.is_event_participant(event_id)
         and not public.is_blocked_either(author_id)
         and (hidden = false or author_id = auth.uid()));
create policy comments_insert on public.comments for insert
  with check (
    author_id = auth.uid()
    and hidden = false
    and public.is_event_participant(event_id)
  );
create policy comments_delete on public.comments for delete
  using (author_id = auth.uid());

-- reactions ---------------------------------------------------------------------
create policy reactions_select on public.reactions for select
  using (
    not public.is_blocked_either(user_id)
    and (
      (capture_id is not null and exists (
        select 1 from public.captures c
        where c.id = capture_id and public.is_event_participant(c.event_id)))
      or
      (comment_id is not null and exists (
        select 1 from public.comments cm
        where cm.id = comment_id and public.is_event_participant(cm.event_id)))
    )
  );
create policy reactions_insert on public.reactions for insert
  with check (
    user_id = auth.uid()
    and (
      (capture_id is not null and exists (
        select 1 from public.captures c
        where c.id = capture_id
          and c.hidden = false
          and public.is_event_participant(c.event_id)
      ))
      or
      (comment_id is not null and exists (
        select 1 from public.comments cm
        where cm.id = comment_id
          and cm.hidden = false
          and public.is_event_participant(cm.event_id)
      ))
    )
  );
create policy reactions_delete on public.reactions for delete
  using (user_id = auth.uid());

-- messages ---------------------------------------------------------------------
create policy messages_select on public.messages for select
  using (public.is_group_member(group_id)
         and not public.is_blocked_either(sender_id)
         and (hidden = false or sender_id = auth.uid()));
create policy messages_insert on public.messages for insert
  with check (
    sender_id = auth.uid()
    and type = 'text'
    and event_id is null
    and body is not null
    and hidden = false
    and public.is_group_member(group_id)
  );

-- badges / user_badges -----------------------------------------------------------
create policy badges_select on public.badges for select
  using (auth.uid() is not null);                 -- catalog is signed-in only
create policy user_badges_select on public.user_badges for select
  using (user_id = auth.uid() or public.shares_group_with(user_id));
-- Awards are written by the archive Edge Function only.

-- push_tokens ----------------------------------------------------------------------
create policy push_tokens_all on public.push_tokens for all
  using (user_id = auth.uid())
  with check (user_id = auth.uid());              -- strictly private

-- notification_outbox ---------------------------------------------------------------
-- No client policies. Only the service-role event engine can enqueue/claim/update.

-- reports ---------------------------------------------------------------------------
create policy reports_select_own on public.reports for select
  using (reporter_id = auth.uid());
-- report_content() validates visibility and auto-hides atomically. The
-- founder review queue reads via service role / Supabase dashboard.

-- blocks -----------------------------------------------------------------------------
create policy blocks_all on public.blocks for all
  using (blocker_id = auth.uid())
  with check (blocker_id = auth.uid());           -- you manage only your own blocks

-- RLS is row-level, not column-level. Restrict the two client-editable tables
-- so profile/group edits cannot overwrite counters, ownership, or invite codes.
revoke update on public.users from authenticated;
grant update (name, avatar_url, onboarding_completed_at)
  on public.users to authenticated;

revoke update on public.groups from authenticated;
grant update (name, accent_color)
  on public.groups to authenticated;


-- ============================================================================
-- 6. REALTIME
-- ============================================================================
-- These are the only V1 tables whose changes must stream into an open screen.
-- RLS still controls which rows a subscriber can receive.
alter publication supabase_realtime add table
  public.events,
  public.event_options,
  public.votes,
  public.rsvps,
  public.capture_turns,
  public.captures,
  public.comments,
  public.reactions,
  public.messages;


-- ============================================================================
-- 7. STORAGE
-- ============================================================================
-- Two buckets:
--   captures — PRIVATE. Photos are never publicly reachable. The app gets
--              short-lived signed URLs from an Edge Function, and that
--              function is where view-once is enforced (§9).
--   avatars  — public read (avatars show in lists everywhere; low risk).
insert into storage.buckets
  (id, name, public, file_size_limit, allowed_mime_types)
values
  ('captures', 'captures', false, 10485760, array['image/jpeg']),
  ('avatars', 'avatars', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- Path convention for captures: {event_id}/{user_id}/{capture_id}.jpg
-- There are deliberately NO client policies on 'captures'. capture-upload
-- validates an open turn and creates a one-use signed upload URL for the exact
-- server-generated path. Reads use short-lived signed URLs from capture-view.

create policy storage_avatars_insert on storage.objects for insert
  with check (
    bucket_id = 'avatars'
    and auth.uid()::text = (storage.foldername(name))[1]
  );
create policy storage_avatars_update on storage.objects for update
  using (
    bucket_id = 'avatars'
    and auth.uid()::text = (storage.foldername(name))[1]
  );
create policy storage_avatars_delete on storage.objects for delete
  using (
    bucket_id = 'avatars'
    and auth.uid()::text = (storage.foldername(name))[1]
  );


-- ============================================================================
-- 8. SEED DATA — launch badges (Prompt 14)
-- ============================================================================
insert into public.badges (slug, name, description) values
  ('first_capture', 'First Capture', 'Posted your first roulette photo.'),
  ('ten_hangouts',  '10 Hangouts',   'Ten hangouts archived with your group.'),
  ('clean_sheet',   'Clean Sheet',   'Fulfilled every turn in a hangout — no misses.')
on conflict (slug) do nothing;


-- ============================================================================
-- 9. NOT ENFORCED IN THIS FILE — RPC + Edge Function responsibilities
-- ============================================================================
-- EVENT_ENGINE.md is normative for timing, retries, and edge cases.
--
-- REQUIRED TRANSACTIONAL RPCS (implemented in a follow-up migration):
-- 1. create_event(): validate either 2–4 immutable poll options or one fixed
--    time; insert the event, options, RSVP snapshot, chat card, and initial
--    outbox jobs in one transaction. Fixed events start LOCKED.
-- 2. lock_event(): creator/manual or service/automatic; prove the option
--    belongs to the event, set locked_option_id/times/status, and enqueue
--    event_locked + starting-soon jobs atomically.
-- 3. respond_to_event(): mutate only the caller's RSVP status. A late LIVE
--    "going" response is picked up by the engine if >=30 minutes remain.
-- 4. start_event(turns jsonb): compare-and-swap LOCKED→LIVE and insert all
--    turns + capture-turn outbox rows atomically. A duplicate call is a no-op.
-- 5. complete_capture(): verify caller, pending open turn, matching
--    event/user/path, and the Storage object; insert capture, fulfill turn,
--    and enqueue first-capture jobs in one transaction.
-- 6. bow_out_turn(): mutate only the caller's currently pending turn.
-- 7. claim_capture_view(): atomically insert one capture_views row and report
--    whether the caller won the claim.
-- 8. report_content(): validate caller visibility, create one report, and set
--    the target capture/comment/message hidden in one transaction.
-- 9. archive_event(): compare-and-swap to ARCHIVED and apply recap counters,
--    streaks, and badge awards exactly once.
-- 10. leave_group()/remove_group_member(): transfer ownership before removing
--     the last owner; delete the group only when no members remain.
-- 11. cancel_event(): creator-only POLLING/LOCKED → CANCELLED and terminally
--     fail the event's pending notification jobs.
-- 12. claim_notification_jobs()/finish_notification_job(): lease outbox work
--     with FOR UPDATE SKIP LOCKED and record retry/success outcomes.
--
-- REQUIRED EDGE FUNCTIONS:
-- 1. event-engine: invoked every minute via pg_cron + pg_net; protected by a
--    cron secret; computes schedules, calls transition RPCs, expires turns,
--    archives events, and drains the notification outbox with leases/retries.
-- 2. capture-upload: verifies the caller's open pending turn and returns a
--    one-use signed upload URL for exactly
--    {event_id}/{user_id}/{capture_id}.jpg.
-- 3. capture-view: uses a user-scoped client for RLS validation and a separate
--    service client only for signing. It signs first, then claims view-once,
--    and returns the URL only if the claim succeeds. Photographer bypasses
--    the burn record. Signed URLs expire in about 60 seconds.
-- 4. delete-account: transfer each owned group to its oldest remaining
--    member (delete the group if none), transfer the user's nonterminal events
--    to that owner, delete authored text messages, remove the user's Storage
--    objects, then delete auth.users. Card messages survive with a null
--    sender; terminal events keep null creator provenance.
--
-- REALTIME and STORAGE:
-- * Direct capture uploads/downloads remain impossible under RLS.
-- * Realtime publication changes belong in migrations, not dashboard clicks.
-- * Storage objects do not cascade with SQL and require explicit deletion.
--
-- Whenever the schema changes: update this file to match the migrations.
-- ============================================================================
