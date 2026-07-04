# Touch Grass — Product & Launch Plan

*Working draft — July 2026*

---

## 1. The one-liner

**Calendars plan your hangouts. Touch Grass proves they happened.**

A social app for friend groups that turns real-life hangouts into a game and a shared archive. Groups plan a hangout with a dead-simple poll, and when the hangout is live, the app plays **photographer roulette**: everyone who's going gets exactly one secret, randomly-timed turn during the event — a push, 5 minutes, capture the moment from the in-app back camera only. The photos, captions, and comments land in the event thread — visible to everyone who was invited, including the people who bailed. Over time, every group builds a mapped, timestamped photo history of their friendship.

**The thesis:** BeReal proved people love authentic, time-pressured photo capture — and then died because the photos were meaningless (a random Tuesday at your desk). We anchor the same mechanic to moments that actually matter: real plans with real friends. The photo isn't the product; the *hangout* is the product. The photo is the proof.

---

## 2. What we are and what we are not

This section exists because it's the easiest way to lose. Every feature decision gets checked against it.

**We are:** a social game and memory archive for friend groups. Our surfaces are a chat, a camera, a feed, and a map. Our emotional job is FOMO, pride, and nostalgia.

**We are NOT:** a calendar. There is no month grid, no week view, no recurring events, no color-coding, no availability management. Howbout owns social calendaring with ~6M downloads and a 4.8 rating; Google and Apple own personal calendaring. They all stop at the moment the event starts. **That is exactly where we begin.** Calendars are a data source we read from (V2) and write to (V1, via "Add to calendar"), never a surface we render.

The Strava analogy: Strava doesn't compete with your shoes or your watch — it records, celebrates, and socializes the run after it happens. We are Strava for hangouts.

---

## 3. The name

"Touch Grass" is culturally perfect — it's the internet's own phrase for "go live real life," which is literally our mission. Two honest problems:

1. **The namespace is saturated.** The App Store already has "touch grass: screen time limit" (a viral app-blocker that got press coverage in Fast Company), "TOUCH GRASS: THE APP," "Go Touch Grass," "TouchGrass: Save the Earth," "Nature Unlock: Touch Grass," and — most annoyingly — "Touch Grass Connect," which is a hangout-planning app for kids and parents. Search discoverability will be a knife fight, and there's real trademark risk if any of these have registered marks (the screen-time one is big enough that it might).
2. **The phrase is a mild insult.** "Go touch grass" = "you're chronically online." Self-aware Gen Z branding can absolutely carry that, but test it.

**Options, in order of preference:**
- **Keep "Touch Grass" as the brand voice/tagline, pick a distinct app name.** E.g. the app is called something ownable, and the notification copy, badges, and marketing scream "go touch grass."
- **A twist on it:** *Grasstouchers*, *Touched Grass* (past tense = proof, which is actually the concept), *TG*, *Proof*, *Showed Up*, *IRL*, *Was There*.
- **Keep it as-is** and accept the search/trademark fight. Cheapest now, most expensive later.

Action item: do a quick EUIPO + USPTO trademark search on the shortlist before designing a logo. Costs nothing, saves a forced rebrand at 10k users.

---

## 4. Audience

**Primary: friend groups aged 16–26, students first.** Not individuals — *groups*. This matters for everything: acquisition, onboarding, metrics. Our unit of adoption is a group of 4–10 friends, and the app is worthless below ~4 active members.

Why students specifically:
- Dense social graphs: one person can realistically onboard 3 friend groups in a week
- High hangout frequency (multiple per week) → fast feedback loop on the capture game
- BeReal-native: they already understand time-window capture, streaks, and "no filters" culture — zero education needed
- Physically clustered (campuses, student houses, sports clubs) → word-of-mouth actually works
- Amsterdam is a genuinely good launch city: compact, social, bike-distance hangouts, huge student population (UvA, VU, HvA), and you're embedded in it

**Secondary (later): 25–35 "we should hang out more" professionals.** Post-university friend groups that scattered across cities and struggle to meet. Their pain is stronger (hangouts are rare and precious) but their frequency is lower, which makes the game slower. They become valuable at V2/V3 when the archive and scheduling assist matter more than the streak.

**Explicitly not the audience (for now):** families, couples, coworkers, communities of strangers. Every one of these dilutes the product. Meeting strangers is a different app category (Meetup, Timeleft) with different trust problems. Large events (50+ guests) are the one deliberate exception — not as a core audience but as the V3 monetization surface (§12), where hosts pay and the friend-group product stays untouched.

---

## 5. The core loop

One cycle, four beats. Everything in the app serves this loop:

**PLAN → SHOW UP → CAPTURE → RELIVE**

1. **Plan (low friction):** Someone drops a hangout idea into the group with 2–4 time options. Poll in chat. Time locks. One tap adds it to each person's own calendar via a standard .ics file — the user's own calendar app (Google, Apple, Outlook) does the adding, so no Google API, no OAuth, no verification review needed. Elapsed time: under a minute.
2. **Show up (the real-world beat):** The app is deliberately silent here except for one "starting soon" reminder. No check-ins, no arrival taps — you just go.
3. **Capture (the game):** Photographer roulette, **one turn per person per hangout.** The app takes everyone who RSVP'd "going" and secretly assigns each of them one random moment spread across the event window. When your moment comes, only you get the push: *"📸 You're up — 5 minutes."* In-app camera only, back camera only — no front camera, no dual capture, BeReal-style time pressure without the two-shot gimmick. No gallery uploads, ever — that's what makes a photo *proof*. Add a caption. Miss your turn → no point, and the thread shows a skipped turn. Didn't end up going? One tap on the prompt ("not here") bows you out gracefully — no photo, no penalty.
4. **Relive (the retention engine):** Photos land in the event thread — one photo per person per event. When posting, the photographer chooses: **keep it** (default — the photo joins the archive) or **view once** (each invitee can open it a single time, then it burns to a "viewed" placeholder — Snapchat-style, for the shots too candid to live forever). Everyone *invited* — including no-shows — can see, react, comment. Streaks tick up either way; a fulfilled turn is a fulfilled turn regardless of visibility choice. The event joins the group's map and timeline. Weeks later, the archive is the reason people reopen the app.

**Why each beat works:**
- One turn per person spreads the game across the whole event without ever stopping the group — only one phone comes out at a time, everyone gets exactly one shot at contributing, and not knowing when your moment comes is the fun. Random timing also prevents staging
- The 5-minute window creates urgency and authenticity — the exact mechanic BeReal proved
- No-shows seeing the photos is our sharpest feature: it's positive social pressure. The punishment for bailing isn't a lost streak, it's watching the fun you missed
- The archive compounds: unlike BeReal, whose content was disposable, ours gets *more* valuable every month

---

## 6. Full app layout — screen by screen

Four tabs. Ruthlessly few.

### Tab 1: Home (feed)
The default screen. A reverse-chronological feed of activity across all your groups:
- **Live now:** any hangout currently happening (yours or ones you were invited to) pinned at top with a live indicator and photos appearing in real time — this is the FOMO engine
- **Upcoming:** your next hangouts with countdown + open polls needing your vote (polls awaiting your vote get a badge — this is the #1 reason to open the app on a random Tuesday)
- **Recent:** completed hangouts from your groups with fresh photos/comments
Empty state (new user): "Create your first group and plan something."

### Tab 2: Groups
List of your friend groups → each group opens into:
- **Group chat** — lightweight messaging; polls and events render inline as interactive cards. This is *not* trying to replace WhatsApp; it exists so plans and their photos live in one thread
- **Plan button** (the group's primary CTA) → hangout creation flow: name it, optional place (free text only — no map pin in V1, that's a V2 feature per §9), pick 2–4 time options → poll drops into chat
- **Group archive** — grid of past hangouts + the group map (V2)
- Members, invite link, group settings

### Tab 3: Camera
Grayed out 95% of the time — and that's the point. It activates only when your turn fires during a live event you RSVP'd to. When it's your turn: full-screen, back camera only, countdown timer, shoot, caption, pick visibility (**keep** by default, or **view once**), post. One retake allowed within the window. Dead camera outside your turn = photos in this app can only mean one thing: you were really there.

### Tab 4: You (profile)
- Your streak (current + best), badge cabinet, stats (hangouts this month, capture rate, most-seen friends)
- Your personal map of everywhere you've touched grass (V2)
- Settings: notifications, privacy, connected calendar (V2), blocked users

### Key sub-screens

**Event thread (the heart of the app).** Every hangout is one continuous scrollable story: the original poll → who's coming → the photo reel appearing live (each capture in time order, credited to its photographer; view-once shots show as a sealed envelope until opened, then a "viewed" placeholder; skipped turns visible) → captions and comments → after it ends, a sealed recap card ("6 invited, 5 photos across the night, De Pijp, 3.5 hours"). This thread *is* the product. Presence and absence stay visible without shaming anyone in copy — who was in, who bowed out, and the night as it actually unfolded, shot from several different pairs of hands.

**Onboarding (3 screens max):** phone number auth → name + photo → "create a group or join with a link." The backend creates a minimal private profile row as soon as phone auth succeeds. If someone arrived via an invite link (most users will), they redeem the link and vote first, then supply their name/photo; until then the UI labels them "New member." Never put profile friction before the social payoff.

**Invite flow:** every group and every event has a 128-bit bearer-token share link. Event links are the growth weapon: "Vote on a time for Friday ⚽" opens a limited web preview showing the event, poll, RSVP count, and first names of people who explicitly said "going," with one button: get the app to vote. Redeeming an event link grants access to that event only — never the group's chat or other archive.

### Design language
**Polaroid vibe — modern and sleek.** Clean white as the overall canvas, with vibrant, fun accent colors doing the pop (a nice touch: let each group pick its own accent color, so your groups feel visually distinct). Photos render as polaroid frames — white border, caption written on the strip below, slightly imperfect rotation in the reel — which physically embodies the whole concept: every capture is an instant, unedited, one-shot print. Badges become vibrant sticker-style patches slapped onto frames and profiles, collectible rather than gamer-y. This also keeps us visually distinct from BeReal's dark monochrome, and polaroid grids photograph beautifully for TikTok/IG shares.

---

## 7. Event lifecycle (state machine)

Getting this right early saves painful refactors. Every event moves strictly forward:

```
DRAFT → POLLING → LOCKED → LIVE → CAPTURED → ARCHIVED
                     ↓ (nobody can make it / creator cancels)
                 CANCELLED
```

- **DRAFT:** creator is composing. In V1 this is local client state and is not persisted until the creator publishes.
- **POLLING:** poll is live in group chat. At the deadline (normally 24h, shortened to stay before the first option), a unique winning option auto-locks. A tie or zero-vote poll remains POLLING with voting closed until the creator chooses one of the existing options or cancels. A fixed-time event skips POLLING and is created directly as LOCKED.
- **LOCKED:** time confirmed. RSVP opens (going / can't) — anyone who never responds simply stays in the default "invited" state, which is treated identically to "can't" by the turn scheduler (no turn, no penalty, still sees the thread). "Add to calendar" button appears. If no end time was set, the window defaults to start time + 3 hours at this point. Reminder push at T-2h
- **LIVE:** event window is open. On going-live, the server atomically generates **one capture turn per "going" attendee**, spread across `start + 20 min` through `end - 5 min`. When a turn opens, only that person is pushed; a "not here" tap bows them out with no penalty.
- **CAPTURED:** the event window has ended and every generated turn is terminal (`fulfilled`, `missed`, or `bowed_out`). This is a short-lived server finalization state, which also makes crash recovery safe.
- **ARCHIVED:** recap, streaks, and badges have been finalized exactly once. Event becomes permanent in the invited users' archive.

Server-side cron/scheduled functions drive the transitions; clients never write event statuses directly. State changes and notification jobs are committed together, and a durable outbox retries pushes without sending the same logical notification twice. Push notifications are the heartbeat of the whole app — they must be reliable before anything else is polished.

---

## 8. Gamification design

Principles first, because gamification is where social apps most often turn toxic:

1. **Reward presence, never punish absence.** Streaks count *captures when you attended*. Skipping a hangout never breaks anything. The only "cost" of bailing is seeing the photos — social physics, not app punishment.
2. **Group achievements > individual achievements.** Individual streaks made BeReal feel like a chore you owed the app. Group badges ("First 10 hangouts," "Full house — everyone showed up," "4 weekends in a row") make the *group* the player, which is both healthier and stickier — you don't want to be the one who breaks the group's streak.
3. **Scarcity per person, coverage per event.** Exactly one turn per person per hangout — it can never feel like homework, because your entire obligation is one photo. But because turns are staggered across attendees, a six-person night still yields six photos from different eyes and different moments. The hard rule: never ping everyone at once. One phone out at a time keeps the game invisible to the hangout itself.

**Individual layer:** capture streak (consecutive fulfilled turns when the roulette picks you), attendance milestones (1 / 10 / 50 / 100 hangouts), fun stats (night owl, early bird, most-traveled).

**Group layer:** group streak (a hangout with ≥1 capture every X weeks — calibrate X to ~2 initially), collective patches (new neighborhood unlocked, "clean sheet" — every turn fulfilled in one hangout, first out-of-town trip).

**Patch design:** vibrant sticker-style patches — bold colors popping against the white polaroid canvas — displayed in a cabinet on profile and group pages, and slappable onto event recap cards. Shareable as images → free TikTok/IG content.

---

## 9. MVP roadmap

### V1 — "The Loop" (target: 6–8 weeks of part-time work)
Ship the smallest thing that runs the full loop end to end. Nothing else.

- Phone auth, profile (name + photo)
- Groups: create, join via link, member list
- Group chat (text only is fine)
- Hangout creation: name, place (free text), 2–4 time options
- Poll in chat: vote, auto-lock, RSVP
- "Add to calendar" (.ics export) on lock
- Event goes LIVE → photographer roulette (one random-timed turn per "going" attendee, staggered across the window) → push to that person only → back-camera-only capture with 5-min timer → caption → post ("not here" tap bows out gracefully)
- Event thread: photo wall (including missed/absent tiles), comments, reactions
- Recap card on archive
- Individual capture streak + 3 launch badges
- **Compliance:** report content, block user, delete account (Apple requires all three for UGC apps — build them in week 1, not week 7)

**Explicitly cut from V1:** calendar reading of any kind, the map, smart time suggestions, video, group badges, widgets, Android polish beyond "it works." Every one of these is a V2 conversation.

**Definition of done:** your own friend groups run 10 real hangouts through the app and people post photos without being nagged by you.

### V2 — "The Brain & The Map" (only after V1 shows retention)
- Device calendar access via expo-calendar (EventKit on iOS, Calendar Provider on Android) — reads iCloud *and* synced Google/Outlook calendars with one permission prompt, zero OAuth verification. Availability is computed on-device; event details never touch our servers
- Poll upgrades: personal conflict hints ("you're busy during option 2"), creator suggestions ("Thursday 7pm works for everyone connected")
- The map: group map + personal map of all archived hangouts
- Group streaks + full patch system
- Web preview pages for invite links (big conversion lever)
- Photo dumps: after the event archives, a 24h window to add up to 5 camera-roll photos — clearly labeled as dump photos, visually distinct from verified captures. (People will demand this; the label preserves the proof-integrity of real captures)

### V3 — "Growth & Depth" (only with real traction)
- Google Calendar cloud API (server-side free/busy) *if* device-level access proves insufficient — this is the only rung requiring Google's multi-week OAuth verification
- Year-in-review / "Grass Wrapped" (enormous shareability, ship before December)
- Home-screen widgets (next hangout countdown, latest group photo)
- Video captures (2-sec clips), voice captions
- **Touch Grass Events** — the paid host tier for 50+ guest gatherings (see §12): the primary monetization surface, built only on proven mechanics

---

## 10. Tech stack & data model

**Stack:** React Native + Expo (one codebase, both stores; expo-camera, expo-notifications, expo-calendar cover every hardware need), Supabase (Postgres + auth + storage + realtime subscriptions for live photo walls — free tier carries you past 1k users), EAS Build for store submission. Push notifications via Expo's push service. Scheduled state transitions via Supabase Edge Functions + pg_cron.

**Costs to launch:** Apple Developer $99/yr, Google Play $25 once, domain ~$15. Total under $150 until you have users worth paying for.

**Core tables (V1):**

| Table | Key fields | Notes |
|---|---|---|
| users | id, name, avatar_url, onboarding_completed_at, capture_streak, longest_streak | a minimal row is created on auth; phone number lives only in private `auth.users` |
| groups | id, name, accent_color, invite_code, created_by | |
| memberships | user_id, group_id, role, joined_at | |
| events | id, group_id, title, place_text, invite_code, status, locked_option_id, starts_at, ends_at, locked/captured/archived/cancelled timestamps | `locked_option_id` is retained for an auditable poll result; null for fixed-time events |
| event_options | id, event_id, starts_at, ends_at | 2–4 immutable choices retained after lock |
| votes | option_id, user_id | one per member per option |
| rsvps | event_id, user_id, status (invited/going/cant) | no separate "not attending" value — a member who never responds just stays 'invited', which the turn scheduler treats exactly like 'cant' (no turn), while still counting as an invitee for thread visibility and the first-photo push |
| capture_turns | id, event_id, user_id, opens_at, closes_at, status, resolved_at | one per going attendee; terminal status is fulfilled/missed/bowed_out |
| captures | id, turn_id, event_id, photographer_id, storage_path, caption, visibility (keep/view_once), hidden, taken_at, lat/lng | back camera only — one photo per turn, no front-camera field, no dual capture |
| capture_views | capture_id, viewer_id, viewed_at | tracks view-once burns; one row per viewer |
| comments | id, event_id, author_id, body, hidden | |
| reactions | id, capture_id/comment_id, user_id, emoji | emoji on captures or comments |
| messages | id, group_id, sender_id, body, type (text/poll_ref/event_ref), event_id, hidden | chat |
| badges / user_badges | | seed 3, grow later |
| push_tokens | id, user_id, token, platform | one row per device; Prompt 8 |
| notification_outbox | dedupe_key, kind, user_id, event_id, turn_id, due_at, status, attempts | durable push delivery and retries |
| reports | id, reporter_id, capture_id/comment_id/message_id, reason, status | moderation queue; Prompt 16 |
| blocks | id, blocker_id, blocked_id | hides content both ways; Prompt 16 |

Row-level security on everything: you can only read data for groups you're a member of, plus events you were invited to. Photos in private storage buckets with signed URLs — a leaked URL to a friend group's photo archive would be a trust-ending incident.

---

## 11. Go-to-market

**Phase 0 — Validate before code (2 weekends, €0).** Run the ritual manually with your own friend groups: a WhatsApp group where you fire "📸 5 minutes, go" at random moments during hangouts. If your own friends won't play the manual version, no app will fix that — and you'll have learned it for free. If they *do* play, screen-record everything; it's your first marketing content.

**Phase 1 — Amsterdam beta (launch month).** Target: 20–30 complete friend groups, not 200 scattered individuals. Sources you personally have: your D&D table, the Laurierboom chess crowd, football groups, UvA/ABS classmates, study associations. Seed via TestFlight. Success metric: groups that run ≥3 hangouts through the app in their first month without you in the group chat pushing them.

**Phase 2 — Student network effects.** Student associations and sports clubs are pre-formed friend groups with weekly scheduled hangouts — the perfect substrate. Offer boards a free "association group" with custom patches. One borrel through the app exposes 30 people at once. Intro weeks (August, in Amsterdam) are the single highest-density group-formation moment of the year — **this is a real deadline worth building toward.**

**Phase 3 — Content-led growth.** The product generates its own content: candid back-camera hangout photos, recap cards, patch unlocks, group maps. TikTok/IG formats that write themselves: "POV: the Touch Grass notification goes off mid-dinner," group streak drama, year-in-review reveals. You own a camera and a media business (JV Impact Media) — the launch content is a weekend of shooting, not a budget line. Every share link and recap card carries the app referral.

**Growth mechanics built into the product (more important than any campaign):**
1. Event invite links — "vote on Friday's plan" is a concrete 5-second reason to install, not an abstract "join my calendar"
2. No-show FOMO — invitees who bailed get the photo notifications; the app markets itself to the people who *didn't* come
3. Recap cards + patches designed to be screenshotted and posted to stories

**Positioning language:** never say "calendar app." Say: *"The shared camera roll of your friend group — built automatically, one hangout at a time."* Anti-BeReal angle for press/TikTok: "BeReal made you photograph your desk. We only care when you're actually living."

---

## 12. Monetization (deliberately later)

Nothing paywalled until retention is proven — a social app that charges before it's loved just dies quietly. The core principle: **friend groups are free, forever.** The money comes from people hosting at scale.

**Primary model — Touch Grass Events (host tier, 50+ guests).** Event planners, party hosts, student associations, weddings, club nights, and festivals pay to run their event through the app; guests join free via a link or QR at the door. The roulette scales beautifully to a crowd: dozens of guests each get one secret turn across the night, producing a crowd-shot polaroid reel of the whole party from fifty different perspectives — this is the digital successor to disposable cameras on wedding tables, a thing people already pay for. What hosts get: guest capacity beyond the friend-group cap, custom event accent color and branding, a custom event patch for attendees, a live polaroid-reel slideshow to throw on a screen at the venue, full-quality photo export afterward, and the recap. Pricing instinct: per-event fee (~€19–49 depending on size) or a subscription for repeat organizers; hosts have budgets and the willingness to pay sits at the event level, so individuals never hit a paywall.

Two things to hold onto with this model. First, sequencing: 50+ mostly-stranger events change the trust, moderation, and privacy dynamics that the friend-group product is built on — so Events is a **V3 revenue surface, not a product pivot**; the core app stays a friend-group product (§4 still stands), and big events are a container bolted onto proven mechanics. Second, it's actually a growth engine disguised as revenue: every paid event exposes 50+ new people to the capture game in its most fun form, and they leave with the app installed and a reel they appear in.

**Secondary parking lot:** printed photo-book export of a trip or event (real COGS, real margin, genuinely wanted); smart scheduling across connected calendars as a premium utility if demand shows up.

- **Never:** ads in the feed, selling data, pay-to-restore-streak (the dark-pattern graveyard)

---

## 13. Decisions and open questions

**Product:**
1. Turn scheduling — **decided for V1:** randomized across `starts_at + 20 min` through `ends_at - 5 min`; target 15-minute gaps, reduce the gap evenly when capacity is tight, never drop an attendee. Tune with beta data.
2. Late "going" RSVP — **decided for V1:** generate a turn if at least 30 minutes remain; otherwise they still retain thread access but receive no turn.
3. What does a no-capture hangout look like? If every turn is missed or bowed out, is the event a sad empty thread? (Recommend: recap card still generates; maybe offer one shared "group photo" grace turn in the last 30 min if zero captures happened.)
4. Solo/duo hangouts — minimum group size for the game? (Recommend: game needs ≥2 going; 1:1 hangouts still work, the reel is just two photos.)
5. Photo visibility — **decided through V2:** invited-only. Event access comes from an RSVP row, not current group membership.
6. Fixed-time events — **decided for V1:** allowed; they are created directly in LOCKED with the same RSVP and notification machinery.
7. View-once photos — **decided for V1:** photographer retains access; they count numerically in the recap but are excluded from archive grids/maps; screenshot detection is V2 and copy must not promise technical prevention.
8. Recurring hangouts (weekly football) — V1 shortcut ("duplicate last event") or true recurrence? (Recommend: duplicate button; recurrence is calendar-brain creeping in.)

**Trust & safety:**
9. Underage users: 16+ or 13+ with parental-consent flows? (13+ = COPPA/GDPR-K complexity; recommend 16+ at launch, it's also honest about the audience.)
10. Moderation reality: who reviews reported photos at 2am? (V1: auto-hide on report + founder review queue. Fine at small scale, needs a plan by 10k users.)
11. Location precision on the map: exact pin or neighborhood-level fuzz? (Recommend: exact for the group, fuzzed if any future public surface exists. Revisit at V2.)

**Legal/admin:**
12. Name/trademark decision (§3) — before any branding work
13. GDPR: you're EU-based with EU users from day one. Privacy policy, data-deletion flow, EU data residency (Supabase offers EU regions — pick one at project creation, it's painful to migrate later)
14. Entity: when do you incorporate? (Fine to build as individuals; incorporate before the app stores list a legal entity and definitely before any revenue. Dutch B.V. vs. keeping it simple — a later conversation.)

**Team & execution:**
15. Who owns what between you and your friend? (Suggested split: one owns product/design/growth, one owns build/infra — but *decide explicitly*, co-founder ambiguity kills more apps than competitors do.)
16. Your PMI program starts between July and October. What does the app get — evenings? weekends? Is your friend full-time on it? Scope V1 to the *real* hours available, not the hoped-for ones.
17. Kill criteria — agree now: if after 8 weeks of beta, fewer than X groups run 3+ hangouts organically, what do you do? Writing this down while optimistic prevents zombie-project drift later.

---

## 14. Metrics that matter

Ignore downloads. The dashboard, in order:

1. **Activated groups** — groups with ≥4 members and ≥1 completed (archived) hangout. The only acquisition number that counts.
2. **Hangouts per active group per month** — the core health metric. Target ≥3.
3. **Turn fulfillment rate** — % of turns (excluding "not here" bow-outs) that end in a posted photo. Below ~60% means the mechanic is annoying, the windows are too short, or notifications are failing.
4. **Poll→Lock conversion** — % of polls that become locked events. Low = planning friction or dead groups.
5. **No-show engagement** — do invitees who didn't attend view/react to the photos? This validates the FOMO engine, our sharpest claim.
6. **W4 group retention** — % of activated groups still completing hangouts a month later. This number decides whether anything else matters.

---

## 15. Top risks, honestly ranked

1. **Cold-start / group adoption** (the big one). Mitigations: invite-link-first onboarding, event links as the hook, student-association seeding, manual validation before code.
2. **Novelty decay** — BeReal's fate. Mitigations: capture scarcity, the compounding archive (our content appreciates; theirs was disposable), group-level progression, seasonal moments (Wrapped).
3. **Capture friction ruins hangouts** — the mechanic must feel like a 30-second burst of fun, not an interruption. Mitigation: one turn per person, one phone out at a time, never in the first 20 minutes, a graceful "not here" escape, and relentless tuning of turn spacing from beta feedback.
4. **Howbout adds a capture game.** Possible, but it cuts against their identity as a planning utility, and their 6M users didn't sign up for surprise camera prompts. Our defense is being *the* game, not a feature.
5. **Founder bandwidth** — PMI program + thesis endgame vs. an app that needs nights and weekends. Mitigation: brutal V1 scope, explicit ownership split, the kill criteria in §13.
6. **Trust incident** — a photo leak or privacy failure in an app built on intimate friend moments is unrecoverable. Mitigation: RLS everywhere, signed URLs, invited-only visibility as a hard rule, GDPR hygiene from day 1.

---

## 16. First 30 days — concrete sequence

**Week 1:** Manual validation weekend #1 (WhatsApp ritual). Trademark search on name shortlist. Decide name. Agree founder split + kill criteria. Create Supabase project (EU region), Expo project, repo.

**Week 2:** Manual validation weekend #2. Build: auth, groups, invite links, chat skeleton. Design: pick the visual language (one evening, three reference boards, decide).

**Week 3:** Build: event creation, polls, lock flow, .ics export. Draft privacy policy (template + GDPR pass).

**Week 4:** Build: the capture engine — LIVE state, the turn scheduler (one random-timed turn per attendee with minimum gaps), push notifications, back-camera-only capture, 5-min timer, the "not here" bow-out, photo reel. This is the hardest and most important week; everything before it was scaffolding.

**Weeks 5–8:** Comments, streaks, badges, recap cards, report/block/delete-account, polish. TestFlight to your own groups. Apple Developer account submitted week 5 (review + compliance back-and-forth takes time).

**Week 8+:** Beta with 20–30 Amsterdam groups. Watch metric #2 like a hawk. Build toward intro-week (August) as the public moment.

---

*Backend contracts now live in `SCHEMA.sql` and `EVENT_ENGINE.md`. Next artifacts: (1) executable Supabase migrations + pgTAP tests, and (2) Figma wireframes of the four tabs + event thread.*
