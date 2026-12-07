import Foundation
import SwiftData
import Testing
@testable import TRACE

private struct TestUser: CurrentUser { let ownerID = UUID() }

@MainActor
@Suite(.serialized) struct WatchPayloadTests {
    let container = try! Store.container(inMemory: true)
    fileprivate let user = TestUser()
    let t = Date(timeIntervalSince1970: 1_000_000)

    init() {
        WatchInbox.directory = URL.temporaryDirectory.appending(path: "inbox-\(UUID())", directoryHint: .isDirectory)
        WatchInbox.defaults = UserDefaults(suiteName: "watch-payload-tests-\(UUID())")!
    }

    private var context: ModelContext { container.mainContext }
    private func deliver(_ m: WatchMessage) { WatchInbox.store(m.userInfo, id: m.id) }
    private func drain() -> Int { WatchInbox.process { try PhoneLink.save($0, context: context, user: user) } }
    private func expenses() throws -> [Expense] { try Repository<Expense>(context: context, user: user).all() }
    private func add(_ amount: Int = 10_000, _ cat: ExpenseCategory = .food, at: Date? = nil) throws -> Expense {
        try Ledger(context: context, user: user).add(category: cat, amountMinor: amount, at: at ?? t)
    }
    private func rejected(_ m: WatchMessage) -> Bool { WatchInbox.rejected.contains(m.id) }

    // MARK: wire format

    @Test func theMoneyKindsRoundTrip() {
        let target = UUID()
        let msgs: [WatchMessage] = [
            .expenseEdit(id: UUID(), target: target, amountMinor: 12_300, category: "fuel", at: t),
            .expenseEdit(id: UUID(), target: target, amountMinor: nil, category: "parts", at: t),
            .expenseEdit(id: UUID(), target: target, amountMinor: 500, category: nil, at: t),
            .expenseDelete(id: UUID(), target: target, at: t),
        ]
        for m in msgs {
            #expect(WatchMessage(userInfo: m.userInfo) == m)
            #expect(WatchInbox.store(m.userInfo, id: m.id))   // plist-safe, so transferUserInfo can carry it
        }
    }

    @Test func aMoneyMessageWithoutATargetIsDropped() {
        var i = WatchMessage.expenseDelete(id: UUID(), target: UUID(), at: t).userInfo
        i["target"] = nil
        #expect(WatchMessage(userInfo: i) == nil)
    }

    // MARK: thinning

    private func winding(_ n: Int) -> [(lat: Double, lon: Double)] {
        (0..<n).map { i in (18.5 + Double(i) * 0.00018 + 0.002 * sin(Double(i) / 40), 73.8 + 0.01 * sin(Double(i) / 700) + 0.001 * cos(Double(i) / 13)) }
    }

    @Test func a200KmRideThinsTo200PointsOrFewerKeepingBothEnds() {
        let line = winding(10_000)
        let thin = RouteThin.simplify(line)
        #expect(thin.count <= 200 && thin.count >= 2)
        #expect(thin.first?.lat == line.first?.lat && thin.first?.lon == line.first?.lon)
        #expect(thin.last?.lat == line.last?.lat && thin.last?.lon == line.last?.lon)
    }

    @Test func aShortRideKeepsItsShape() {
        let line = [(18.0, 73.0), (18.0, 73.001), (18.001, 73.001)].map { (lat: $0.0, lon: $0.1) }
        #expect(RouteThin.simplify(line).count == 3)   // the corner is far more than 10 m off the chord
        let straight = (0..<50).map { (lat: 18.0, lon: 73.0 + Double($0) * 0.0001) }
        #expect(RouteThin.simplify(straight).count == 2)   // a dead-straight road is its two ends
    }

    @Test func tinyInputsComeBackWhole() {
        #expect(RouteThin.simplify([]).isEmpty)
        #expect(RouteThin.simplify([(lat: 1, lon: 2)]).count == 1)
        #expect(RouteThin.simplify([(lat: 1, lon: 2), (lat: 1, lon: 2)]).count == 2)
        // every fix the same place: nothing to drop but nothing to crash on
        #expect(RouteThin.simplify(Array(repeating: (lat: 1.0, lon: 2.0), count: 500)).count <= 200)
    }

    @Test func heightsAreSampledEvenlyAndKeepTheLast() {
        let s = RouteThin.sample(Array(0..<1000), maxCount: 60)
        #expect(s.count == 60 && s.first == 0 && s.last == 999)
        #expect(RouteThin.sample([1, 2, 3], maxCount: 60) == [1, 2, 3])
    }

    private func fixes(_ n: Int) -> [Fix] {
        winding(n).enumerated().map { i, p in
            Fix(time: t.addingTimeInterval(Double(i)), lat: p.lat, lon: p.lon, altitudeM: 500 + 80 * sin(Double(i) / 900), speedMps: 20, accuracyM: 5)
        }
    }

    @Test func aRideDetailIsThinnedAndSmall() throws {
        let a = RideAnalysis(fixes(10_000))
        let d = try #require(WatchFeed.detail(of: a, id: UUID()))
        #expect(d.poly.count <= 400 && d.poly.count >= 4 && d.poly.count % 2 == 0)
        #expect(d.elev.count <= 120 && d.elev.count % 2 == 0)
        #expect(try JSONEncoder().encode(d).count < 16_000)   // far below what one message may carry
        let first = try #require(a.start), last = try #require(a.end)
        #expect(abs(d.poly[0] - first.lat) < 0.00001 && abs(d.poly[d.poly.count - 1] - last.lon) < 0.00001)
    }

    @Test func aRideWithNoRouteHasNoDetail() {
        #expect(WatchFeed.detail(of: RideAnalysis([]), id: UUID()) == nil)
        #expect(WatchFeed.detail(of: RideAnalysis(fixes(1)), id: UUID()) == nil)
    }

    @Test func detailReadsASavedRideOnItsOwnContext() throws {
        let rides = Repository<Ride>(context: context, user: user)
        let r = Ride(vehicleID: UUID(), startedAt: t)
        r.endedAt = t.addingTimeInterval(500)
        rides.insert(r)
        let samples = Repository<RouteSample>(context: context, user: user)
        for f in fixes(500) {
            let s = RouteSample(rideID: r.id, timestamp: f.time, lat: f.lat, lon: f.lon)
            s.speedMps = f.speedMps; s.horizontalAccuracyM = f.accuracyM
            samples.insert(s)
        }
        try context.save()
        #expect(WatchFeed.detail(container: container, user: user, rideID: r.id) != nil)
        #expect(WatchFeed.detail(container: container, user: user, rideID: UUID()) == nil)   // unknown ride
        #expect(WatchFeed.detail(container: container, user: TestUser(), rideID: r.id) == nil)   // another owner
    }

    // MARK: ledger and rides payloads

    @Test func theLedgerHoldsThe30NewestAndTheWholeWeek() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)   // inside one ISO week
        let week = MoneyView.Period.week.span(offset: 0, now: now)
        for i in 0..<40 { _ = try add(1_000 + i, .food, at: week.start.addingTimeInterval(Double(i) * 60)) }
        _ = try add(999_999, .fuel, at: week.start.addingTimeInterval(-86_400))   // last week: not in the total
        let l = WatchFeed.ledger(context: context, user: user, now: now)
        #expect(l.entries.count == 30)
        #expect(l.entries.first?.amountMinor == 1_039)   // newest first
        #expect(l.weekMinor == (0..<40).reduce(0) { $0 + 1_000 + $1 })
    }

    @Test func anEmptyLedgerIsEmpty() {
        let l = WatchFeed.ledger(context: context, user: user)
        #expect(l.entries.isEmpty && l.weekMinor == 0)
    }

    @Test func thirtyWorstCaseEntriesStayWellUnderTheLimit() throws {
        let worst = WatchLedger.Entry(id: UUID(), at: t, category: "parking", amountMinor: WatchAmount.maxRupees * 100, fuel: true, updatedAt: t)
        let l = WatchLedger(entries: Array(repeating: worst, count: WatchLedger.maxEntries), weekMinor: .max)
        #expect(try JSONEncoder().encode(l).count < 16_000)
    }

    @Test func theLedgerFlagsFuelWithLitres() throws {
        _ = try Ledger(context: context, user: user).add(category: .fuel, amountMinor: 50_000, at: t, litres: 5, isFullTank: true, odometerKm: 100)
        _ = try add(100, .fuel, at: t.addingTimeInterval(10))   // fuel with no litres: category may change
        let l = WatchFeed.ledger(context: context, user: user)
        #expect(l.entries.map(\.fuel) == [false, true])
    }

    @Test func theSnapshotCarriesNoMoney() {
        let names = Set(Mirror(reflecting: WidgetSnapshot()).children.compactMap(\.label).map { $0.lowercased() })
        #expect(names.allSatisfy { !$0.contains("expense") && !$0.contains("ledger") && !$0.contains("amount") && !$0.contains("money") && !$0.contains("spend") })
        #expect(!names.isEmpty)
    }

    @Test func theRidesPayloadIsTheTwentyNewestFinishedRides() throws {
        let rides = Repository<Ride>(context: context, user: user)
        for i in 0..<25 {
            let r = Ride(vehicleID: UUID(), startedAt: t.addingTimeInterval(Double(i) * 10_000))
            r.endedAt = r.startedAt.addingTimeInterval(3_600)
            r.distanceM = 1_000 * (i + 1); r.title = "Ride \(i)"
            rides.insert(r)
        }
        let open = Ride(vehicleID: UUID(), startedAt: t.addingTimeInterval(1_000_000)); open.isRecording = true
        rides.insert(open)
        try context.save()
        let p = WatchFeed.rides(context: context, user: user)
        #expect(p.items.count == 20 && p.items.first?.name == "Ride 24" && p.items.last?.name == "Ride 5")
        #expect(!p.items.contains { $0.id == open.id })   // a ride still recording is not a finished ride
        #expect(WatchFeed.rides(context: container.mainContext, user: TestUser()).items.isEmpty)
    }

    @Test func theClockAndKmReadLikeThePhone() {
        for s in [0, 59, 60, 3_599, 3_600, 3_661, 86_399] { #expect(WatchRides.clock(s) == StatCell.clock(s)) }
        #expect(WatchRides.km(12_345) == "12.3" && WatchRides.km(0) == "0.0")
    }

    // MARK: expense edit and delete (WATCH-DESIGN §6)

    @Test func aNewerEditChangesAmountAndCategory() throws {
        let e = try add(10_000, .food)
        let m = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 25_000, category: "parts", at: e.updatedAt.addingTimeInterval(10))
        deliver(m); #expect(drain() == 1)
        let got = try #require(try expenses().first)
        #expect(got.amountMinor == 25_000 && got.category == .parts && !rejected(m))
        #expect(got.updatedAt == e.updatedAt.addingTimeInterval(10) || got.updatedAt == m.userInfoAt)
    }

    @Test func anEditCanChangeOnlyTheAmountOrOnlyTheCategory() throws {
        let e = try add(10_000, .food)
        let a = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 20_000, category: nil, at: e.updatedAt.addingTimeInterval(1))
        let b = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: nil, category: "other", at: e.updatedAt.addingTimeInterval(2))
        deliver(a); deliver(b); #expect(drain() == 2)
        let got = try #require(try expenses().first)
        #expect(got.amountMinor == 20_000 && got.category == .other)
    }

    @Test func anOlderEditIsRefusedAndThePhoneKeepsItsValue() throws {
        let e = try add(10_000, .food)
        Repository<Expense>(context: context, user: user).update(e) { $0.amountMinor = 77_700 }   // the phone edits later
        try context.save()
        let m = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 25_000, category: nil, at: e.updatedAt.addingTimeInterval(-60))
        deliver(m); #expect(drain() == 1)
        #expect(try expenses().first?.amountMinor == 77_700)
        #expect(rejected(m))
    }

    @Test func aTieGoesToThePhone() throws {
        let e = try add(10_000, .food)
        let m = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 25_000, category: nil, at: e.updatedAt.addingTimeInterval(-0.001))
        deliver(m); _ = drain()
        #expect(try expenses().first?.amountMinor == 10_000 && rejected(m))
    }

    @Test func deleteBeatsAnEditThatArrivesLater() throws {
        let e = try add()
        let del = WatchMessage.expenseDelete(id: UUID(), target: e.id, at: t.addingTimeInterval(5))
        let edit = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 99_900, category: nil, at: t.addingTimeInterval(500))
        deliver(del); #expect(drain() == 1)
        #expect(try expenses().isEmpty)
        deliver(edit); #expect(drain() == 1)   // acked and dropped: nothing to retry, nothing resurrected
        #expect(try expenses().isEmpty && !rejected(edit))
        #expect(WatchInbox.pending().isEmpty)
    }

    @Test func aDeleteIsSoftAndRepeatSafe() throws {
        let e = try add()
        let del = WatchMessage.expenseDelete(id: UUID(), target: e.id, at: t)
        deliver(del); _ = drain()
        deliver(del); #expect(drain() == 0)
        let all = try context.fetch(FetchDescriptor<Expense>())
        #expect(all.count == 1 && all[0].deletedAt != nil)   // a tombstone, invariant 5
        let again = WatchMessage.expenseDelete(id: UUID(), target: e.id, at: t)   // a second delete of a gone expense
        deliver(again); #expect(drain() == 1)
    }

    @Test func aFuelFillKeepsItsCategoryAndLitres() throws {
        let fill = try Ledger(context: context, user: user).add(category: .fuel, amountMinor: 50_000, at: t, litres: 5, isFullTank: true, odometerKm: 100)
        let toFood = WatchMessage.expenseEdit(id: UUID(), target: fill.id, amountMinor: nil, category: "food", at: fill.updatedAt.addingTimeInterval(5))
        deliver(toFood); _ = drain()
        #expect(rejected(toFood) && fill.category == .fuel && fill.litres == 5)
        let price = WatchMessage.expenseEdit(id: UUID(), target: fill.id, amountMinor: 60_000, category: "fuel", at: fill.updatedAt.addingTimeInterval(9))
        deliver(price); _ = drain()
        #expect(!rejected(price) && fill.amountMinor == 60_000 && fill.litres == 5 && fill.isFullTank == true && fill.odometerKm == 100)
    }

    @Test func aWatchEditLeavesFusionAlone() throws {
        let rides = Repository<Ride>(context: context, user: user)
        let r = Ride(vehicleID: UUID(), startedAt: t.addingTimeInterval(-100)); r.endedAt = t.addingTimeInterval(100)
        rides.insert(r); try context.save()
        let e = try add(10_000, .food, at: t)
        #expect(e.rideID == r.id)
        let m = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 20_000, category: "parking", at: e.updatedAt.addingTimeInterval(5))
        deliver(m); _ = drain()
        #expect(e.rideID == r.id && e.occurredAt == t && e.amountMinor == 20_000)   // time and ride link are phone-only
        let del = WatchMessage.expenseDelete(id: UUID(), target: UUID(), at: t)       // deleting nothing touches nothing
        deliver(del); _ = drain()
        #expect(try expenses().count == 1)
    }

    @Test func badAmountsAndCategoriesAreRefused() throws {
        let e = try add(10_000, .food)
        let cases: [WatchMessage] = [
            .expenseEdit(id: UUID(), target: e.id, amountMinor: 0, category: nil, at: e.updatedAt.addingTimeInterval(1)),
            .expenseEdit(id: UUID(), target: e.id, amountMinor: -5, category: nil, at: e.updatedAt.addingTimeInterval(2)),
            .expenseEdit(id: UUID(), target: e.id, amountMinor: WatchAmount.maxRupees * 100 + 1, category: nil, at: e.updatedAt.addingTimeInterval(3)),
            .expenseEdit(id: UUID(), target: e.id, amountMinor: nil, category: "rocket", at: e.updatedAt.addingTimeInterval(4)),
        ]
        for m in cases { deliver(m) }
        _ = drain()
        #expect(cases.allSatisfy(rejected))
        #expect(try expenses().first?.amountMinor == 10_000 && e.category == .food)
    }

    @Test func twoQueuedEditsBothApplyInOrder() throws {
        let e = try add(10_000, .food)
        let first = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 20_000, category: nil, at: e.updatedAt.addingTimeInterval(1))
        let second = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 30_000, category: nil, at: e.updatedAt.addingTimeInterval(2))
        deliver(first); deliver(second)
        _ = drain()   // the phone saves them a moment later than the rider made them
        #expect(try expenses().first?.amountMinor == 30_000)
        #expect(!rejected(first) && !rejected(second))
    }

    @Test func anEditMadeRightAfterTheAddIsNotChangedOnPhone() throws {
        let add = WatchMessage.expense(id: UUID(), category: "food", amountMinor: 10_000, at: t)
        let edit = WatchMessage.expenseEdit(id: UUID(), target: add.id, amountMinor: 15_000, category: nil, at: t.addingTimeInterval(20))
        deliver(add); deliver(edit)
        #expect(drain() == 2)   // both arrive long after the rider made them
        #expect(try expenses().first?.amountMinor == 15_000 && !rejected(edit))
    }

    @Test func aRedeliveredEditIsNotAConflict() throws {
        let e = try add()
        let m = WatchMessage.expenseEdit(id: UUID(), target: e.id, amountMinor: 20_000, category: nil, at: e.updatedAt.addingTimeInterval(5))
        deliver(m); _ = drain()
        // the id fell off the acked list: the same edit arrives again
        WatchInbox.defaults.removeObject(forKey: "watchAckedIDs")
        deliver(m); _ = drain()
        #expect(try expenses().first?.amountMinor == 20_000 && !rejected(m))
    }
}

private extension WatchMessage {
    var userInfoAt: Date { Date(timeIntervalSince1970: userInfo["at"] as? TimeInterval ?? 0) }
}
