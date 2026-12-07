# Project context — TRACE

Orientation for anyone (human or agent) arriving cold. Read this once, then work from
the real specs. **This file is narrative, not authoritative** — where it disagrees with
`docs/product/PRD.md`, `docs/engineering/*` or `design/DESIGN.md`, those win, and this
file is the one to fix.

---

## What is being built

An offline-first iOS app for motorcyclists. It records rides, tracks money, and
watches the bike's upkeep — and it joins those three things, which nothing else does.

Three pillars:
- **Route** — GPS recording, replay, distance, climb, speed.
- **Money** — fuel, tolls, food, parts. Integer paise, never synced anywhere.
- **Bike ops** — service intervals off the odometer, document expiry (insurance, PUC,
  RC, DL) off dates.

The differentiator is **fusion**: when a ride closes, expenses logged inside its time
window attach to it automatically. "What did Lonavala cost?" becomes one object —
86.4 km, 2h 14m, 624 m climb, ₹480, 13.9 km/L. Strava knows the route. A bank app
knows the money. Nothing joins them.

The second differentiator is **capture that survives reality**: one press of the
iPhone 16 Action Button writes an entry and returns. No unlock, no form, no network.
Gloves on, at a pump, with a queue behind. If capture takes more than one press, the
product has failed its own premise.

## Who it is for

Arnav Parmaj — the owner, the sole developer, and the primary user. Computer
Engineering student in Mumbai, rides a motorcycle for both commute and weekend ghat
runs, currently hand-logs fuel in a notes app. Builds on an M4 MacBook Pro, targets
his own iPhone 16.

Secondary, at v2: 3-5 riding friends, each with their own account and their own data.

Explicitly not for: car drivers, cyclists, delivery fleets, or anyone wanting a
social feed.

## Why it looks the way it does

The design language is **OLED Splice** — the structure of an instrument cluster with
the typography and attitude of agit-print poster work, on a true-black ground.

Three constraints produced it, and they are not negotiable:
- **`#000000` ground.** OLED pixels are then genuinely off. Battery matters on a ride.
- **No large filled colour fields.** Outlines and hairlines, not slabs. A filled
  button is lit pixels; a bordered one is not.
- **Red is reserved** for overdue and expired states. The earlier favourite direction
  (pure Agit-Print) was rejected for exactly this: it spent red on decoration, leaving
  no alarm colour for an app whose whole ops pillar is deadline states.

The agit-print character survives as *unlit* structure — hairline diagonals, numbered
section chips, stencil slugs, condensed Oswald numerals.

## The constraint that shapes everything

The app ships on a **free Apple Developer account**. That means: no push, no
iCloud/CloudKit, no HomeKit, re-sign from Xcode
every 7 days, three sideloaded apps maximum, and no sustainable way to install on
anyone else's phone.

This is a feature, not only a limitation. It forces genuine offline-first design,
which is what the product wanted anyway. Everything needing a server — friend
sharing, leaderboards, sync — is deferred to v2, behind a single $99/yr unlock.

Never propose a solution requiring a paid entitlement without saying so out loud.

## Product shape, stated once

This is a **multi-tenant product launching with one user**, not a personal app with
sharing bolted on. Public release is real future scope. Therefore v1 is built
sync-ready even while fully offline: UUIDs not autoincrements, `ownerID` on every
record, timestamps, soft deletes, and a `CurrentUser` abstraction with a local stub.
That discipline costs an afternoon now and a data-layer rewrite later.

One promise is permanent and overrides convenience: **money is owner-only** (decision 103).
`Expense` is `syncScope = .localOnly`, enforced at the model layer. It is never shown to
another user, shared or used in analytics. Device backup and the owner's own paired
devices (the watch) are allowed.

## Where things stand

**Latest (2026-12-06), watch wave 3 started.** S3.1 (phone side: `ledger` and `rides` context keys, `rideDetail` over `sendMessage`, `expenseEdit` and `expenseDelete` handlers with the conflict rules, decisions 112-113) is built on `feat/watch-s3-1-payloads` with tests and no watch screen. S3.2 (watch rides: list, stats, route and height, 10 cached routes, PHONE NEEDED, decision 114) is on `feat/watch-s3-2-rides`, stacked on S3.1; debug `-sampleSnapshot -openRides` or `-openRide <0-4>` (`-sampleNoRides`, `-sampleRidesEmpty`, `-sampleNoCache`). S3.3 (watch money view, edit amount or category, hold to delete, CHANGED ON PHONE once, decision 115) is on `feat/watch-s3-3-money-view`, stacked on S3.2; debug `-openMoney`, `-openExpense <0-5>`, `-openEditAmount <n>`, `-openEditCategory <n>`, `-sampleNoLedger`, `-sampleLedgerEmpty`, `-sampleChanged`, `-sampleEditQueued`, `-scrollBottom`. Watch UI tests: `xcodebuild test -scheme TRACEWatch` on a watch simulator.

**Earlier (2026-12-06), watch wave 2 started.** S2.1 (phone handlers for task done, snooze and odometer, refusals reported through `WidgetSnapshot.rejected`, decision 110) is built with tests and no watch screen; `-watchSample taskDone` or `snooze` drives it. S2.1 is merged (PR 15). S2.2 (watch tasks: due ring, DUE list, task screen, crown-confirm MARK DONE, SNOOZE 7 DAYS only when due soon or overdue; a refusal shows PHONE REFUSED IT) is built on `feat/watch-s2-2-tasks`; S2.3 (watch odometer with the crown, read-only documents, REFUSED BY PHONE footer, decision 111) is built on `feat/watch-s2-3-odometer-docs`, stacked on S2.2.

**Earlier (2026-12-06), Apple Watch build started.** Staged per `docs/product/WATCH-ROADMAP.md`. S1.0 (targets, signing, phone link, snapshot to the watch) is merged; S1.1 (durable inbox with ack, log matched to its ride by tap time) is merged. S1.2 (watch home with LOG, outbox and haptics) is merged. S1.3 (complications) was built, then parked as future scope (decision 108). S1.4 (add expenses with presets and the crown) is merged. S1.5 (the Dial restyle from mockup B: gauge ring on the watch home, rounded pills, Oswald; the amount screen is the big number with the crown and tap-to-cycle step, decision 109) is merged, so wave 1 is done. The free account signs and installs the watch app and its widget extension (4 App IDs).

**Earlier (2026-12-06), Apple Watch planned.** The owner chose a dependent companion (phone stays the only recorder, no watch GPS, optional mirroring set in Settings), four waves, owner-only money, and to skip the dogfood. Plan: `docs/product/WATCH-PLAN.md` (decisions 102-104).

**Latest (2026-11-15), Ride mode on the handlebar.** Since 7 Nov: ride speed and map-line fixes (decisions 84, 87), landscape Ride mode with Apple Music controls (85), no backend for now (86). 15 Nov: LOCK button turns the screen off in-app, hold 1 s to wake (88); top bar is LOCK and CLOSE only, PAUSE sits beside HOLD TO STOP (89); portrait has the telemetry / music swipe pane too (90). The rider's mount covers the hardware buttons: every control must be on screen. Phone is now the new iPhone (see memory `device-run`). Home-screen widgets built (decision 91): `TRACEHome` small and medium with 8 states by priority, `TRACEStart` tile; `-widgetGallery` launch argument shows every state in the simulator. Widget taps open the screen each state shows, LOG confirms with a LOGGED label and a notification, and NEXT DUE opens a read-only task page with MARK DONE (decisions 92–94); snooze built (decision 97: a stored quiet period, due state stays computed). Dynamic Type capped at the window so sheets hold it (95–96). Lock-screen widgets added (decision 99: the same widget in circular, rectangular and inline). Map navigation is parked on branch `future/ride-map` (decision 98). Phone checks M3–M7 passed (owner, 2026-11-16; M7 = a 200 km ride opens fast, last trip cost shows from a cold open). Not yet checked on the phone's home screen. Not yet checked on the phone: lock brightness and heat, music page fit in portrait, parked speed reading 0.

**Earlier (2026-11-01), M8 ship hardening in progress.** 1 Nov: ride-mode LOG button and draft discard (decision 79); speed spikes at ride start fixed in `Fix.init` (decision 80, install and ride to confirm); ride-mode CLOSE now top-right; Today, Money, Bike and Rides errors carry RETRY, Bike SERVICE and DOCUMENTS have empty lines; phone crash logs checked, none for TRACE. VoiceOver pass done (I-08). Superseded 2026-11-16: Dynamic Type (decisions 81, 95, 96), airplane replay and the phone checks are all closed; see Latest.

**Earlier (2026-10-29).** Read `docs/engineering/current_issues.md` first: it lists
every open and resolved issue. The "Next session" plan below is historic: every item on it is done (see Latest, 2026-11-16). Simulator tests for M7 are in (`TRACEUITests/ReplayTimingTests.swift`): cold open 8.2 s
and the offline map pass; the 200 km ride detail takes about 2.2 s (map) to 3.3 s (elevation) against the 2 s exit, so
profile `RideSheet.loadReview()` (main-thread work) next. Debug launch arguments for tests only: `-seedLongRide`,
`-forceOffline`, `-restoreFrom <dir>` with `-localStubOwnerID <uuid>` (`TRACE/Support/DebugSeed.swift`).
Close buttons: every sheet has CLOSE top-right now (I-04; ExpenseSheet was the odd one out).
Design critique (I-07): 6 major fixes are in code (location denied, Today clock, undo bar, tappable DUE, keypad replace,
Money arrows; decisions 77, 78). Next on I-07: undo bar for trip reset / detach / deletes, then items 7–22.
Next session: (1) the rest of I-07; (2) the 200 km open; (3) audit finding I-01 (decision 73); (4) phone checks (include I-04, I-07): M3 real pump, M4 km/L by hand, M6 mount,
M7 timings and airplane replay, M8 steps 4-8. Reinstall on the phone every ~7 days, over the top, never uninstall.

Done: M0 scaffold, M0.5 App Groups spike (they work), M1 foundation: all models in two
stores (synced / local-only money), `CurrentUser` stub, generic owner-scoped
`Repository<T>`, design tokens + bundled fonts, empty 4-tab shell on true black,
12 tests green.

**M2, the recorder, is DONE (2026-10-23).** `TRACE/Recorder/`: `RideStats` (distance,
stops, climb, polyline; pure and unit-tested), `LocationService` (1 Hz GPS + barometer),
`RideRecorder` (start / pause / resume / stop / 15s autosave / 30-min auto-close / kill
recovery), a debug screen on the TODAY tab with haptics, and a plain ride list on RIDES
(stand-in; the real S06 is M7). 31 tests green. Passed on a real 78-min, 31 km ride:
force-kill recovered with ≤6 s lost, GPS 1 Hz throughout, battery 6.9%/h (decision 55).
Known: barometric climb reads high (252 m on a route spanning ~60 m), tune before M7's
elevation profile. Planned additions: speed-coloured route (M7), trip meters A/B (M5).
**M3 is DONE: the Action Button works on the iPhone and the real-pump test passed (event recorded 2026-11-01, owner confirmed 2026-11-16).** `TRACE/Capture/`: `Capture` + `LogEntryIntent` (decisions 57–59).

**M5 is DONE (code 2026-10-23; notification shown 2026-11-01, phone check passed 2026-11-16).** `TRACE/Bike/`: `Due` (computed due
state), `Garage` (bike, odometer, trip meters A/B, tasks, mark done, documents),
`Reminders` (local notifications). Bike tab (S11) with add-bike, odometer sheet (S14),
task sheet + mark done (S12/S09), document sheet with attachment (S13); Today gained
03 DUE. Service cost no longer lives on the syncable `ServiceEvent` (decision 60).
51 tests green.

**M4 is DONE (code 2026-10-24; km/L by hand passed on the phone 2026-11-16).** `TRACE/Money/Ledger.swift`: fusion
on ride close, attach / detach, km/L between consecutive full fills with odometer
(decision 64). One S08 editor for drafts, new and existing expenses (`ExpenseSheet`),
Money tab (S10: period total, by category, km/L chart, entries), `RideSheet` as the
recap after a ride and as ride detail from RIDES. 55 tests green.
Design-match pass (decision 65): hotter P3 amber, visible diagonals, chip section heads,
outlined primary buttons, Today 04 THIS WEEK + 05 RECENT, Money / recap / ride view per
the prototype canvas.

**M7 is DONE (code 2026-10-24; phone timings passed 2026-11-16).** `TRACE/Review/`: ride analysis, personal
bests, place names, route map with offline fallback. RIDES is now S06 (12-week chart, PBs, month
list); a ride opens S07 (map, elevation, speed bands, stops, splits, cost, delete). Checked on a
copy of the real 31 km ride. 63 tests green. Simulator run 2026-10-29: cold open 8.2 s, offline map OK, 200 km ride detail 2.2 s map / 3.3 s elevation (over 2 s, I-02 in `docs/engineering/current_issues.md`); M4 rules covered by `LedgerTests`; M5 notification worked per the user. Climb left as is (decision 66). S15 dropped (decision 72).
The simulator timings above are historic; the phone timings (a 200 km ride opens fast, last trip cost shows from a cold open) passed 2026-11-16.

**M6 is DONE (code 2026-10-24; handlebar mount check passed 2026-11-16, daylight reading fine; gloved logging not tried).** `RideModeView` is S03 (gauge, tap to log,
hold to stop, pause, S04 recovery); the debug screen is gone. `TRACEWidgets` is the S18 Live
Activity with a LOG button running `LogEntryIntent` (decision 68). Signed device build passes.

**M8 ship hardening (started 2026-10-24; only the ship checklist item "zero rides lost" is open, see ROADMAP).** All 18 screens mocked on the "TRACE v1 Screens" canvas and
approved. Done so far:
- S01 onboarding (`OnboardingView`, also the add-bike flow) and S16 settings (`SettingsView`,
  ⚙ on Today): primary-bike picker, due-soon share, document lead defaults
  (`TRACE/Bike/Preferences.swift`), storage, about (decision 67).
- File protection stays at the iOS default; route samples are kept in full and indexed by ride,
  no thinning, soft deletes only (decision 69, supersedes 27).
- Fusion also covers expenses added or re-timed after a ride closes (decision 70).
- Rides record odometer start/end from readings the rider already enters; ride detail shows
  "ODO a → b KM" (decision 71).
67 tests green.

**M8 plan, remaining steps (agreed 2026-10-24, do one at a time):**
Steps 3 to 8 are DONE as of 2026-11-16 (audit passes after decisions 81, 95, 96; airplane mode confirmed by the owner; crash logs clean).
3. Automated accessibility audit: a UI-test target that taps through every screen and runs
   `performAccessibilityAudit` (labels, Dynamic Type clipping, contrast, hit size); fix findings.
4. Dynamic Type at the largest size: render Today, Ride mode, Bike in tests and fix truncation
   (Ride mode speed numeral stays fixed size).
5. Empty / error / populated states on all 18 screens, using the canvas's worst-case data.
6. Airplane mode: review map + place-name offline paths, then the rider taps every tab offline.
7. Crash-log check on the phone and the Mac.
8. Tick the v1 ship checklist in ROADMAP with evidence.
Decided 2026-10-24 (decision 72): S15 weekly summary dropped; no Money prev/next arrows.

**Phone checks:** M3 to M7 passed 2026-11-16 (owner). Not tried: gloved logging (no gloves). Not yet checked: widgets on the home and lock screen, lock brightness and heat, music page fit in portrait, parked speed reading 0, Ride mode and Today at the largest text size.

Build order puts ride recording first, deliberately. Everything else in v1 is CRUD,
and CRUD does not surprise anyone at 2am; background location does.

## Known risks, named honestly

- **The author stops using it within three weeks.** Most likely failure mode. No
  amount of code quality compensates. Success is measured by capture rate and week-8
  retention, not by shipped features.
- **7-day re-signing friction** may kill the habit, or force the $99 purchase early.
- **Scope creep before v1 ships.** Segments, leaderboards and motion metrics are all
  wanted and all deferred. Building them early is the documented way this project dies.
- **No second opinion.** Owner and user are the same person, which removes discovery
  risk and replaces it with objectivity risk. The decision log is the compensation;
  push back when something looks wrong rather than building it quietly.

## Where everything lives

```
CLAUDE.md                        invariants that must not be violated
CONTEXT.md                       this file
design/DESIGN.md                 frozen tokens, type, components
docs/INDEX.md                    index of all documentation
docs/DECISIONS.md                numbered, append-only decision log
docs/product/PRD.md              full product requirements
docs/product/SCOPE.md            pillars, phasing, privacy rule
docs/product/ROADMAP.md          milestones to v1 and beyond, with exit gates
docs/product/SCREENS.md          every v1 screen, navigation, flows
docs/engineering/ARCHITECTURE.md layers, capture path, GPS strategy, risks
docs/engineering/DATA-MODEL.md   entities, sync fields, fusion rule
docs/engineering/BUILD-PLAN.md   week 1, task by task, with checkpoints
```

Start with `CLAUDE.md`, then `docs/engineering/BUILD-PLAN.md`. Everything else is
reference you read when the task touches it.

## Still unanswered

- The app's actual name. "TRACE" is a placeholder; the bundle id is changeable.
- Whether $99 gets bought on a date or when the friend trial demands it.
