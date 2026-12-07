import Foundation
import SwiftData
import Testing
@testable import TRACE

private struct TestUser: CurrentUser { let ownerID = UUID() }
private struct Boom: Error {}

@MainActor
@Suite(.serialized) struct WatchLinkTests {
    let container = try! Store.container(inMemory: true)
    fileprivate let user = TestUser()
    let t = Date(timeIntervalSince1970: 1_000)

    init() {
        WatchInbox.directory = URL.temporaryDirectory.appending(path: "inbox-\(UUID())", directoryHint: .isDirectory)
        WatchInbox.defaults = UserDefaults(suiteName: "watch-tests-\(UUID())")!
    }

    private func deliver(_ m: WatchMessage) { WatchInbox.store(m.userInfo, id: m.id) }
    private func drain() -> Int { WatchInbox.process { try PhoneLink.save($0, context: container.mainContext, user: user) } }

    // MARK: wire format

    @Test func everyKindRoundTrips() {
        let msgs: [WatchMessage] = [.log(id: UUID(), at: t), .expense(id: UUID(), category: "fuel", amountMinor: 123_456, at: t)]
        for m in msgs { #expect(WatchMessage(userInfo: m.userInfo) == m) }
    }

    @Test func unknownKindOrVersionIsDropped() {
        var info = WatchMessage.log(id: UUID(), at: t).userInfo
        info["kind"] = "teleport"
        #expect(WatchMessage(userInfo: info) == nil)
        var future = WatchMessage.log(id: UUID(), at: t).userInfo
        future["v"] = 2
        #expect(WatchMessage(userInfo: future) == nil)
    }

    @Test func everyWatchCategoryExistsOnThePhone() {
        // The watch's category list is plain strings; this keeps it in step with the phone's enum.
        #expect(WatchAmount.categories == ExpenseCategory.allCases.map(\.rawValue))
    }

    @Test func rupeesBecomePaiseAndStayInRange() {
        #expect(WatchAmount.paise(rupees: 500) == 50_000)
        #expect(WatchAmount.paise(rupees: -5) == 0)
        #expect(WatchAmount.paise(rupees: .max) == 999_999_900)   // capped, never overflows
        #expect(WatchAmount.presets == [100, 200, 500, 1000])
    }

    @Test func theStepCyclesOneTenHundredThousand() {
        #expect(WatchAmount.steps == [1, 10, 100, 1000])
        var s = 1
        var seen: [Int] = []
        for _ in 0..<5 { s = WatchAmount.nextStep(after: s); seen.append(s) }
        #expect(seen == [10, 100, 1000, 1, 10])
    }

    @Test func theCrownMovesByTheStepAndStopsAtTheEnds() {
        #expect(WatchAmount.adjust(250, by: 3, step: 10) == (280, false))
        #expect(WatchAmount.adjust(250, by: -2, step: 100) == (50, false))
        #expect(WatchAmount.adjust(5, by: -1, step: 10) == (1, true))      // never below 1 rupee
        #expect(WatchAmount.adjust(9_999_000, by: 5, step: 1000) == (WatchAmount.maxRupees, true))
        #expect(WatchAmount.adjust(WatchAmount.maxRupees, by: 1, step: 1) == (WatchAmount.maxRupees, true))
    }

    // MARK: saving

    @Test func expenseKeepsTheMessageID() throws {
        let m = WatchMessage.expense(id: UUID(), category: "food", amountMinor: 25_000, at: t)
        deliver(m)
        #expect(drain() == 1)
        let all = try Repository<Expense>(context: container.mainContext, user: user).all()
        #expect(all.count == 1 && all[0].id == m.id && all[0].amountMinor == 25_000 && all[0].category == .food)
    }

    @Test func theSameEntryTwiceIsSavedOnce() throws {
        let m = WatchMessage.expense(id: UUID(), category: "fuel", amountMinor: 100, at: t)
        deliver(m); #expect(drain() == 1)
        deliver(m); #expect(drain() == 0)   // acked: dropped, not saved again
        #expect(try Repository<Expense>(context: container.mainContext, user: user).all().count == 1)
        #expect(WatchInbox.acked == [m.id])
    }

    @Test func aFailedSaveStaysOnDiskAndIsReplayed() {
        let m = WatchMessage.log(id: UUID(), at: t)
        deliver(m)
        #expect(WatchInbox.process { _ in throw Boom() } == 0)
        #expect(WatchInbox.pending().count == 1)
        #expect(WatchInbox.acked.isEmpty)
        #expect(drain() == 1)
        #expect(WatchInbox.pending().isEmpty)
        #expect(WatchInbox.acked == [m.id])
    }

    // MARK: matching a log to a ride by its tap time

    private func ride(from a: TimeInterval, to b: TimeInterval?) throws -> Ride {
        let rides = Repository<Ride>(context: container.mainContext, user: user)
        let r = Ride(vehicleID: UUID(), startedAt: Date(timeIntervalSince1970: a))
        r.endedAt = b.map { Date(timeIntervalSince1970: $0) }
        r.isRecording = b == nil
        rides.insert(r)
        try rides.save()
        return r
    }

    @Test func aLogInsideAClosedRideAttachesToIt() throws {
        let r = try ride(from: 100, to: 500)
        let capture = Capture(context: container.mainContext, user: user)
        #expect(try capture.log(at: Date(timeIntervalSince1970: 300)).rideID == r.id)
        #expect(try capture.log(at: Date(timeIntervalSince1970: 600)).rideID == nil)   // after it
        #expect(try capture.log(at: Date(timeIntervalSince1970: 50)).rideID == nil)    // before it
    }

    @Test func aLogDuringTheOpenRideAttachesToIt() throws {
        let r = try ride(from: 100, to: nil)
        let capture = Capture(context: container.mainContext, user: user)
        #expect(try capture.log(at: Date(timeIntervalSince1970: 200)).rideID == r.id)
        #expect(try capture.log(at: Date(timeIntervalSince1970: 50)).rideID == nil)    // before it started
    }

    // MARK: wave 2: bike handlers

    /// A bike at 12,460 km with a 500 km chain task done at `lastDone`: 12,000 leaves 40 km, which is due soon.
    private func bike(lastDone: Int) throws -> (Garage, Vehicle, ServiceTask) {
        let g = Garage(context: container.mainContext, user: user)
        let b = try g.addBike(name: "B", registration: nil, odometerKm: 12_460)
        let task = ServiceTask(vehicleID: b.id, kind: .chainLube, label: "Chain lube")
        task.intervalKm = 500
        task.lastDoneOdoKm = lastDone
        task.lastDoneAt = Date(timeIntervalSince1970: 0)
        try g.save(task, for: b)
        return (g, b, task)
    }

    @Test func bikeKindsRoundTrip() {
        let msgs: [WatchMessage] = [.taskDone(id: UUID(), taskID: UUID(), odometerKm: 12_500, at: t),
                                    .taskDone(id: UUID(), taskID: UUID(), odometerKm: nil, at: t),
                                    .snooze(id: UUID(), taskID: UUID(), days: 7, at: t),
                                    .odometer(id: UUID(), km: 12_345, at: t)]
        for m in msgs { #expect(WatchMessage(userInfo: m.userInfo) == m) }
    }

    @Test func markDoneTwiceGivesOneEvent() throws {
        let (g, b, task) = try bike(lastDone: 12_000)
        let m = WatchMessage.taskDone(id: UUID(), taskID: task.id, odometerKm: nil, at: t)
        deliver(m); #expect(drain() == 1)
        // A redelivery that slipped past the ack list (cleared defaults) still finds the event by id.
        WatchInbox.defaults = UserDefaults(suiteName: "watch-tests-\(UUID())")!
        deliver(m); _ = drain()
        #expect(try g.history(task).count == 1)
        #expect(task.lastDoneOdoKm == b.odometerKm && task.lastDoneAt == t)
    }

    @Test func markDoneBelowTheOdometerIsRefused() throws {
        let (g, _, task) = try bike(lastDone: 12_000)
        let m = WatchMessage.taskDone(id: UUID(), taskID: task.id, odometerKm: 100, at: t)
        deliver(m); #expect(drain() == 1)
        #expect(try g.history(task).isEmpty)
        #expect(WatchInbox.rejected == [m.id])
    }

    @Test func snoozeOnlyWhenDueSoonOrOverdue() throws {
        let (g, b, soon) = try bike(lastDone: 12_000)   // 40 km left of 500: soon
        let ok = ServiceTask(vehicleID: b.id, kind: .oilChange, label: "Oil")
        ok.intervalKm = 5_000; ok.lastDoneOdoKm = 12_460; ok.lastDoneAt = .now
        try g.save(ok, for: b)
        let a = WatchMessage.snooze(id: UUID(), taskID: soon.id, days: 7, at: t)
        let c = WatchMessage.snooze(id: UUID(), taskID: ok.id, days: 7, at: t)
        deliver(a); deliver(c); #expect(drain() == 2)
        #expect(soon.isSnoozed() && !ok.isSnoozed())
        #expect(WatchInbox.rejected == [c.id])
    }

    @Test func snoozeStoresADateNotADueDate() throws {
        let (_, _, task) = try bike(lastDone: 12_000)
        deliver(.snooze(id: UUID(), taskID: task.id, days: 7, at: t)); _ = drain()
        let until = try #require(task.snoozedUntil)
        #expect(Calendar.current.isDate(until, inSameDayAs: Calendar.current.date(byAdding: .day, value: 7, to: .now)!))
        #expect(task.lastDoneOdoKm == 12_000)   // due state untouched
    }

    @Test func aLowerOdometerIsRefusedAndAHigherOneSaved() throws {
        let (_, b, _) = try bike(lastDone: 12_000)
        let low = WatchMessage.odometer(id: UUID(), km: 12_000, at: t)
        deliver(low); _ = drain()
        #expect(b.odometerKm == 12_460 && WatchInbox.rejected == [low.id])
        deliver(.odometer(id: UUID(), km: 12_463, at: t)); _ = drain()
        #expect(b.odometerKm == 12_463)
    }

    @Test func aGoneTaskIsDroppedNotRetried() throws {
        _ = try bike(lastDone: 12_000)
        deliver(.taskDone(id: UUID(), taskID: UUID(), odometerKm: nil, at: t))
        #expect(drain() == 1 && WatchInbox.pending().isEmpty && WatchInbox.rejected.isEmpty)
    }
}

/// The watch's outbox lives in Shared so the phone's tests cover its rules.
@Suite struct WatchOutboxTests {
    let t = Date(timeIntervalSince1970: 1_000_000)
    func entry(_ at: Date = Date(timeIntervalSince1970: 1_000_000), state: OutboxEntry.State = .queued) -> OutboxEntry {
        var e = OutboxEntry(id: UUID(), kind: .log, at: at)
        e.state = state
        e.queuedAt = at
        return e
    }

    @Test func anAckedEntryBecomesSaved() {
        let a = entry(), b = entry()
        var o = Outbox(entries: [a, b])
        o.reconcile(acked: [a.id], now: t)
        #expect(o.entries.map(\.state) == [.saved, .queued])
        #expect(o.waiting.map(\.id) == [b.id])
    }

    @Test func anEntryUnackedFor24HoursFails() {
        var o = Outbox(entries: [entry()])
        o.reconcile(acked: [], now: t.addingTimeInterval(24 * 3600 - 1))
        #expect(o.entries[0].state == .queued)
        o.reconcile(acked: [], now: t.addingTimeInterval(24 * 3600 + 1))
        #expect(o.entries[0].state == .failed)
        #expect(o.failed.count == 1)
    }

    @Test func aSavedEntryNeverGoesBack() {
        var o = Outbox(entries: [entry(state: .saved)])
        let id = o.entries[0].id
        o.set(id, .failed)
        o.reconcile(acked: [], now: t.addingTimeInterval(48 * 3600))
        #expect(o.entries[0].state == .saved)
    }

    @Test func onlyTheLastFewSavedAreKept() {
        var o = Outbox(entries: (0..<8).map { _ in entry() })
        o.reconcile(acked: Set(o.entries.map(\.id)), now: t)
        #expect(o.entries.count == Outbox.keepSaved)
    }

    @Test func aRetriedEntryKeepsItsID() {
        let e = entry()
        #expect(e.message.id == e.id)
        #expect(WatchMessage(userInfo: e.message.userInfo)?.id == e.id)
    }

    @Test func aRefusedEntryIsRefusedNotSavedAndNeverGoesBack() {
        var o = Outbox(entries: [entry()])
        let id = o.entries[0].id
        o.reconcile(acked: [id], rejected: [id])   // the phone acks a refusal too
        #expect(o.entries[0].state == .refused)
        o.set(id, .sent)
        o.reconcile(acked: [], now: t.addingTimeInterval(48 * 3600))
        #expect(o.entries[0].state == .refused)
    }

    @Test func bikeEntriesBuildTheirMessages() {
        let task = UUID()
        var d = OutboxEntry(id: UUID(), kind: .taskDone, at: t); d.taskID = task
        var s = OutboxEntry(id: UUID(), kind: .snooze, at: t); s.taskID = task
        #expect(d.message == .taskDone(id: d.id, taskID: task, odometerKm: nil, at: t))
        #expect(s.message == .snooze(id: s.id, taskID: task, days: WatchSnooze.days, at: t))
    }

    @Test func aPendingDoneClearsTheTaskAndASavedOneLeavesItToThePhone() {
        let id = UUID()
        var snap = WidgetSnapshot(hasBike: true, odometerKm: 2_000, tasks: [.init(id: id, label: "Chain", lastDoneOdoKm: 1_000, lastDoneAt: t, intervalKm: 500)])
        #expect(snap.status(of: snap.tasks[0], at: t).urgency == .overdue)
        var e = OutboxEntry(id: UUID(), kind: .taskDone, at: t); e.taskID = id
        var o = Outbox(entries: [e])
        let shown = o.applying(to: snap)
        #expect(shown.status(of: shown.tasks[0], at: t).urgency == .ok)
        o.set(e.id, .failed)
        #expect(o.applying(to: snap) == snap)   // a failed entry shows nothing: the task is still due
        snap.tasks[0].lastDoneOdoKm = nil
        o.set(e.id, .sent)
        o.entries[0].state = .saved
        #expect(o.applying(to: snap) == snap)   // saved: the phone's snapshot is the truth
    }

    @Test func aPendingSnoozeHidesTheTaskFromTheRing() {
        let id = UUID()
        let snap = WidgetSnapshot(hasBike: true, odometerKm: 2_000, tasks: [.init(id: id, label: "Chain", lastDoneOdoKm: 1_000, lastDoneAt: t, intervalKm: 500)])
        var e = OutboxEntry(id: UUID(), kind: .snooze, at: t); e.taskID = id
        let shown = Outbox(entries: [e]).applying(to: snap)
        #expect(shown.tasks[0].isSnoozed(at: t) && shown.dueLines(at: t).isEmpty)
    }

    @Test func aTaskWithAnEntryOnItsWayOffersNothingTwice() {
        let id = UUID()
        var e = OutboxEntry(id: UUID(), kind: .taskDone, at: t); e.taskID = id
        var o = Outbox(entries: [e])
        for state in [OutboxEntry.State.queued, .sent, .failed] { o.entries[0].state = state; #expect(o.pending(for: id) != nil) }
        for state in [OutboxEntry.State.saved, .refused] { o.entries[0].state = state; #expect(o.pending(for: id) == nil) }
        #expect(Outbox(entries: [e]).pending(for: UUID()) == nil)
    }

    @Test func theOdometerNeverGoesBelowTheCurrentReading() {
        #expect(WatchOdometer.adjust(12_460, by: 3, step: 1, floor: 12_460) == (12_463, false))
        #expect(WatchOdometer.adjust(12_463, by: -10, step: 1, floor: 12_460) == (12_460, true))
        #expect(WatchOdometer.adjust(12_460, by: -1, step: 100, floor: 12_460) == (12_460, true))
        #expect(WatchOdometer.adjust(9_999_990, by: 5, step: 10, floor: 0) == (WatchOdometer.maxKm, true))
        #expect(WatchOdometer.steps == [1, 10, 100])
        #expect(WatchOdometer.nextStep(after: 100) == 1)
    }

    @Test func anOdometerEntryBuildsItsMessageAndShowsAtOnce() {
        var e = OutboxEntry(id: UUID(), kind: .odometer, at: t); e.km = 12_470
        #expect(e.message == .odometer(id: e.id, km: 12_470, at: t))
        let snap = WidgetSnapshot(hasBike: true, odometerKm: 12_460)
        #expect(Outbox(entries: [e]).applying(to: snap).odometerKm == 12_470)
        e.state = .refused
        #expect(Outbox(entries: [e]).applying(to: snap).odometerKm == 12_460)
        #expect(Outbox(entries: [e]).refused.count == 1)
    }
}
