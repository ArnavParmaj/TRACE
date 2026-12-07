# TRACE watch: staged build roadmap

**Status: APPROVED by the owner on 2026-12-06.** Derived from `WATCH-DESIGN.md` (waves 1 to 5) and
`WATCH-PLAN.md`. Stages are built in this order, one PR each.

## How the stages work

- **One stage, one branch, one PR.** A stage is small enough to review in one sitting and to test on the
  wrist in about ten minutes. Branches are named `feat/watch-sW-N-name` (wave W, stage N) and are cut from
  `main` after the previous stage has merged. A stage that depends on an unmerged one waits.
- **Phone-side stages carry no watch UI and watch-side stages carry no phone logic**, so each side can be
  tested alone: the phone with unit tests and the simulator, the watch on the Series 8.
- **A stage is done when** its exit criteria hold, its tests pass (`xcodebuild test`, TokenTests included),
  it is installed on both the iPhone and the watch, and the owner has ticked its on-device checklist.
- **Every PR** updates `CONTEXT.md` "Where things stand" and `ROADMAP.md`, appends `DECISIONS.md` rows for any
  real decision, and lists the files it touches. Commits are authored by the owner with no AI attribution.
  The owner merges; no stage merges itself.
- **Installing is always over the existing app.** The iPhone app is never uninstalled, so ride data is safe.
  The free account re-signs every 7 days, which covers the watch app too.
- **A stage that changes a design choice** brings it to the owner as options before it is built.

## Stage map

| Stage | Wave | Name | Side | Depends on |
|---|---|---|---|---|
| S1.0 | 1 | Foundation: targets, signing, link, snapshot | both | none |
| S1.1 | 1 | Durable inbox, ack, log-to-ride match | phone | S1.0 |
| S1.2 | 1 | Watch shell and LOG | watch | S1.1 |
| S1.3 | 1 | Complications: next due and quick LOG (PARKED, decision 108) | watch | S1.2 |
| S1.4 | 1 | Money add: presets, crown, categories | watch | S1.2 |
| S1.5 | 1 | Wave 1 close-out: styling, haptic audit, docs | both | S1.4 |
| S2.1 | 2 | Phone handlers: task done, snooze, odometer | phone | S1.5 |
| S2.2 | 2 | Watch: tasks, mark done, snooze | watch | S2.1 |
| S2.3 | 2 | Watch: odometer and documents | watch | S2.1 |
| S3.1 | 3 | Phone: ledger and rides payloads, ride detail | phone | S1.5 |
| S3.2 | 3 | Watch: rides list, stats, route | watch | S3.1 |
| S3.3 | 3 | Money view, edit and delete | both | S3.1 |
| S4.1 | 4 | Phone: mirror switch and live feed | phone | S1.5 |
| S4.2 | 4 | Watch: ride mirror and RIDING badge | watch | S4.1 |
| S4.3 | 4 | Remote: pause, resume, stop, mark | both | S4.2 |
| S5.0 | 5 | Spike: battery and background GPS | watch | S4.2 |
| S5.1 | 5 | Phone: sample source and merge | phone | S1.5 |
| S5.2 | 5 | Watch: backup recording and handback | watch | S5.0, S5.1 |
| S5.3 | 5 | Confirm-to-extend and settings | both | S5.2 |

Waves 2, 3 and 4 depend only on wave 1, so after S1.5 they can be built in any order; the table order is
the recommended one (bike first, as it is the most used on the wrist). Wave 5 needs wave 4's mirror.

---

## Wave 1: glance, LOG, money add

### S1.0 Foundation
- **Scope.** The spike's watch app and widget extension targets, the App Group entitlement on both, the
  WatchConnectivity link on both sides, and the money-free snapshot pushed from the phone. The placeholder
  watch screen shows the next-due line. No LOG, no expense UI.
- **Branch.** `feat/watch-s1-0-foundation`. Already built from `spike/watch-install` and `feat/watch-wave1`;
  this stage re-cuts it from `main` as one reviewable PR.
- **Exit criteria.** Builds for the phone and the watch; the phone app installs over the existing one with the
  watch app embedded; the watch shows the due line from the phone within a minute; 4 App IDs in use.
- **On-device checklist.**
  1. Install on phone and watch; open TRACE on the watch.
  2. The due line matches the Bike tab's most urgent item.
  3. Edit a task on the phone, background the app, and the watch line updates.
  4. Phone ride data and tabs are unchanged.
- **PR contents.** `project.yml` (two targets, entitlements), `TRACEWatch/`, `TRACEWatchWidgets/`,
  `TRACE/Shared/WatchProtocol.swift`, `TRACE/Support/PhoneLink.swift`, the `WidgetFeed` push, the split of
  `LockLines` into its own file, `CONTEXT.md`.

### S1.1 Durable inbox, ack, log-to-ride match (phone only)
- **Scope.** Entries from the watch are written to a file first and removed only after a successful save;
  retried at launch and on every foreground. The message `id` becomes the record `id` (`CaptureDraft`,
  `Expense`), so a repeat is found, not saved twice. The saved ids ride in the snapshot as `acked`. A log is
  attached to the ride whose span holds its tap time, not to whichever ride is open on arrival.
- **Branch.** `feat/watch-s1-1-inbox`.
- **Depends on.** S1.0.
- **Exit criteria.** Unit tests pass: round trip of every message kind; unknown kind and `v` dropped; the same
  `id` twice gives one record; `Expense.id` equals the message `id`; a log inside a closed ride attaches to it,
  outside none; an inbox file survives a thrown save and is replayed. The existing `CaptureTests` still pass.
- **On-device checklist.** None needed beyond install; the watch has no entry UI yet. A debug launch argument
  feeds a sample entry to the phone so the owner can see it appear on Today.
- **PR contents.** `WatchInbox.swift`, `PhoneLink.swift`, `Capture.swift`, `Ledger.swift`,
  `WidgetSnapshot.swift` (`acked`), `WidgetFeed.swift`, `WatchProtocol.swift`, `TRACETests/WatchLinkTests.swift`.

### S1.2 Watch shell and LOG
- **Scope.** The watch home screen: next-due tile, a large LOG button, ADD EXPENSE (disabled until S1.4), the
  durable outbox on the watch (queued, sent, saved, failed), the status line, RETRY and DISCARD for failures,
  and the approved haptics for LOG and queued-while-away.
- **Branch.** `feat/watch-s1-2-log`.
- **Depends on.** S1.1.
- **Exit criteria.** Tapping LOG returns at once and shows QUEUED or SENT TO PHONE; SAVED appears only after
  the phone's ack; a LOG made with the phone in airplane mode arrives once when it returns; relaunching the
  watch app keeps queued entries.
- **On-device checklist.**
  1. Tap LOG with the phone near: a success tap, status ends at SAVED, a new draft is on Today.
  2. Turn the phone's airplane mode on, tap LOG three times: a different haptic, status says QUEUED.
  3. Turn airplane mode off: the three drafts appear once each, the watch says SAVED.
  4. Kill the phone app, tap LOG: the draft still appears.
  5. Make a LOG during a ride and finish the ride: the draft is attached to that ride.
- **PR contents.** `WatchLink.swift`, `Outbox.swift`, `TRACEWatchApp.swift`, device checklist in the PR body.

### S1.3 Complications: next due and quick LOG (PARKED)
- **Parked 2026-12-06 by the owner (decision 108).** Built and kept as a draft PR on `feat/watch-s1-3-complications`; not part of wave 1.
- **Scope.** The next-due complication (circular, rectangular, corner, inline) built on the shared state
  ladder and the shared `LockLines` words; a quick-LOG complication whose tap opens the watch app on the LOG
  screen (decision 107). Timelines are cut at each state change and reload on every snapshot.
- **Branch.** `feat/watch-s1-3-complications`.
- **Depends on.** S1.2.
- **Exit criteria.** Both complications can be added to a face; the due text matches the phone's lock-screen
  widget for the same data; the day count moves at midnight with no phone contact; the LOG complication
  lands on the LOG button.
- **On-device checklist.**
  1. Long-press the watch face, Edit, pick a slot, choose TRACE next due; repeat for quick LOG.
  2. Compare the due text with the phone's lock-screen widget.
  3. Tap quick LOG: TRACE opens on the LOG button; tap LOG; status ends at SAVED.
  4. Make a task overdue on the phone: the complication shows OVERDUE after the next sync.
  5. Time the face-to-saved path and say whether it feels fast enough, or whether to switch to the widget
     fallback in decision 107.
- **PR contents.** `TRACEWatchWidgets/`, complication previews, `DECISIONS.md` row if the fallback is chosen.

### S1.4 Money add
- **Scope.** The amount screen (presets 100, 200, 500, 1000 plus the Digital Crown in ₹1 steps, capped at the
  phone's limit), the category screen with all five categories, the queued expense, and fusion to its ride by
  the existing `Ledger` rule. Edge haptics at the crown's limits. No amount is ever sent to a complication.
- **Branch.** `feat/watch-s1-4-money-add`.
- **Depends on.** S1.2.
- **Exit criteria.** An expense entered on the watch appears on the phone's Money tab with the right amount
  in paise, category and time; if it falls inside a closed ride's span it fuses to that ride; the same entry
  retried twice leaves one expense; the amount shows only inside the watch app.
- **On-device checklist.**
  1. Tap ADD EXPENSE, tap ₹500, choose FUEL: it appears on the phone as ₹500, fuel.
  2. Turn the crown to ₹1,234 and save: exact amount on the phone.
  3. Run the crown to 0 and to the top: the limit haptics play.
  4. Add an expense in airplane mode, restore: it arrives once.
  5. Add an expense during a ride, finish the ride: it is fused to it.
  6. Confirm no amount appears on any watch face.
- **PR contents.** `TRACEWatch/AmountView.swift` and `CategoryView.swift`, unit test for rupees to paise and
  the cap, checklist.

### S1.5 Wave 1 close-out
- **Scope.** Restyle the watch screens to the approved mockup direction (type, spacing, pill buttons), bundle
  the fonts if the mockup uses them, run a haptic audit against the approved table, and update the documents
  the plan lists: `PRD.md`, `SCOPE.md`, `CLAUDE.md` invariant 1, `ARCHITECTURE.md`, `ROADMAP.md`, `CONTEXT.md`.
- **Branch.** `feat/watch-s1-5-wave1-closeout`.
- **Depends on.** S1.4.
- **Exit criteria.** The screens match the mockup; every haptic in the table is heard once on the wrist; the
  documents agree with the code; wave 1 is marked DONE in `ROADMAP.md`.
- **On-device checklist.** A full walk through: glance, LOG, expense, both complications, airplane-mode round
  trip, and a ride day with a LOG and an expense.
- **PR contents.** Styling, fonts, docs.

---

## Wave 2: bike and documents

### S2.1 Phone handlers: task done, snooze, odometer
- **Scope.** The `taskDone`, `snooze` and `odometer` messages, each idempotent by `id`, using the same
  `Garage` calls as the Bike tab. A lower odometer is rejected and reported through the next snapshot.
- **Branch.** `feat/watch-s2-1-bike-handlers`. **Depends on.** S1.5.
- **Exit criteria.** Unit tests: mark done twice gives one event; snooze only when due soon or overdue;
  a lower odometer is refused and surfaced; snooze stores a date chosen by the rider, never a due date.
- **On-device checklist.** None until S2.2; a debug argument sends a sample task-done to the phone.
- **PR contents.** `PhoneLink` handlers, `Garage` calls, `WatchProtocol` kinds, tests.

### S2.2 Watch: tasks, mark done, snooze
- **Scope.** A task list with the due state from `Due`, a crown-confirm screen for mark done with an optional
  odometer, and snooze for 7 days when the gate allows. States queued, sent and saved as in S1.2.
- **Branch.** `feat/watch-s2-2-tasks`. **Depends on.** S2.1.
- **Exit criteria.** Mark done on the watch updates the Bike tab and the next snapshot clears the item; a
  second mark done does nothing; snooze appears only when due soon or overdue.
- **On-device checklist.** Mark an overdue task done; snooze a due-soon one; try to snooze an OK one (it is
  not offered); airplane-mode round trip; the due tile on Home updates.
- **PR contents.** `TasksView`, `TaskDoneView`, tests.

### S2.3 Watch: odometer and documents
- **Scope.** Odometer entry with the crown (1 km steps, fast steps above 50), the "phone rejected, below
  current" message, and a read-only list of documents with expiry from `Due.document`.
- **Branch.** `feat/watch-s2-3-odometer-docs`. **Depends on.** S2.1.
- **Exit criteria.** A valid odometer reaches the phone; a lower one is refused with a clear message; document
  text equals the phone's.
- **On-device checklist.** Set the odometer up by 3 km; try a lower value; compare two documents' expiry text
  with the Bike tab.
- **PR contents.** `OdometerView`, `DocsView`, tests.

---

## Wave 3: rides and money view

### S3.1 Phone: ledger and rides payloads, ride detail
- **Scope.** The `ledger` payload (last 30 expenses and the week total) and `rides` payload (last 20), each in
  its own context key, never in the widget snapshot; `rideDetail` over `sendMessage` returning a polyline
  thinned to 200 points and an elevation series of 60 points.
- **Branch.** `feat/watch-s3-1-payloads`. **Depends on.** S1.5.
- **Exit criteria.** Tests: a 200 km ride (10,000 samples) thins to 200 points or fewer with the start and end
  kept; the ledger payload with 30 worst-case entries stays under the WatchConnectivity limit; no money in
  the snapshot.
- **On-device checklist.** None until S3.2.
- **PR contents.** `PhoneLink`, thinning (Douglas-Peucker), tests.

### S3.2 Watch: rides list, stats, route
- **Scope.** Ride list, stats, a black-ground route polyline and elevation view, offline cache of the last 10
  details, PHONE NEEDED for an uncached ride.
- **Branch.** `feat/watch-s3-2-rides`. **Depends on.** S3.1.
- **Exit criteria.** Distance, time and top speed match the phone; the route matches the phone's replay shape;
  a cached ride opens with the phone away.
- **On-device checklist.** Open your last ride and compare the numbers; open an old ride with the phone away
  (cached works, uncached says PHONE NEEDED).
- **PR contents.** `RidesView`, `RouteView`, cache, tests.

### S3.3 Money view, edit and delete
- **Scope.** The watch's expense list and week total (inside the app only), edit of amount and category, delete
  with a hold to confirm, and the phone-side `expenseEdit` and `expenseDelete` with the design's conflict
  rules: last writer wins by timestamp, delete beats edit, the phone wins ties, and CHANGED ON PHONE shown once.
- **Branch.** `feat/watch-s3-3-money-view`. **Depends on.** S3.1.
- **Exit criteria.** Tests for each conflict rule; fusion untouched by a watch edit; a deleted expense stays
  gone when an old edit arrives.
- **On-device checklist.** Edit an amount; delete one; edit the same expense on the phone first and watch the
  watch yield; confirm the delete haptic.
- **PR contents.** Both sides, conflict tests.

---

## Wave 4: ride mirror and remote

### S4.1 Phone: mirror switch and live feed
- **Scope.** `Preferences.mirrorOnWatch` (default off) and its Settings switch with no marketing copy; the
  `settings` key; when off the snapshot carries only a RIDING bit, when on the live clock data; the `rideTick`
  sender at the agreed cadence.
- **Branch.** `feat/watch-s4-1-mirror-phone`. **Depends on.** S1.5.
- **Exit criteria.** With the switch off, no tick is sent and `live` is absent (asserted on the payload);
  with it on, ticks flow only while the watch app is reachable.
- **On-device checklist.** Toggle the switch and see it on the phone; the watch behaviour waits for S4.2.
- **PR contents.** `SettingsView`, `Preferences`, `PhoneLink`, tests.

### S4.2 Watch: ride mirror
- **Scope.** The live view (clock, km, speed, paused state) when mirroring is on, the RIDING badge only when
  it is off, and the stale and lost states with the one-off failure haptic.
- **Branch.** `feat/watch-s4-2-mirror-watch`. **Depends on.** S4.1.
- **Exit criteria.** The clock ticks with no traffic; numbers update about every 3 s while the watch app is in
  front; stale greys the view after 15 s without data.
- **On-device checklist.** Start a ride with the switch on, glance at the watch, pause, resume; switch off and
  confirm only the badge shows; walk out of range and see the lost state.
- **PR contents.** Live view, state machine, tests for the stale rule.

### S4.3 Remote: pause, resume, stop, mark
- **Scope.** `rideCmd` over `sendMessage` only, with a nonce and a 10 s time to live; phone-side rejection of
  stale or meaningless commands; pending and NOT CONFIRMED states with no automatic resend; hold-to-stop for
  2 s with a progress ring. Resume works only while the app is in the foreground, otherwise the reply says
  OPEN TRACE ON PHONE. No start from the watch.
- **Branch.** `feat/watch-s4-3-remote`. **Depends on.** S4.2.
- **Exit criteria.** A stop issued 20 s ago is rejected; pause then resume with the app backgrounded returns
  the error and does not crash; a hold released at 1.9 s does nothing and at 2.0 s sends one stop.
- **On-device checklist.** Pause and resume from the watch with Ride mode open; stop with the hold; try resume
  with the phone locked and see the message; confirm a stale command never ends a later ride.
- **PR contents.** Both sides, tests.

---

## Wave 5: GPS gap-fill backup (decision 105)

### S5.0 Spike: battery and background GPS
- **Scope.** A throwaway build that measures the battery cost of an armed `HKWorkoutSession` with the location
  builder paused, against a manual START BACKUP, over a real ride of about two hours, and whether watchOS keeps
  location alive in the background. It settles decision Q8.
- **Branch.** `spike/watch-s5-0-battery` (not merged). **Depends on.** S4.2.
- **Exit criteria.** A short report with battery percent per hour for both modes and a recommendation; a
  `DECISIONS.md` row choosing the detection mode.
- **On-device checklist.** Wear the watch on a two-hour ride in each mode on separate days; note the battery
  at start and end.
- **PR contents.** The report and the decision row only.

### S5.1 Phone: sample source and merge
- **Scope.** `RouteSample.source` (defaulted, a lightweight migration), the merge: coverage check discards a
  batch the phone already covers by 90% or more, gap detection, deterministic sample ids so a repeated file is
  a no-op, and a re-run of the replay, totals, polyline, fastest 10 km and fusion. Stops are re-detected over
  the filled spans.
- **Branch.** `feat/watch-s5-1-merge`. **Depends on.** S1.5.
- **Exit criteria.** Tests from the design: phone dies mid-ride, shop walk discarded, early return, repeated
  file, out-of-order samples, two gaps, empty batch, ride deleted before the batch arrives. Migration opens an
  existing store with no data loss.
- **On-device checklist.** Install over the phone's data and confirm all existing rides open and their numbers
  are unchanged.
- **PR contents.** Model change, merge code, tests.

### S5.2 Watch: backup recording and handback
- **Scope.** The chosen detection mode from S5.0, the workout session with GPS at one fix per 5 s, and the
  batch sent with `transferFile` when the phone is reachable again, discarding the workout so it stays out of
  Fitness. HealthKit and Location prompts on the watch.
- **Branch.** `feat/watch-s5-2-backup`. **Depends on.** S5.0, S5.1.
- **Exit criteria.** With the phone off mid-ride, the watch records only the missing span and hands it over;
  a shop walk with the phone still recording sends nothing.
- **On-device checklist.** Ride with the phone's app force-quit part-way; park, walk into a shop with the
  phone still recording; check both rides afterward.
- **PR contents.** Watch recording code, entitlements, tests.

### S5.3 Confirm-to-extend and settings
- **Scope.** The `watchBackup` switch (default off), and the phone prompt "WATCH CONTINUED YOUR RIDE: KEEP?"
  before any closed ride is extended. Never silent.
- **Branch.** `feat/watch-s5-3-confirm`. **Depends on.** S5.2.
- **Exit criteria.** A closed ride is extended only after the rider says yes; saying no leaves it unchanged
  and discards the batch.
- **On-device checklist.** Repeat the force-quit ride; answer no once and yes once on separate rides and
  compare the totals.
- **PR contents.** Settings row, prompt, tests, wave 5 marked DONE in `ROADMAP.md`.

---

## Risks the stages are ordered around

- Background delivery and the free account's 7-day re-sign are checked in S1.0 to S1.2, before any feature
  depends on them.
- The Smart Stack button is rejected (decision 107); S1.3 is where the owner may switch to the widget
  fallback.
- Wave 5 is last because it is the most speculative: S5.0 can end the wave without any product code.
