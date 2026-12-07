# Apple Watch companion: plan

**Status: APPROVED.** Nothing here is built, and no other document has
been changed to match it. Every choice below was made by the owner on 2026-12-06; the
items under "Docs to change on approval" are what must change if this plan is accepted.

## Decisions taken

| # | Question | Choice |
|---|---|---|
| 1 | Relationship to the phone | Dependent companion. The iPhone is the only recorder and the only store. The watch has no recorder of its own. |
| 2 | Scope | All phone features, in four waves (below). "All features" means the same capabilities, not identical screens. |
| 3 | Dogfood | The 8-week dogfood (to 2027-01-17) is skipped, at the owner's call. |
| 4 | Money | Invariant 1 is reworded to owner-only (below). The watch can add, view and edit expenses. |
| 5 | Complications | Next due, and a quick-LOG button. |
| 6 | Amount entry | Presets plus the Digital Crown, then a category. |
| 7 | Hardware | Apple Watch Series 8 (no Action Button; every control is on screen or on the crown). |
| 8 | Where this plan lives | This file, on a `docs/` branch, as a PR for review. |
| 9 | GPS | The watch never records or uses its own GPS (battery). It can optionally mirror the phone's live ride data. |
| 10 | Mirroring control | A setting in the app's Settings screen lets the rider turn watch mirroring on or off. The rider decides, not the app. |

## Architecture

- **Dependent companion.** The phone owns the SwiftData stores, the recorder and the
  capture path. The watch is a view plus input surface. No second recorder, no merge path.
- **Transport: WatchConnectivity.** App Groups do not cross devices, so they are not an
  option. `transferUserInfo` queues while the phone is unreachable (used for LOG and
  expense entry); `sendMessage` is used for live ride data; `updateApplicationContext`
  carries the latest read-only snapshot.
- **Free signing.** WatchConnectivity, WidgetKit complications and local notifications need
  no paid entitlement. Unverified: the number of App IDs and sideloaded apps the free
  account allows once a watch app and its extensions are added (see Risks).
- **Code sharing.** The watch targets compile `TRACE/Shared`, `Due.swift` and `Tokens.swift`
  the same way `TRACEWidgets` does today. Business rules (due state, fusion, km/L) stay
  on the phone and reach the watch as computed values, never recomputed there.
- **No watch GPS, ever.** The watch app does not start `CLLocationManager` or a workout
  session for location. Ride position, speed and distance come only from the phone.
- **Mirroring is opt-in.** Settings gets a "Mirror ride on watch" switch (stored in
  `Preferences`, shared to the watch as part of the snapshot). Off: the watch shows no live
  ride data and the phone sends none, so no ride traffic or refresh cost. On: the phone
  pushes the live ride (km, time, speed, paused state) over `sendMessage`. Off is the
  proposed default because the owner asked for it "if the user wants"; confirm before
  building.
- **Data on the watch** is a read cache of derived snapshots, rebuilt from the phone. Rides
  arrive as a thinned polyline and a down-sampled elevation series, not raw samples (a
  200 km ride holds about 10,000).
- **Invariants that still hold on the watch:** money is `Int` paise; every record keeps the
  five sync fields and an `ownerID`; deletes are soft; due state is computed, never stored;
  capture never blocks; ground is `#000000`; red is only for overdue, expired or urgent;
  touch targets are at least 60 pt where the watch face allows, and the layout follows
  `design/DESIGN.md`.

## Money rule change (proposed)

Invariant 1 today: "Money never leaves the device." In practice `Store.swift` has no backup
exclusion, so money is already in the iPhone backup.

Proposed wording: **Money is owner-only.** It may use device backup and the owner's own
devices (the paired watch, later the owner's own iCloud). It is never shown to another
user, never shared, and never used in analytics. `SyncScope.localOnly` is renamed
`ownerOnly` when the invariant is rewritten; the behaviour (never in a shared or
friends-visible path) is unchanged.

The watch holds no expense store. It sends new and edited expenses to the phone, and
receives read-only snapshots for display.

## Waves

Each wave is installable and testable on its own.

1. **Glance, LOG, money add.** Watch app shell. Complications: next due (same state ladder
   as the home widget, decision 91) and quick LOG. LOG writes a `CaptureDraft` on the phone
   via a queued transfer. Add expense: preset amounts or crown, then category; sent to the
   phone and fused to its ride by the existing `Ledger` rule. Includes the install spike
   (below).
2. **Bike and documents.** Tasks with due state, mark done, snooze, odometer entry,
   document expiry list.
3. **Rides and money view.** Ride list, stats, thinned route and elevation view; expense
   list with view and edit.
4. **Ride mirror and remote.** When mirroring is on: live ride km, time and speed, plus
   pause, stop and mark a stop, over `sendMessage`. Recording and GPS stay on the phone.
   Needs a plan for the phone being out of reach. The Settings switch ships with this wave.

5. **GPS gap-fill backup (decision 105).** After wave 4. The phone stays the recorder and
   its points always win. The watch starts GPS (an `HKWorkoutSession`) only after the phone
   has been silent for a few minutes, and records only the spans where the phone has no fix.
   Each `RouteSample` gets a `source` field (phone or watch) and samples are de-duplicated by
   timestamp. The watch's samples reach the phone after the ride and are merged into the
   ride, which re-runs `RideRecorder`'s replay (`rebuild`, `writeTotals`, polyline) so
   distance, stops and climb include the filled spans. A watch track with no phone gap, such
   as a walk into a shop, is discarded. This amends decision 102: the watch still never
   records on its own, it only backs the phone up.

   Checked on the device (2026-12-06): the free Personal Team signs and installs a watch
   app with the HealthKit entitlement, so an `HKWorkoutSession` is not blocked by signing.
   Not yet checked: whether watchOS keeps GPS alive in the background for a long ride, and
   the battery cost. A closed ride can take extra samples: replay already exists, but
   `RouteSample` needs the `source` field (a defaulted property, a lightweight migration)
   and stored stops need re-detecting over the filled spans.

## Wave 1 install spike

Before the rest of wave 1: add a watchOS target in `project.yml`, install on the Series 8
with the free Personal Team, send one WatchConnectivity message, and confirm whether an
iPhone Live Activity already appears in the watch Smart Stack. Record the free-account
App ID and sideload limits. Stop and re-plan if re-signing every 7 days breaks the watch
install.

## Risks

- Free account limits on App IDs and sideloaded apps once a watch app, extension and
  complications are added. Today: app, widgets, tests.
- Re-signing every 7 days now covers the watch app too.
- WatchConnectivity reachability is unreliable with the phone in a pocket. Queued transfers
  cover LOG and expense entry; live ride data can go stale.
- Full parity means a cached copy of rides, expenses and tasks on the watch, which is much
  more sync work than a glance app. Waves 3 and 4 carry most of it.
- Watch battery cost of frequent updates and complication refresh budget. Mirroring is the
  largest recurring cost, which is why it is opt-in and the watch never runs GPS.
- Skipping the dogfood removes the check that the phone app is stable before a second
  surface is added. Bug fixes to v1 compete with watch work.

## Docs to change on approval

Not changed by this PR.

- `product/PRD.md`: the line "Watch is tempting and wrong" (and the v2 note on an optional
  companion).
- `product/SCOPE.md`: add the watch; update the privacy rule.
- `../CLAUDE.md`: invariant 1, the build order, and the dogfood and v1.5+ lines.
- `product/ROADMAP.md` and `../CONTEXT.md`: the dogfood section and "Where things stand".
- `engineering/ARCHITECTURE.md`: layers, code map, transport.
- `DECISIONS.md`: new rows for (a) the watch companion, (b) the owner-only money rule,
  which supersedes the original invariant, (c) skipping the dogfood.
