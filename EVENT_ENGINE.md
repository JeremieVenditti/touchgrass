# Touch Grass — V1 Event Engine Contract

*Normative backend specification — July 2026*

This document defines event transitions, turn scheduling, notification
delivery, retries, and the trusted write boundary. `PRODUCT.md` defines the
experience; `SCHEMA.sql` defines persisted data and access control. If the
three disagree, stop and update all three before implementing.

## 1. Invariants

1. Database time is authoritative. All persisted times are `timestamptz` in
   UTC; clients localize only for display.
2. Clients never write event status, turn status, capture rows, card messages,
   reports, or notification jobs directly. Narrow transactional RPCs do.
3. An RSVP row is the event-access grant. Current group membership alone never
   reveals an event.
4. Each event/user pair has at most one turn and each turn has at most one
   capture.
5. Every transition and its notification jobs commit in one database
   transaction.
6. Every scheduled operation is idempotent. Duplicate cron invocations,
   overlapping workers, retries, and process crashes must be safe.
7. Service-role code is used only inside trusted functions. User-initiated
   Edge Functions also create a user-scoped Supabase client from the caller's
   bearer token so RLS remains part of authorization.

## 2. Runtime shape

One `event-engine` Edge Function runs every minute. Supabase Cron invokes it
through `pg_cron` + `pg_net`; the URL and a dedicated cron secret live in
Vault. The endpoint rejects requests without that secret.

The worker performs bounded batches in this order:

1. Recover expired notification leases.
2. Resolve due poll deadlines with a unique winner.
3. Start due locked events and create their turns.
4. Schedule eligible late-going attendees who do not have a turn.
5. Mark expired pending turns missed.
6. At `ends_at`, expire remaining turns and claim LIVE events as CAPTURED.
7. Archive ended events and apply progression exactly once.
8. Claim and deliver due notification-outbox jobs.
9. Periodically remove orphaned capture uploads that have no `captures` row.

Each database mutation is an RPC with a status precondition. Selecting a due
row is not a lock; the compare-and-swap inside the RPC decides which worker
wins.

## 3. State machine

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

### DRAFT

V1 drafts exist only on the device. Publishing calls `create_event`; there are
no abandoned draft rows to clean up.

### POLLING

- Contains 2–4 immutable, distinct options.
- `poll_deadline` is required and must be before the earliest option.
- Voting is accepted only while `now() < poll_deadline`.
- The creator may manually lock an option before or after the deadline.
- At the deadline, the engine auto-locks only when one option has strictly
  more votes than every other option.
- Zero votes or a tie closes voting but leaves the event POLLING. The creator
  must choose one of the existing options or cancel. V1 does not mutate the
  old options to “re-poll”; the creator can cancel and duplicate instead. The
  engine enqueues one `poll_needs_decision` notification for the creator.

### LOCKED

- Fixed-time events are created directly in this state.
- `starts_at`, `ends_at`, and `locked_at` are non-null.
- Poll events also have `locked_option_id`; fixed events do not.
- If no end was supplied, `ends_at = starts_at + 3 hours`.
- The event duration is at least 45 minutes. This leaves usable scheduling
  space after the 20-minute arrival buffer.
- Locking enqueues an immediate `event_locked` notification and a
  `event_starting_soon` notification due at `starts_at - 2 hours`. If that
  reminder time has already passed, it is omitted—the lock notification
  already carries the confirmed start time.
- The creator may cancel only before the event becomes LIVE.

### LIVE

`start_event` atomically:

1. Checks `status = locked` and `starts_at <= now()`.
2. Computes/accepts a schedule for the current `going` RSVP snapshot.
3. Inserts all turns.
4. Inserts one `capture_turn_open` outbox row per turn.
5. Changes the event to LIVE.

If another worker already started it, the RPC returns an idempotent no-op.
No-going events remain LIVE with zero turns so an eligible late-going attendee
can still receive a turn.

### CAPTURED

At `ends_at`, the engine first expires any remaining pending turns, then
atomically claims LIVE → CAPTURED. CAPTURED is a short-lived finalization state:
the event window is closed, all turns are terminal, and progression has not
yet been applied. Keeping this state separate lets another invocation safely
resume after a crash.

### ARCHIVED

`archive_event` changes CAPTURED → ARCHIVED and applies recap, streak, and
badge effects in the same transaction. It normally runs in the same engine
invocation as CAPTURED; a compare-and-swap guarantees the effects run once.

For an individual capture streak:

- fulfilled turn: increment current streak and update longest streak;
- missed turn: reset current streak to zero;
- bowed-out turn: no change;
- no turn for this event: no change.

To make overlapping events and out-of-order retry recovery deterministic,
`archive_event` locks affected user rows in UUID order and recomputes current
and longest streaks from all of that user's turns on ARCHIVED events, ordered
by `(events.ends_at, events.id)`. Bowed-out turns are excluded from the
sequence. This is intentionally a small full-history query in V1; optimize
only after measurement.

The recap is derived from authoritative event, RSVP, turn, and capture data. A
zero-capture event still has a recap.

### CANCELLED

Only POLLING and LOCKED events can be cancelled in V1. Cancellation is
terminal. Pending notification jobs for the event are marked failed with
`event_cancelled`; no turns exist yet.

## 4. Event creation and invitation snapshot

`create_event` is one transaction.

For a poll it:

1. Validates group membership, title/place lengths, 2–4 options, distinct
   starts, optional ends of at least 45 minutes, and a valid deadline.
2. Creates the POLLING event and its 128-bit invite code.
3. Inserts all options.
4. Inserts one `invited` RSVP for every current group member.
5. Inserts the `poll_ref` chat message.
6. Enqueues `poll_needs_vote` for invitees other than the creator.

When the creator omits a deadline, use
`min(now() + 24 hours, earliest_option - 1 hour)`. Reject a poll whose computed
deadline is not at least five minutes in the future; that plan should be
created as a fixed-time event instead.

For a fixed event it validates one future start/end, creates the event LOCKED,
snapshots RSVPs, inserts an `event_ref` card, and enqueues lock/reminder jobs.

Redeeming an event link inserts one `invited` RSVP and grants access only to
that event. It never creates a group membership. The public bearer-link
preview exposes event/group names, options and vote counts, RSVP count, and
first names of users who explicitly responded `going`; it does not expose
phone numbers, the full invitee list, group chat, captures, or comments.

## 5. Photographer scheduling

### Initial schedule

Inputs are the event window and all RSVP rows currently equal to `going`.

```text
earliest_open = max(starts_at + 20 minutes, engine_now + 1 minute)
latest_open   = ends_at - 5 minutes
span          = latest_open - earliest_open
```

For an on-time worker, event duration is constrained to at least 45 minutes,
so this interval is non-negative. If a delayed worker discovers the event with
fewer than 30 minutes remaining, it creates no turns; an infrastructure delay
must not manufacture missed turns or damage streaks.

For `n = 1`, choose one uniform-random instant in the interval.

For `n > 1`:

1. Shuffle attendees using a cryptographically strong RNG.
2. Set `effective_gap = min(15 minutes, span / n)`.
3. Set `slack = span - effective_gap * (n - 1)`.
4. Draw `n` uniform values in `[0, slack]`, sort them, and for sorted value
   `u[i]` use `earliest_open + u[i] + i * effective_gap`.
5. Pair the resulting ordered instants with the shuffled attendees.
6. Set every `closes_at = opens_at + 5 minutes`.

This preserves randomness and a 15-minute target for normal friend groups. As
capacity tightens, the minimum gap shrinks evenly and five-minute windows may
overlap; nobody is dropped.

The scheduling module accepts an injected RNG in tests. Production uses secure
randomness; tests use a fixed seed.

### Late-going attendee

During LIVE, the engine finds `going` RSVP rows without a turn. If fewer than
30 minutes remain, it records no turn and takes no punitive action.

Otherwise it samples candidate opens from:

```text
max(now() + 1 minute, starts_at + 20 minutes) … ends_at - 5 minutes
```

It chooses the candidate with the greatest distance from existing turn opens,
then atomically inserts the turn and its outbox job. The unique
`(event_id, user_id)` constraint makes concurrent scheduling safe.

Changing LIVE RSVP from going to can't bows out an existing pending turn.
When its push job has not been sent, that job is terminally failed as
`turn_bowed_out`. Changing invited/can't to going invokes the late-attendee
rule.

## 6. Turn lifecycle and capture writes

```text
pending ── complete_capture ──► fulfilled
   ├────── bow_out_turn ──────► bowed_out
   └────── closes_at passed ──► missed
```

- A turn is secret before `opens_at`.
- Its owner can read it at/after `opens_at`.
- Other event participants can read it after `closes_at`.
- `complete_capture` and `bow_out_turn` require a pending turn owned by the
  caller and database time within `[opens_at, closes_at]`.
- V1 has no upload grace after `closes_at`. The app compresses before upload
  and starts uploading immediately after confirmation.
- Any transition out of pending terminally fails an unsent
  `capture_turn_open` job in the same transaction. The outbox worker also
  rechecks that the turn is pending and `now() < closes_at` immediately before
  sending, so a delayed worker never emits a stale camera prompt.

`capture-upload` verifies the open turn, generates the capture UUID/path, and
returns a one-use signed upload URL for:

```text
{event_id}/{user_id}/{capture_id}.jpg
```

`complete_capture` verifies that exact tuple and Storage object, inserts the
capture, and marks the turn fulfilled atomically. A failed/abandoned upload is
an orphan and is deleted after 24 hours.

On the first successful capture, `complete_capture` inserts `first_capture`
jobs for every invitee except the photographer. Unique dedupe keys handle two
nearly simultaneous captures safely.

## 7. View-once access

All capture bytes come from `capture-view`; the private bucket has no direct
read policy.

For permanent captures, the function verifies event participation/blocking
and returns a signed URL with roughly 60-second expiry.

For view-once captures:

1. Verify access with a user-scoped client.
2. Photographer: sign and return without a burn record.
3. Other viewer: reject when a `capture_views` row already exists.
4. Create the signed URL, but do not return it yet.
5. Call `claim_capture_view`, which inserts the unique burn row.
6. Return the URL only if this request won the insert; discard it otherwise.

Signing before claiming avoids burning a view when signing fails. Claiming
before returning ensures concurrent requests cannot receive two URLs. Signed
URLs remain shareable until expiry, so product copy describes view-once as a
social convention rather than screenshot-proof security.

## 8. Notification outbox

### Dedupe keys

```text
poll-needs-vote:{event_id}:{user_id}
poll-needs-decision:{event_id}:{creator_id}
event-locked:{event_id}:{user_id}
event-starting:{event_id}:{user_id}
capture-turn:{turn_id}
first-capture:{event_id}:{user_id}
```

Insertion always uses `on conflict (dedupe_key) do nothing`.

Immediately before sending, the worker rechecks semantic eligibility:

- vote-needed: event is POLLING, deadline is future, and recipient has not
  voted for any option;
- poll-decision: event is still POLLING with its deadline passed;
- event-locked: event is still LOCKED;
- starting-soon: event is LOCKED and recipient RSVP is currently `going`;
- capture-turn: turn is pending and has not closed;
- first-capture: event is still LIVE and the recipient still has an RSVP.

An ineligible job becomes failed with a machine-readable cancellation reason;
it is never sent or retried.

### Claiming

`claim_notification_jobs(limit)` runs in a transaction using
`for update skip locked`. It selects due pending jobs and processing jobs whose
two-minute lease expired, then sets:

```text
status      = processing
lease_until = now() + 2 minutes
attempts    = attempts + 1
```

The worker sends only claimed rows. It sends to every current device token for
the user. Successful Expo submissions record a JSON array mapping device-token
row IDs to provider ticket IDs, clear the lease, and mark the logical job sent.
If the user has no registered devices, the job is terminally sent with an
empty ticket array; adding a token later does not replay old notifications.

Transient failures return the job to pending with this minute-based backoff:
`1, 2, 4, 8, 15, 30`. After eight attempts it becomes failed. Permanent
invalid-token responses delete the affected `push_tokens` row and mark the job
failed when no device submission succeeded. On a partial device failure, a
retry sends only token-row IDs that do not already have a provider ticket.

Expo receipts are checked by later worker runs and stored as a JSON array. A
receipt reporting `DeviceNotRegistered` removes the matching token. A
ticket/receipt cannot provide
exactly-once delivery to a phone; the backend guarantees at-least-once
submission with logical deduplication, and the client deduplicates displayed
notifications by `dedupe_key`.

### Payload contract

Every payload includes:

```json
{
  "dedupeKey": "...",
  "kind": "...",
  "eventId": "...",
  "route": "/events/..."
}
```

A turn notification also includes `turnId` and routes to the Camera tab.
Payloads contain identifiers and short display copy only—never signed photo
URLs or private event data unnecessary for routing.

## 9. Failure and concurrency cases

- Two cron calls see one due event: one transition RPC wins; the other is a
  no-op.
- Engine crashes after a transition: notification rows were committed with
  it and remain deliverable.
- Engine crashes while sending: the lease expires and the job retries.
- RSVP changes while LIVE starts: the initial RPC handles its snapshot; the
  late-going pass catches a committed going RSVP without a turn.
- Capture and expiry race: both condition on `status = pending`; one wins.
- Two first captures race: outbox dedupe keys prevent duplicate logical jobs.
- Archive is invoked twice: only the CAPTURED → ARCHIVED winner changes
  progression.
- Clock/timezone changes on a phone: irrelevant; database time decides.
- Event engine is delayed: overdue transitions run in order in one invocation.
  A locked event with fewer than 30 minutes remaining creates no turns and
  sends no stale turn pushes, then captures/archives as appropriate.

## 10. Required tests

### Scheduling unit/property tests

- every attendee receives exactly one turn;
- every open lies within the permitted interval;
- every close is exactly five minutes later and no later than `ends_at`;
- normal-capacity gaps are at least 15 minutes;
- overloaded events reduce gaps but never drop attendees;
- same seeded RNG gives the same schedule;
- different seeds change both order and timing;
- one attendee, zero attendees, 45-minute event, and large-group cases.

### Database/RLS tests

- current group member without RSVP cannot read an old event;
- event-only invitee can read that event but not group chat/other events;
- invitee can vote before profile completion;
- voting is rejected at/after the deadline;
- direct event/turn/capture/report/outbox writes are rejected;
- users cannot update streaks or group ownership/invite codes;
- capture completion rejects mismatched event/user/path and expired turns;
- duplicate transition, archive, first-photo, and notification calls are safe;
- hidden/reported content and blocked-user content are filtered;
- deleting a creator preserves groups/events and leaves no Storage objects.

### Edge Function integration tests

- invalid/missing user JWT and cron secret are rejected;
- killed/retried workers recover notification leases;
- invalid Expo tokens are removed;
- concurrent view-once requests return one URL;
- signed capture URLs expire and cannot be minted for non-participants.

## 11. Operational visibility

Log structured fields for every invocation: `request_id`, transition/event ID,
outbox job ID, dedupe key, attempt, duration, and outcome. Never log phone
numbers, JWTs, invite codes, captions, signed URLs, or photo paths.

Minimum dashboard:

- oldest pending outbox job;
- failed jobs by kind;
- invalid push tokens removed;
- due events stuck in each state;
- turns opened without a sent notification;
- transition and notification error rate.

Alert during beta when a capture-turn job is more than two minutes late or an
event remains LOCKED five minutes after `starts_at`.
