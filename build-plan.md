# Touch Grass — V1 Build Plan (prompt by prompt)

*Companion to the product plan. This is the order you build in, with the actual prompts you'll give Claude Code. One prompt = one vertical slice you can test on a phone before moving on.*

---

## How to work (read this once, it saves weeks)

1. **One slice per prompt.** Never ask for "the groups feature and the chat." Ask for one thing, run it on a device, commit, then ask for the next. AI-assisted builds go wrong when the diff is too big to verify.
2. **Keep two living context files in the repo** and paste/reference them in every prompt:
   - `SCHEMA.sql` — the current database schema + RLS policies
   - `PRODUCT.md` — the product contract
   - `EVENT_ENGINE.md` — lifecycle, scheduling, notification, and retry semantics
   With Claude Code these live in the repo so it reads them itself; just say "read SCHEMA.sql and EVENT_ENGINE.md first."
3. **Ownership split (from §16 of the plan):** Builder runs prompts 1–19 in order. Product/design person runs the parallel track (bottom of this doc) — design language, copy, privacy policy, beta recruiting — so nobody is blocked on the other.
4. **Definition of done for every prompt:** it works on a real phone (not just simulator), it's committed, and the schema file is updated if tables changed.

---

## A note on Liquid Glass (iOS 26)

We're getting Apple's Liquid Glass design material for free through Expo — no Swift required:

- **`expo-glass-effect`** ships `GlassView` and `GlassContainer`, which wrap the real native `UIVisualEffectView` — actual system glass, not a faked blur. `GlassContainer` also handles the "viscous" merge effect where nearby glass elements visually blend into one shape as they approach each other.
- **`NativeTabs`** (Expo Router v6, used in Prompt 1) renders our 4-tab bar as the literal system tab bar. On iOS 26 that's Liquid Glass automatically; on iOS 18 and earlier it's the standard tab bar; on Android it's Material 3 — zero platform conditionals needed.
- Both fall back gracefully to a plain view below iOS 26 or on Android, so there's no fallback logic to write ourselves.
- Group accent colors (Prompt 4) can tint glass panels directly via `GlassView`'s `tint` prop — glass surfaces stay visually distinct per group, same as the rest of the UI.
- Two build requirements: compiling with Xcode 26 (EAS Build defaults to this for Expo SDK 54 projects), and calling `isGlassEffectAPIAvailable()` at runtime before using `GlassView`, since some early iOS 26 betas didn't have the API and would otherwise crash.

Practical effect on the plan: any prompt touching cards, sheets, or overlays (event thread, camera turn prompt, recap card) can reach for `GlassView`/`GlassContainer` instead of a custom blur implementation. Worth deciding with your design co-founder which surfaces actually get glass — it's a strong effect and Apple's own guidance is to use it sparingly.

---

## Block 0 — Manual setup (no prompts, ~2 hours, do together)

These are accounts and clicks, not code:

- Create the Supabase project — **EU region, decided at creation** (painful to migrate later)
- Create the GitHub repo
- Apple Developer account application ($99 — submit now, approval takes days)
- Google Play account ($25)
- Install: Node, Expo CLI, EAS CLI, Supabase CLI
- Keep `PRODUCT.md`, `SCHEMA.sql`, and `EVENT_ENGINE.md` at the repository root

---

## Week 1–2 — Foundation

### Prompt 1: Project scaffold
> Create a new Expo (React Native, TypeScript) app called Touch Grass with expo-router, using NativeTabs (Expo Router v6) for the 4-tab layout so the tab bar renders as the real system tab bar — Liquid Glass on iOS 26, standard tab bar on older iOS, Material 3 on Android — with no platform-specific code needed. Tabs: Home, Groups, Camera, You — placeholder screens only. Add the Supabase JS client configured from env vars, ESLint + Prettier, and a basic light theme file (clean white canvas, accent color as a variable). Read PRODUCT.md §6 for the tab structure.

*Done when: app runs on your phone with 4 empty tabs.*

### Prompt 2: Database schema + RLS
> Read PRODUCT.md §10, SCHEMA.sql, and EVENT_ENGINE.md. Turn SCHEMA.sql into ordered Supabase migrations, including every table, helper, RLS policy, storage rule, Realtime publication, and seed. Preserve invite-snapshot event access, atomic RPC boundaries, private capture storage, and the notification outbox. Add pgTAP tests proving cross-group/event isolation and forbidden direct writes. SCHEMA.sql remains the living reference; migrations are the executable source of truth.

*Done when: migration applies cleanly and you've manually tested that user A cannot select user B's group data. This is prompt #2 on purpose — everything else builds on it, and RLS bolted on later is how trust incidents happen (risk #6).*

### Prompt 3: Phone auth + profile
> Implement Supabase phone/OTP auth: enter number → code → session persisted. The auth trigger creates a minimal users row immediately. For normal entry, collect name + optional avatar; for invite-link entry, redeem and vote first, then complete the profile. Keep it to 3 screens max per PRODUCT.md onboarding rules.

### Prompt 4: Groups — create, invite link, join, members
> Build the Groups tab using the atomic create_group and join_group_with_code RPCs: create a group (name + accent color picker), use its 128-bit invite code, join via deep link (touchgrass://join/CODE and a universal https link), member list. Joining via link while logged out should route through auth and land back in the group. Group accent color should tint that group's screens.

*Done when: your co-founder joins your group from a link on their own phone.*

---

## Week 2–3 — Planning loop

### Prompt 5: Group chat
> Add lightweight realtime chat inside a group using Supabase Realtime: text messages only, messages table already exists. Message types include text / poll_ref / event_ref — render placeholders for the last two, they'll become interactive cards in the next prompts. No read receipts, no typing indicators, no media. This is not WhatsApp.

### Prompt 6: Hangout creation + poll
> Build the Plan flow from a group using one atomic create_event RPC: name, optional free-text place, and either 2–4 time options or one fixed time. A poll event enters POLLING and creates its poll card + RSVP snapshot together. A fixed event enters LOCKED directly. Every event receives a 128-bit event-only invite code.

### Prompt 7: Lock flow + RSVP + calendar export
> Implement POLLING → LOCKED exactly as EVENT_ENGINE.md specifies: a unique winner auto-locks at the deadline; tie/zero-vote polls close voting, notify the creator, and remain POLLING until the creator chooses an existing option or cancels. Locking stores locked_option_id and atomically enqueues lock + T-2h notifications. Use the respond_to_event RPC for going/can't. Generate/share a standard .ics file client-side.

*Done when: a poll you create on one phone locks itself, and the .ics lands in Apple/Google Calendar on another.*

---

## Week 3–4 — The hard part: notifications + the capture engine

Everything before this was scaffolding (the plan says so itself). Budget the most time here.

### Prompt 8: Push notification infrastructure
> Set up Expo push notifications end to end: token registration, deep-link handling, and the durable notification_outbox worker from EVENT_ENGINE.md. Claim jobs with leases, use dedupe keys, retry transient failures, and delete permanently invalid Expo tokens. Test vote-needed, poll-decision, lock, T-2h, and capture-turn notifications, including worker crashes and retries.

*Done when: you can reliably push both phones, including when the app is killed. Do not proceed until this is boring.*

### Prompt 9: The turn scheduler
> Read PRODUCT.md §§5/7/8 and EVENT_ENGINE.md. Implement the idempotent event engine, atomic LIVE transition, turn-spacing algorithm, late-going behavior, end-of-window CAPTURED transition, ARCHIVED finalization, and outbox jobs. Write deterministic unit/property tests for spacing plus database tests for duplicate cron invocations.

### Prompt 10: The camera
> Build the Camera tab as specified, but route writes through capture-upload and complete_capture: request a one-use signed upload URL for the exact server-generated path, upload, then atomically create the capture and fulfill the turn. Use bow_out_turn for "not here." Never insert captures or update turns directly.

*Done when: a real turn fires at a random time during a fake 1-hour event and both of you have posted a real capture from it.*

### Prompt 11: Event thread + live photo reel
> Build the event thread screen — the heart of the app per PRODUCT.md §6. Fetch photo bytes only through capture-view. For view-once, sign first, atomically claim the view, and return the URL only to the winning request; concurrent/retried opens must not yield two URLs. The photographer always keeps access.

---

## Week 5–6 — Closing the loop

### Prompt 12: Comments + reactions
> Add comments and emoji reactions on the event thread, visible to everyone invited — including people who RSVP'd can't (that's the FOMO engine, it's deliberate). Push a notification to invitees when the first photo of an event lands.

### Prompt 13: Archive + recap card
> Implement finalization per EVENT_ENGINE.md: at ends_at, expire pending turns and claim LIVE → CAPTURED; then finalize CAPTURED → ARCHIVED with recap/streak/badge effects exactly once. Render the recap as a shareable image client-side. If zero captures happened, the recap still exists.

### Prompt 14: Streaks + launch badges
> On ARCHIVED, award progress: individual capture streak = consecutive fulfilled turns when selected (bow-outs and skipped hangouts never break it — reward presence, never punish absence, per §8). Seed 3 badges (e.g. First Capture, 10 Hangouts, Clean Sheet) as sticker-style patches. Show streak + badge cabinet on the You tab with basic stats: hangouts this month, capture rate.

### Prompt 15: Home feed
> Build the Home tab: Live now (pinned, realtime photos), Upcoming (countdowns + polls awaiting my vote, badged), Recent (archived hangouts with fresh activity). Empty state: "Create your first group and plan something."

---

## Week 6–7 — Compliance + ship

### Prompt 16: Report, block, delete account
> Build report_content as an atomic RPC that validates access, creates the report, and auto-hides the target capture/comment/message. Build blocking. For account deletion, transfer each owned group and nonterminal event to its oldest remaining member (or delete an empty group), delete authored text, remove storage objects, then delete auth; terminal shared history retains nullable creator provenance.

### Prompt 17: Onboarding + invite-link entry
> Polish entry per PRODUCT.md §6: the bearer-token preview exposes only the event/poll, RSVP count, and first names of explicit "going" responses. After phone auth, join_event_with_code creates event-only access; vote first and finish the profile afterward.

### Prompt 18: Hardening pass
> Audit the whole app: RLS policies vs every query, signed URL expiry on photos, notification edge cases (timezones, killed app, denied permissions), the state machine against §7 including CANCELLED, and error/empty/loading states on every screen. Produce a checklist of findings and fix them.

### Prompt 19: EAS build + TestFlight
> Set up EAS Build profiles, app icons/splash from our design files, App Store privacy labels (photos, location, contacts we don't use), and produce a TestFlight build. Draft the App Store review notes explaining the camera-only-during-events mechanic so review doesn't flag it as broken.

---

## Parallel track (product/design co-founder, no code)

- **Weeks 1–2:** Manual WhatsApp validation ×2 weekends (Phase 0 — this is the kill-criteria data). Trademark search + name decision. Three visual reference boards → decide the design language in one evening.
- **Weeks 2–3:** Figma wireframes of the 4 tabs + event thread (feed these to prompts 10, 11, 15 as screenshots — Claude Code builds to mockups far better than to descriptions). Privacy policy draft (template + GDPR pass).
- **Weeks 4–6:** Notification + in-app copy (the "📸 You're up" voice is the brand). Badge/patch artwork. Recruit the 20–30 Amsterdam beta groups.
- **Weeks 7–8:** App Store assets (screenshots, description), beta onboarding guide, launch content shoot.

---

## Rules of engagement with the AI

- If a prompt's output doesn't work in ~3 rounds of fixes, revert and re-prompt smaller. Don't debug a mess forward.
- After any schema change: "update SCHEMA.sql to match the migrations."
- Before prompts 7–13, say: "read EVENT_ENGINE.md and PRODUCT.md sections 5, 7 and 8 before writing code."
- Weekly, run: "review the codebase for security issues, especially RLS gaps and unsigned photo URLs."

## What you never prompt for (V1 cut list — hold the line)

Calendar reading, the map, smart time suggestions, video, group badges, widgets, photo dumps, Android polish beyond "it works," monetization anything. Each of these is a V2 conversation *after* 10 real hangouts have run through the app.
