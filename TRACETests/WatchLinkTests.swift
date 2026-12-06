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
        #expect(["fuel", "food", "parts", "parking", "other"] == ExpenseCategory.allCases.map(\.rawValue))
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
