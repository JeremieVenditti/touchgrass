-- pgTAP tests for cross-group/event isolation and forbidden direct writes.
-- Covers only what this migration actually enforces (SCHEMA.sql §§2-8).
-- RPCs listed in SCHEMA.sql §9 (create_event, respond_to_event, complete_capture,
-- etc.) don't exist yet, so event/RSVP fixtures below are inserted directly as
-- postgres to stand in for them until those follow-up migrations land.
--
-- Run against the local stack with `supabase test db`, or paste into the SQL
-- editor / execute via the Supabase MCP connector wrapped in BEGIN/ROLLBACK.

begin;

create extension if not exists pgtap with schema extensions;
create schema if not exists tests;

-- ---------------------------------------------------------------------------
-- Minimal auth-impersonation helpers (test-only; never shipped to prod).
-- ---------------------------------------------------------------------------
create or replace function tests.create_user(p_id uuid, p_email text)
returns void language sql as $$
  insert into auth.users
    (id, instance_id, aud, role, email, encrypted_password,
     email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values
    (p_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
     p_email, '', now(), now(), now(), '{}'::jsonb, '{}'::jsonb);
$$;

create or replace function tests.authenticate_as(p_id uuid)
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_id::text, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

create or replace function tests.clear_auth()
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  reset role;
end;
$$;

-- authenticated/anon need USAGE on this schema to call clear_auth() and
-- re-authenticate_as() while impersonating a non-superuser role mid-test.
grant usage on schema tests to authenticated, anon;
grant execute on all functions in schema tests to authenticated, anon;

select plan(16);

-- ---------------------------------------------------------------------------
-- Fixtures (as postgres, bypassing RLS)
-- ---------------------------------------------------------------------------
do $$
declare
  alice_id uuid := gen_random_uuid();
  bob_id   uuid := gen_random_uuid();
  carol_id uuid := gen_random_uuid();
  group_a  uuid;
  group_a_code text;
  event_a  uuid;      -- invite-only: Alice has an RSVP, Bob (group member) does not
  option_future uuid;
  event_expired_poll uuid; -- poll with a deadline already in the past
  option_expired uuid;
begin
  perform tests.create_user(alice_id, 'alice@test.dev');
  perform tests.create_user(bob_id, 'bob@test.dev');
  perform tests.create_user(carol_id, 'carol@test.dev');

  update public.users set name = 'Alice', onboarding_completed_at = now() where id = alice_id;
  update public.users set name = 'Bob',   onboarding_completed_at = now() where id = bob_id;
  update public.users set name = 'Carol', onboarding_completed_at = now() where id = carol_id;

  perform tests.authenticate_as(alice_id);
  group_a := public.create_group('Group A');
  perform tests.clear_auth();

  -- Fetch the invite code as postgres (bypasses RLS): Bob isn't a member yet,
  -- so he can't read group_a's row himself to discover the code he needs to
  -- join with -- the app gets this out-of-band, via the shared invite link.
  select invite_code into group_a_code from public.groups where id = group_a;

  perform tests.authenticate_as(bob_id);
  perform public.join_group_with_code(group_a_code);
  perform tests.clear_auth();

  -- Event A: Alice is invited (rsvp row), Bob is a group member but NOT invited.
  insert into public.events (group_id, created_by, title, status, poll_deadline)
  values (group_a, alice_id, 'Test poll event', 'polling', now() + interval '1 day')
  returning id into event_a;
  insert into public.event_options (event_id, starts_at) values (event_a, now() + interval '2 days') returning id into option_future;
  insert into public.event_options (event_id, starts_at) values (event_a, now() + interval '3 days');
  insert into public.rsvps (event_id, user_id, status) values (event_a, alice_id, 'invited');

  -- A second poll whose deadline has already passed, for the voting-cutoff test.
  insert into public.events (group_id, created_by, title, status, poll_deadline)
  values (group_a, alice_id, 'Expired poll', 'polling', now() - interval '1 hour')
  returning id into event_expired_poll;
  insert into public.event_options (event_id, starts_at) values (event_expired_poll, now() + interval '2 days') returning id into option_expired;
  insert into public.rsvps (event_id, user_id, status) values (event_expired_poll, alice_id, 'invited');

  create temporary table test_ids (key text primary key, id uuid);
  insert into test_ids values
    ('alice', alice_id), ('bob', bob_id), ('carol', carol_id),
    ('group_a', group_a), ('event_a', event_a),
    ('option_future', option_future), ('option_expired', option_expired);

  -- test_ids/test_log are read/written by queries running as authenticated
  -- (alice/bob/carol), since we impersonate them via SET ROLE for the
  -- assertions below.
  create temporary table test_log (seq serial primary key, msg text);
  execute 'grant select on test_ids to authenticated, anon';
  execute 'grant select, insert on test_log to authenticated, anon';
  execute 'grant usage on sequence test_log_seq_seq to authenticated, anon';
end $$;

-- ---------------------------------------------------------------------------
-- Group isolation
-- ---------------------------------------------------------------------------
select tests.authenticate_as((select id from test_ids where key = 'alice'));
insert into test_log(msg) select is(
  (select count(*)::int from public.groups where id = (select id from test_ids where key = 'group_a')),
  1, 'group member (alice) can select her own group'
);

select tests.authenticate_as((select id from test_ids where key = 'carol'));
insert into test_log(msg) select is(
  (select count(*)::int from public.groups where id = (select id from test_ids where key = 'group_a')),
  0, 'non-member (carol) cannot select group A'
);
insert into test_log(msg) select is(
  (select count(*)::int from public.memberships where group_id = (select id from test_ids where key = 'group_a')),
  0, 'non-member (carol) cannot select group A memberships'
);

select tests.authenticate_as((select id from test_ids where key = 'bob'));
insert into test_log(msg) select is(
  (select count(*)::int from public.groups where id = (select id from test_ids where key = 'group_a')),
  1, 'group member (bob) can select group A'
);

-- ---------------------------------------------------------------------------
-- Event isolation: RSVP is the access grant, not group membership.
-- ---------------------------------------------------------------------------
select tests.authenticate_as((select id from test_ids where key = 'alice'));
insert into test_log(msg) select is(
  (select count(*)::int from public.events where id = (select id from test_ids where key = 'event_a')),
  1, 'invited participant (alice) can select the event'
);

select tests.authenticate_as((select id from test_ids where key = 'bob'));
insert into test_log(msg) select is(
  (select count(*)::int from public.events where id = (select id from test_ids where key = 'event_a')),
  0, 'group member without an RSVP (bob) cannot select the event'
);

select tests.authenticate_as((select id from test_ids where key = 'carol'));
insert into test_log(msg) select is(
  (select count(*)::int from public.events where id = (select id from test_ids where key = 'event_a')),
  0, 'outsider (carol) cannot select the event'
);

-- ---------------------------------------------------------------------------
-- Voting: allowed before the deadline, rejected after.
-- ---------------------------------------------------------------------------
select tests.authenticate_as((select id from test_ids where key = 'alice'));
insert into test_log(msg) select lives_ok(
  $$ insert into public.votes (option_id, user_id)
     values ((select id from test_ids where key = 'option_future'), (select id from test_ids where key = 'alice')) $$,
  'voting before the poll deadline succeeds'
);
insert into test_log(msg) select throws_ok(
  $$ insert into public.votes (option_id, user_id)
     values ((select id from test_ids where key = 'option_expired'), (select id from test_ids where key = 'alice')) $$
);

-- ---------------------------------------------------------------------------
-- Forbidden direct writes: these must all go through RPCs that don't exist
-- in this migration yet, so every direct attempt below must fail.
-- ---------------------------------------------------------------------------
select tests.authenticate_as((select id from test_ids where key = 'alice'));

insert into test_log(msg) select throws_ok(
  $$ insert into public.events (group_id, created_by, title, status)
     values ((select id from test_ids where key = 'group_a'), (select id from test_ids where key = 'alice'), 'Direct insert', 'draft') $$
);

insert into test_log(msg) select throws_ok(
  $$ insert into public.capture_turns (event_id, user_id, opens_at, closes_at)
     values ((select id from test_ids where key = 'event_a'), (select id from test_ids where key = 'alice'), now(), now() + interval '5 minutes') $$
);

insert into test_log(msg) select throws_ok(
  $$ insert into public.notification_outbox (dedupe_key, kind, user_id)
     values ('test-key', 'event_locked', (select id from test_ids where key = 'alice')) $$
);

insert into test_log(msg) select throws_ok(
  $$ insert into public.reports (reporter_id, capture_id, reason)
     values ((select id from test_ids where key = 'alice'), gen_random_uuid(), 'test report') $$
);

insert into test_log(msg) select throws_ok(
  $$ update public.users set capture_streak = 999 where id = (select id from test_ids where key = 'alice') $$
);

insert into test_log(msg) select throws_ok(
  $$ update public.groups set invite_code = 'hijacked' where id = (select id from test_ids where key = 'group_a') $$
);

-- rsvps has no UPDATE policy at all (respond_to_event() doesn't exist yet):
-- the row is simply invisible to the update, so it silently has no effect
-- rather than raising an error.
update public.rsvps set status = 'going'
where event_id = (select id from test_ids where key = 'event_a')
  and user_id = (select id from test_ids where key = 'alice');

insert into test_log(msg) select is(
  (select status::text from public.rsvps
   where event_id = (select id from test_ids where key = 'event_a')
     and user_id = (select id from test_ids where key = 'alice')),
  'invited', 'direct update of an rsvp status has no effect (no update policy)'
);

select tests.clear_auth();

select msg from (select msg, seq from test_log order by seq) t
union all
select * from finish();
rollback;
