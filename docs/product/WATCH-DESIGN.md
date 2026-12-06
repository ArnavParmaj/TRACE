# TRACE watch: technical design, waves 1 to 5

**Status: APPROVED by the owner on 2026-12-06. Planning only: nothing here is built.** All 8 open questions are answered (§9). Grounded in `main` (phone code) and `origin/feat/watch-wave1`
(`WatchProtocol.swift`, `PhoneLink.swift`, `WatchLink.swift`). Questions Q1 to Q8 are answered in §9.

Fixed decisions this design obeys: dependent companion (102), owner-only money (103), watch
GPS only as wave 5 gap-fill (105), mirroring is a Settings switch, Series 8, presets + crown,
complications next-due + quick LOG, flow prototype approved.

---
## 0. Ground rules

1. **The phone is the only store and the only recorder.** The watch holds a read cache and an
   outbox. It never computes due state, fusion or km/L: it receives results, except `Due`,
   which is compiled into the watch (as in the widget) so day counts move without the phone.
2. **Every watch write is an idempotent record keyed by a UUID the watch makes.** The phone
   upserts by that UUID. Delivery is at-least-once; duplicates are harmless.
3. **Never queue a destructive remote command.** Ride stop, pause and resume go over
   `sendMessage` only, with a 10 s time to live. A stale queued "stop" must not end a later ride.
4. **Money is separate from the widget snapshot.** `WidgetSnapshot` stays money-free: a
   watch face and a lock screen are seen by bystanders. Money rides in its own `ledger`
   key, is shown only inside the watch app, and never feeds a complication or Smart Stack.
5. **Capture never blocks (invariant 7).** LOG and expense entry finish on the watch the
   moment they are queued. Delivery state is shown after, never waited on.

## 1. Transport map

| Direction | API | Used for | Rules |
|---|---|---|---|
| phone → watch | `updateApplicationContext` | `snapshot` (tasks, docs, odometer, drafts, rides, live), `ledger`, `rides`, `settings` | Latest wins. One dictionary, keys below. Sent after any store change that `WidgetFeed.refresh` already reacts to. |
| watch → phone | `transferUserInfo` | `log`, `expense`, `expenseEdit`, `expenseDelete`, `taskDone`, `snooze`, `odometer` | Queued by the system, survives relaunch. Each has `id`, `at`, `v`. |
| watch ↔ phone | `sendMessage` (reply handler) | ride remote, ride mirror tick, `rideDetail`, `state` | Only when `isReachable`. Fails fast; no queueing. |
| watch → phone | `transferFile` | wave 5 gap-fill sample batch | Queued, resumable. |
| phone → watch | `transferCurrentComplicationUserInfo` | optional: overdue became true | Budgeted (about 50 a day). Fallback is `updateApplicationContext`. |

All payloads are plist types, versioned with `"v": 1`. Unknown `v` or `kind` is dropped and
counted, never crashes.

### Message catalogue

Watch → phone, queued (`transferUserInfo`). Common keys: `kind`, `id` (UUID string), `at`
(epoch seconds, when the rider acted), `v`.

| kind | Extra keys | Phone action |
|---|---|---|
| `log` | none | `Capture.log(at:)` (exists) |
| `expense` | `category`, `amount` (Int paise), `note?` | `Ledger.add`, with **`Expense.id = id`** |
| `expenseEdit` | `target` (expense id), `editedAt`, `amount?`, `category?` | upsert rules in §6 |
| `expenseDelete` | `target`, `at` | soft delete the expense (`Repository.softDelete`) |
| `taskDone` | `task`, `odoKm?`, `costMinor?` | `Garage` mark done, idempotent per `id` |
| `snooze` | `task`, `until` or `end: true` | set or clear `ServiceTask.snoozedUntil` |
| `odometer` | `bike`, `km` | `Garage.setOdometer` (throws `odometerWentDown`) |

Live (`sendMessage`), reply is `{ok, state?, error?}`:

| kind | Direction | Keys |
|---|---|---|
| `rideCmd` | watch → phone | `cmd` (`pause`, `resume`, `stop`, `mark`), `nonce`, `issuedAt` |
| `rideTick` | phone → watch | `phase`, `clockStart`, `pausedS?`, `km`, `kph`, `asOf` |
| `rideState` | watch → phone, request | none; reply carries the same as a tick |
| `rideDetail` | watch → phone | `ride` (id); reply: `poly` (≤ 200 points), `elev` (≤ 60 points), `splits` |

### Phone-side corrections found while reading the wave 1 code

- **Entries can be lost.** `PhoneLink.handle` says "not marked seen, so a redelivery tries
  again". WatchConnectivity does not redeliver after `didReceiveUserInfo` returns, so a
  failed save drops the entry. **Fix:** write the raw payload to a durable inbox (file) first,
  then process it, and delete it only after a successful save. Retry the inbox on launch
  and on every foreground.
- **Duplicates after 200 entries.** The seen list keeps 200 ids. Using the message `id` as
  the record `id` makes the store itself the de-dupe key, so no list is needed.
- **Wrong ride and no place for queued logs.** `Capture.log` takes the open ride at handling
  time, not at `at`. A log queued during a ride and delivered after it ends gets no ride.
  **Fix:** attach by `at` falling inside a ride's start-end window (the fusion rule's own test).
  Place is nil (the watch has no GPS); if the ride has samples, use the nearest sample to `at`.

## 2. Wave 1: glance, LOG, money add

### Data flow
- Phone: `WidgetFeed.refresh` builds `WidgetSnapshot` and `PhoneLink.push` sends it. Watch
  `WatchLink.apply` stores it in the watch App Group and reloads timelines (exists).
- LOG: watch makes `id`, writes `log` to the outbox, plays success haptic, shows
  "SENT TO PHONE" or "QUEUED" from `isReachable`. Phone creates a `CaptureDraft`.
- Expense: crown or a preset sets amount (paise, `Int`), then category, then `expense` is
  queued. Fusion needs nothing extra: `Ledger.add` sets `occurredAt = at`, and fusion already
  covers expenses added after a ride closes (decision 70).

### Outbox state machine (watch, per entry)

`composing → queued → delivered | failed`

- `queued`: `transferUserInfo` called; shown in the outbox count.
- `delivered`: `didFinish` fires with no error. This means the *phone received it*, not that
  it saved. The phone therefore also echoes confirmation: the next `ledger` or `snapshot`
  carries `ackedIDs` (last 50). An entry shows SAVED only when its id is acked.
- `failed`: `didFinish` has an error, or no ack after 24 h. Shows RETRY (re-queues the same
  `id`) and DISCARD.
- The outbox persists in the watch's own store, not memory: a relaunch keeps it.

### Complications
- **Next due** (circular, rectangular, corner, inline): `WidgetSnapshot.state(at:)` shared with
  the phone widget, with the 8-state priority ladder (decision 91) trimmed to what fits.
  Timeline entries come from `changeDates(after:)` (recap expiry and each midnight for 7 days).
  Reload on every received `snapshot`.
- Staleness: the face shows the day count from `Due` at draw time, so it stays right with no
  phone contact. If the snapshot is older than 48 h, the rectangular shape adds a small AS OF
  line. Overdue is never hidden by staleness.
- **Quick LOG.** A complication cannot hold a button, so tapping it can only open the watch app
  at the LOG screen (2 taps from the face). **Q5 (AP): complication only, for now.** A Smart Stack
  `Button(intent:)` was tested on the Series 8 (2026-12-06): it runs in the widget extension, where
  WatchConnectivity never activates, so the LOG is not sent and nothing confirms it. If the complication
  proves too slow, the fallback is a widget button that saves the LOG on the watch and opens the app to send it.

### Haptics (from the approved flow, `WKInterfaceDevice.play`)

| Event | `WKHapticType` |
|---|---|
| any button touch-down | `.click` |
| LOG captured; expense saved; task done; odometer saved | `.success` |
| saved while phone is away | `.retry` (Q4, AP) |
| crown detent | system detent (`.click`) |
| crown at max / min | `.directionUp` / `.directionDown` |
| something becomes overdue | `.notification` |
| confirm delete | `.retry` (Q3, AP). Same type as queued-save; screens differ, so no clash |
| a remote control used while the phone is away | `.failure` |

### Errors and offline
- Phone away: LOG and expense still work, labelled QUEUED. Controls that need the phone show
  PHONE NOT NEAR and play `.failure`.
- No snapshot ever received (fresh install): the face and app say OPEN TRACE ON PHONE.
- Outbox growing: more than 5 queued or any older than 24 h shows a count chip on Home.

### Categories and presets
- **Q1 (AP):** all five, matching `ExpenseCategory`: `fuel, food, parts, parking, other`. The flow mockup
  gets a fifth tile.
- **Q2 (AP):** presets ₹100, 200, 500, 1000, then the crown. The phone has no presets, so these are watch-only.
- The amount dial steps ₹1 with fast steps above a threshold. Cap matches the phone's
  `ExpenseSheet` (`maxWhole: 7`, ₹99,99,999); the earlier ₹99,999 cap is dropped. Paise stay `Int`.

### Tests
- Unit (shared target): `WatchMessage` encode/decode round trip for every kind; unknown kind
  and `v` dropped; same `id` twice gives one `Expense`; `Expense.id == message.id`.
- Unit: a log whose `at` is inside a closed ride attaches to it; outside it, none.
- Unit: inbox survives a thrown save and is replayed on next launch.
- Unit: `WidgetSnapshot.state(at:)` on the watch target equals the phone for a table of inputs.
- Device: airplane mode on the phone, log and add three expenses, restore, all arrive once.
- Device: kill the phone app, send LOG, confirm the draft appears (background wake works).

## 3. Wave 2: bike and documents

- Snapshot already carries `tasks`, `docs`, `odometerKm`, `soonShare`, `snoozedUntil`. Add
  `bikeID` and `intervalLabel` text if the flow needs them.
- **Mark done:** crown-confirm screen, optional odometer, then `taskDone`. Phone idempotency:
  if the task's latest `ServiceEvent` is already within the same day and odometer, treat as done.
- **Snooze 7 days** only when due soon or overdue (same gate as decision 97). `snooze` carries
  `until` = the rider's choice (midnight end of day 7), never a due date (invariant 6).
- **Odometer:** crown, step 1 km, fast step above ±50. Must be ≥ the current value; the phone
  throws `odometerWentDown` and replies in the next snapshot, so the watch shows
  "PHONE REJECTED: BELOW CURRENT" (it cannot overwrite lower; the lower-odometer path stays phone-only).
- **Documents:** read-only list with expiry from `Due.document`. No editing on the watch.
- Conflicts: the phone is authoritative. A `taskDone` for a task already done later is a no-op
  and the next snapshot corrects the watch's view.
- Tests: mark done twice yields one event; snooze gate; odometer lower rejected; document due
  text equals the phone's.

## 4. Wave 3: rides and money view

### Money view and edit
- `ledger` key: last 30 expenses `{id, at, cat, amt, rideID?, updatedAt}` plus the week total.
  About 3 KB. Cached in the watch app store only (not the App Group the complication reads).
- Edit allows amount and category only. Time, ride link, fuel details and notes stay phone-only.

### Rides
- `rides` key: last 20 rides `{id, startedAt, km, durationS, avgKph, maxKph, climbM, title,
  startPlace}`. Detail on demand (`rideDetail`): polyline thinned to ≤ 200 points
  (Douglas-Peucker, tolerance ~10 m) and an elevation series of ≤ 60 points. Cache the last 10.
- Offline: cached detail shows; uncached shows PHONE NEEDED. No map tiles: the route is drawn
  as a black-ground polyline (offline-safe, OLED friendly).

### Conflict rules for money (§6) apply here.

### Tests
- A 200 km ride (10,000 samples) thins to ≤ 200 points with the start and end preserved.
- `ledger` stays under the WatchConnectivity size limit with 30 worst-case entries.
- Edit then phone-side edit then delivery: last-writer-wins by timestamp, §6.

## 5. Wave 4: ride mirror and remote

### Mirror switch
`Preferences.mirrorOnWatch` (UserDefaults, default **off**), shown in Settings. It is also
sent in `settings` so the watch knows. **Q6 (AP):** when off, the watch shows only a RIDING badge (no numbers, no controls).
- **Off:** the pushed `snapshot` has `live = nil` except a one-bit `riding: Bool` for the badge; the
  phone sends no `rideTick`; remote is disabled.
- **On:** the phone includes `live` (`startedAt`, `clockStart`, `pausedS`) in the snapshot and
  sends `rideTick` while the watch app is reachable.

### Tick cadence (battery)
- The watch clock uses `clockStart`/`pausedS` and a relative timer, so time costs nothing.
- Pushes only on state change (start, pause, resume, stop) plus distance every 30 s via the
  snapshot. While the watch app is in the foreground and reachable, `rideTick` every 3 s for km
  and speed. Never a 1 Hz stream.

### Remote state machine (watch view of the ride)

`none → live(recording) ⇄ live(paused) → ended`; `stale` overlays `live` if no tick or
snapshot for 15 s; `lost` if `isReachable` is false.

- Phone is authoritative. The watch shows `asOf`; stale state greys the controls and shows
  PHONE LINK LOST with a `.failure` haptic once.
- Command flow: tap sends `rideCmd` with a `nonce`; button shows pending; phone replies `ok`;
  the watch updates from the reply's `state`. No reply within 3 s shows NOT CONFIRMED and
  re-requests `rideState`. It never re-sends the command on its own.
- Phone rejects a command if `issuedAt` is more than 10 s old, or if the phase makes it
  meaningless (stop while idle).

### Hold-to-stop on the watch
Press and hold 2 s (the phone's hold in `RideModeView`) with a progress ring around the
button; release early cancels. `.stop` haptic on pause, `.success` on a confirmed stop. The
2 s hold is the safeguard: no crown, no swipe, no confirm dialog.

### Phone constraints that shape remote (real, from the code)
- `RideRecorder.pause` turns GPS and barometer off (decision 51). A phone app that is
  suspended in the background **cannot restart location updates** from a background wake under
  When In Use authorization. So **resume from the watch works only while the app is in
  the foreground** (Ride mode open, which is how the bike mount is used), or with Always
  authorization. Otherwise the reply is `error: "open TRACE on the phone"`.
- **Q7 (AP):** no start from the watch. Pause, resume and stop only (same foreground limit applies to resume).
- `stop` and `mark` work in the background because GPS is still on during a recording.

### Tests
- A stale `stop` (issued 20 s ago) is rejected.
- Pause then resume with the app backgrounded returns the "open TRACE" error, no crash.
- Switch off: no tick sent, `live` absent from the snapshot (assert on the payload).
- Hold released at 1.9 s does nothing; at 2.0 s sends one `stop` only.

## 6. Money edit and conflict rules

1. **Phone wins ties and is the only source of truth.** Watch edits are requests.
2. **Add:** upsert by `id`. A re-delivered add is a no-op.
3. **Edit:** apply only if `editedAt` ≥ the phone record's `updatedAt`. Otherwise reject: the
   next `ledger` carries the phone's value and the watch shows CHANGED ON PHONE once.
4. **Delete beats edit.** Soft delete (invariant 5) with a tombstone; an edit to a deleted
   expense is ignored. The phone's 5 s UNDO bar does not apply to watch deletes: the watch
   confirms with a hold, as for destructive confirm.
5. **Fusion is untouched:** fusion rules read `occurredAt`; watch edits cannot change time.
6. **No amount ever goes to a complication or Smart Stack** (§0.4).

## 7. Wave 5: GPS gap-fill backup (decision 105)

### Intent
A ride survives a phone that dies or is killed. The phone's points always win. The watch
fills only the spans where the phone has no fix. It does not run when the phone is simply
parked on the bike while the rider walks away (the phone is still recording).

### Detection is the hard part
To notice silence the watch app must be running, and a normal watch app is suspended within
seconds. Running continuously needs a workout session, which costs battery even before
GPS is on. Two ways. **Q8 (AP): decide after the Mac spike measures battery** over a real ride; the design keeps both:
- **Armed session:** an `HKWorkoutSession` runs for the whole ride but with the location
  builder paused; GPS starts only on silence. Reliable, measurable cost.
- **Manual:** the rider taps START BACKUP on the watch. No detection, near-zero battery.

### State machine (watch)

`idle → armed → watching → recording → handback → idle`
- `armed`: a mirrored ride is live and backup is enabled in Settings.
- `watching`: heartbeats seen. Silence timer: no tick and not reachable for N minutes (default 3).
- `recording`: silence fired. Workout session with GPS at reduced cadence (one fix per 5 s;
  the phone's 1 Hz is not needed). Samples stored with `source = watch`.
- `handback`: phone reachable again. Watch stops GPS, ends the session (or discards the
  workout so it does not appear in Fitness), sends the batch via `transferFile`.

### Merge on the phone
Inputs: phone samples `P` (by timestamp), watch batch `W`, ride `R`.
1. Compute phone coverage of the batch window `[w0, w1]`: seconds with a phone fix within
   10 s. If coverage ≥ 90%, **discard `W`** (a shop walk).
2. Otherwise find gaps in `P`: intervals where consecutive phone fixes are more than 10 s apart,
   plus the tail from the last phone fix to `w1` if the ride has no later phone fix.
3. Keep each `w ∈ W` that falls strictly inside a gap and is more than 2 s from any phone fix.
4. Insert as `RouteSample` with `source = .watch`, `id` derived deterministically from
   `(rideID, timestamp)` so a re-delivered file is a no-op.
5. Re-run `RideStats` over all samples in time order (as `rebuild` does), then `writeTotals`,
   re-encode the polyline, `fillFastest`, and fusion for the changed window.
- A ride the phone already closed (recovery at last sample, or 30-minute auto-close) is
  **extended only after the rider confirms** on the phone: "WATCH CONTINUED YOUR RIDE: KEEP?".
  Never silent.
- Barometer: the watch altitude uses a different baseline. Join with an offset so climb does
  not jump at the seam; treat that as unverified until a real ride test.

### Schema
`RouteSample.source: SampleSource = .phone` (`phone`, `watch`), defaulted for lightweight
migration. No other model changes.

### Platform needs (to verify in the spike)
HealthKit capability on a free account, HealthKit and Location permission prompts on the watch,
and a measured battery cost for an armed session over a 2 h ride.

### Tests
Phone dies mid-ride, watch fills, ride extended with confirmation; shop walk, 100% phone
coverage, batch discarded; overlap (phone returns early); re-delivered file; out-of-order
samples; two gaps in one ride; empty batch; ride deleted before the batch arrives.

## 8. Cross-cutting

- **Settings (phone):** `mirrorOnWatch` (wave 4), `watchBackup` (wave 5). Both off by default.
  No marketing copy (AP's UI preference).
- **Accessibility:** touch targets as large as the watch allows (the phone's 60 pt rule cannot
  hold on a 41/45 mm face; use the biggest tile the layout permits), no overlapping text,
  pill buttons that follow the case (direction B in the mockups). Red only for overdue,
  expired, urgent. Ground `#000000`.
- **Dynamic Type:** capped as on the phone.
- **Diagnostics:** a debug screen on the watch lists the outbox, last ack, last snapshot age
  and the last 20 wire events, as the flow's wire log does.

## 9. Decisions on the open questions (AP, 6 Dec 2026)

| # | Question | Answer |
|---|---|---|
| Q1 | Categories | All 5, match the phone |
| Q2 | Presets | ₹100, 200, 500, 1000 |
| Q3 | Confirm-delete haptic | `.retry` |
| Q4 | Saved-while-away haptic | `.retry` |
| Q5 | Quick LOG | Complication opens LOG. A Smart Stack button cannot send to the phone (tested); fallback is a widget that saves the LOG and opens the app |
| Q6 | Mirror off | RIDING badge only |
| Q7 | Start ride from watch | No |
| Q8 | Wave 5 detection | Decide after the spike measures battery |

Logged as decisions 106 and 107 in `docs/DECISIONS.md`.
