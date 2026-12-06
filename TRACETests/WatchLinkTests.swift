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
}
