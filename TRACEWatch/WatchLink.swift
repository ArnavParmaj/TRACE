import Foundation
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit

/// The watch's end of the link: an outbox of entries for the phone, and the latest snapshot.
@MainActor @Observable
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    private(set) var snapshot = WidgetSnapshot.load()
    private(set) var outbox = Outbox.load()
    private(set) var phoneNear = false
    /// Money and rides, each from its own context key and kept on the watch only (nil: never received).
    /// The complication reads the App Group, not these, so no amount can reach a watch face (decision 103).
    private(set) var ledger: WatchLedger? = WatchLink.loaded(WatchContext.ledgerKey)
    private(set) var rides: WatchRides? = WatchLink.loaded(WatchContext.ridesKey)
    /// The routes of the last 10 rides opened, oldest first, so they open with the phone away.
    private(set) var details: [WatchRideDetail] = WatchLink.loaded("rideDetails") ?? []
    static let detailsKey = "rideDetails"
    static let keepDetails = 10
    /// What the screens show: the phone's snapshot plus what the rider just confirmed (see `Outbox.applying`).
    var display: WidgetSnapshot { outbox.applying(to: snapshot) }
    /// The phone's ledger with the rider's own adds, edits and deletes already in it.
    var ledgerDisplay: WatchLedger? { outbox.applying(to: ledger) }

    private override init() { super.init() }

    private static func loaded<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private static func store<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    func start() {
        WCSession.default.delegate = self
        WCSession.default.activate()
        outbox.reconcile(acked: Set(snapshot.acked ?? []), rejected: Set(snapshot.rejected ?? []))
        outbox.save()
    }

    /// Debug only (`-sampleSnapshot`): three tasks, so the screens can be checked in the simulator without a phone.
    static func sampleID(_ label: String) -> UUID {
        var b = [UInt8](repeating: 0, count: 16)
        for (i, c) in label.utf8.enumerated() { b[i % 16] = b[i % 16] &+ c &* UInt8(truncatingIfNeeded: i + 1) }
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    func useSampleSnapshot() {
        let now = Date.now
        func task(_ label: String, last: Int) -> WidgetSnapshot.Task {
            .init(id: Self.sampleID(label), label: label, lastDoneOdoKm: last, lastDoneAt: now, intervalKm: 500)
        }
        var fresh = WidgetSnapshot.Task(id: Self.sampleID("Brake pads"), label: "Brake pads", intervalKm: 5_000)   // no history yet
        fresh.lastDoneOdoKm = nil
        var s = WidgetSnapshot(hasBike: true, odometerKm: 12_460, tasks: [task("Chain lube", last: 11_900), task("Oil change", last: 12_100), task("Tyre pressure", last: 12_450), fresh])
        if ProcessInfo.processInfo.arguments.contains("-sampleParked") {   // nothing due: the ring shows days since the last ride
            s.tasks = [task("Tyre pressure", last: 12_450), fresh]
            s.rides = [.init(id: UUID(), endedAt: now.addingTimeInterval(-15 * 86_400), km: 40, minutes: 80, topKph: 90)]
        }
        let args = ProcessInfo.processInfo.arguments
        s.docs = [.init(id: UUID(), label: "Insurance", expiresOn: now.addingTimeInterval(20 * 86_400)),
                  .init(id: UUID(), label: "PUC", expiresOn: now.addingTimeInterval(-3 * 86_400)),
                  .init(id: UUID(), label: "RC", expiresOn: now.addingTimeInterval(900 * 86_400))]
        if args.contains("-sampleNoBike") { s = WidgetSnapshot() }
        if args.contains("-sampleNoTasks") { s.tasks = [] }
        if args.contains("-sampleNoDocs") { s.docs = [] }
        snapshot = s
        useSampleRides(args)
        useSampleLedger(args)
        outbox = Outbox(entries: [])
        let chain = Self.sampleID("Chain lube")
        if args.contains("-samplePending") { outbox.entries = [OutboxEntry(id: UUID(), kind: .taskDone, at: now, taskID: chain, label: "Chain lube")] }
        if args.contains("-sampleChanged") {   // the phone refused an edit to the first expense
            var e = OutboxEntry(id: UUID(), kind: .expenseEdit, at: now, amountMinor: 20_000)
            e.target = Self.sampleID("expense0"); e.state = .refused
            outbox.entries = [e]
        }
        if args.contains("-sampleEditQueued") {   // an edit to the first expense and a delete of the third, still on their way
            var e = OutboxEntry(id: UUID(), kind: .expenseEdit, at: now, amountMinor: 30_000)
            e.target = Self.sampleID("expense0")
            var d = OutboxEntry(id: UUID(), kind: .expenseDelete, at: now)
            d.target = Self.sampleID("expense2")
            outbox.entries = [e, d, OutboxEntry(id: UUID(), kind: .expense, at: now, category: "food", amountMinor: 7_500)]
        }
        if args.contains("-sampleRefused") {
            var e = OutboxEntry(id: UUID(), kind: .odometer, at: now, km: 12_000)
            e.state = .refused
            outbox.entries = [e]
        }
    }

    /// Debug only: `-sampleNoRides` (never received), `-sampleRidesEmpty`; otherwise five rides, the first three cached.
    private func useSampleRides(_ args: [String]) {
        rides = args.contains("-sampleNoRides") ? nil : WatchRides(items: args.contains("-sampleRidesEmpty") ? [] : Self.sampleRides())
        details = (rides?.items.prefix(args.contains("-sampleNoCache") ? 0 : 3)).map { $0.map { Self.sampleDetail($0.id) } } ?? []
    }

    /// Debug only: `-sampleNoLedger` (never received), `-sampleLedgerEmpty`; otherwise six expenses, the second a fuel fill.
    private func useSampleLedger(_ args: [String]) {
        if args.contains("-sampleNoLedger") { ledger = nil; return }
        if args.contains("-sampleLedgerEmpty") { ledger = WatchLedger(); return }
        let now = Date.now
        let rows: [(String, Int, Bool, Double)] = [("food", 18_000, false, 1), ("fuel", 410_050, true, 3), ("parking", 4_000, false, 30),
                                                   ("parts", 999_999_900, false, 50), ("other", 25_000, false, 200), ("food", 12_000, false, 900)]
        let entries = rows.enumerated().map { i, r in
            WatchLedger.Entry(id: Self.sampleID("expense\(i)"), at: now.addingTimeInterval(-r.3 * 3_600), category: r.0, amountMinor: r.1, fuel: r.2, updatedAt: now.addingTimeInterval(-r.3 * 3_600))
        }
        ledger = WatchLedger(entries: entries, weekMinor: 432_050)
    }

    private static func sampleRides() -> [WatchRides.Item] {
        let now = Date.now
        let names = ["Lonavala chai run", "Bandra → Lonavala via the old Khopoli ghat road", "Sat 6 Dec", "R", "Pune → Mahabaleshwar"]
        return names.enumerated().map { i, name in
            let start = now.addingTimeInterval(-Double(i + 1) * 86_400 * 2)
            let km = [42_300, 118_900, 6_400, 212_000, 87_500][i]
            return .init(id: sampleID("ride\(i)"), name: name, startedAt: start, endedAt: start.addingTimeInterval(Double(km) / 11),
                         distanceM: km, movingS: km / 14, elapsedS: km / 11, climbM: [310, 1_240, 12, 2_980, 640][i],
                         avgKph: [51, 63, 38, 71, 55][i], maxKph: [96, 118, 61, 142, 104][i])
        }
    }

    private static func sampleDetail(_ id: UUID) -> WatchRideDetail {
        let poly = (0..<120).flatMap { i -> [Double] in
            let a = Double(i) / 120 * 5 * .pi
            return [18.5 + 0.02 * Double(i) / 120 + 0.004 * sin(a), 73.8 + 0.03 * Double(i) / 120 + 0.006 * cos(a * 0.7)]
        }
        let elev = (0..<60).flatMap { i in [Double(i) * 0.7, 560 + 90 * sin(Double(i) / 9)] }
        return .init(id: id, poly: poly, elev: elev)
    }

    // MARK: Entering

    /// Capture never waits (invariant 7): this returns as soon as the entry is queued.
    @discardableResult
    func log() -> OutboxEntry { queue(OutboxEntry(id: UUID(), kind: .log, at: .now)) }

    @discardableResult
    func addExpense(amountMinor: Int, category: String) -> OutboxEntry {
        queue(OutboxEntry(id: UUID(), kind: .expense, at: .now, category: category, amountMinor: amountMinor))
    }

    @discardableResult
    func markDone(task: UUID, label: String) -> OutboxEntry {
        queue(OutboxEntry(id: UUID(), kind: .taskDone, at: .now, taskID: task, label: label))
    }

    @discardableResult
    func snooze(task: UUID, label: String) -> OutboxEntry {
        queue(OutboxEntry(id: UUID(), kind: .snooze, at: .now, taskID: task, label: label))
    }

    @discardableResult
    func setOdometer(km: Int) -> OutboxEntry {
        queue(OutboxEntry(id: UUID(), kind: .odometer, at: .now, km: km))
    }

    /// Only what changed is sent: nil leaves the amount or the category as it is.
    @discardableResult
    func editExpense(_ target: UUID, amountMinor: Int? = nil, category: String? = nil) -> OutboxEntry {
        var e = OutboxEntry(id: UUID(), kind: .expenseEdit, at: .now, category: category, amountMinor: amountMinor)
        e.target = target
        return queue(e)
    }

    @discardableResult
    func deleteExpense(_ target: UUID) -> OutboxEntry {
        var e = OutboxEntry(id: UUID(), kind: .expenseDelete, at: .now)
        e.target = target
        Haptic.confirmDelete()   // the delete haptic (Q3), not the saved one too
        return queue(e, haptic: false)
    }

    /// CHANGED ON PHONE is shown once: leaving the money list clears it.
    func clearChangedOnPhone() {
        outbox.entries.removeAll { $0.kind == .expenseEdit && $0.state == .refused }
        outbox.save()
    }

    func retry(_ id: UUID) {
        guard let i = outbox.entries.firstIndex(where: { $0.id == id }) else { return }
        outbox.entries[i].state = .queued
        outbox.entries[i].queuedAt = .now
        outbox.save()
        WCSession.default.transferUserInfo(outbox.entries[i].message.userInfo)   // same id: the phone saves it once
    }

    func discard(_ id: UUID) {
        outbox.entries.removeAll { $0.id == id && ($0.state == .failed || $0.state == .refused) }
        outbox.save()
    }

    private func queue(_ entry: OutboxEntry, haptic: Bool = true) -> OutboxEntry {
        phoneNear = WCSession.default.isReachable
        outbox.entries.append(entry)
        outbox.save()
        WCSession.default.transferUserInfo(entry.message.userInfo)
        if haptic { Haptic.saved(phoneNear: phoneNear) }
        return entry
    }

    // MARK: Ride detail

    enum DetailResult: Equatable { case ready(WatchRideDetail), phoneNeeded, none }

    func cachedDetail(_ id: UUID) -> WatchRideDetail? { details.first { $0.id == id } }

    /// A cached route at once; otherwise ask the phone, which only answers while it is reachable.
    /// Gives up after `timeout` so a phone that went away mid-answer cannot leave the screen waiting.
    func detail(of id: UUID, timeout: Duration = .seconds(8)) async -> DetailResult {
        if let d = cachedDetail(id) { return .ready(d) }
        let s = WCSession.default
        guard s.activationState == .activated, s.isReachable else { return .phoneNeeded }
        let result: DetailResult = await withCheckedContinuation { c in
            let once = Once(c)
            s.sendMessage(["kind": WatchRideDetail.requestKind, "ride": id.uuidString], replyHandler: { reply in
                guard reply["ok"] as? Bool == true, let d = reply["detail"] as? Data, let detail = try? JSONDecoder().decode(WatchRideDetail.self, from: d) else {
                    once.finish(reply["error"] as? String == "gone" ? .none : .phoneNeeded); return
                }
                once.finish(.ready(detail))
            }, errorHandler: { _ in once.finish(.phoneNeeded) })
            Task { try? await Task.sleep(for: timeout); once.finish(.phoneNeeded) }
        }
        if case let .ready(d) = result {
            details.removeAll { $0.id == d.id }
            details = Array((details + [d]).suffix(Self.keepDetails))
            Self.store(details, Self.detailsKey)
        }
        return result
    }

    // MARK: Receiving

    /// Every key the phone sent: a context carries the snapshot, the ledger and the rides together.
    private func apply(context ctx: [String: Any]) {
        let dec = JSONDecoder()
        if let d = ctx[WatchContext.ledgerKey] as? Data, let l = try? dec.decode(WatchLedger.self, from: d) {
            ledger = l
            Self.store(l, WatchContext.ledgerKey)
        }
        if let d = ctx[WatchContext.ridesKey] as? Data, let r = try? dec.decode(WatchRides.self, from: d) {
            rides = r
            Self.store(r, WatchContext.ridesKey)
            let live = Set(r.items.map(\.id))
            details.removeAll { !live.contains($0.id) }   // a ride deleted on the phone leaves the cache too
            Self.store(details, Self.detailsKey)
        }
        if let d = ctx[WatchContext.snapshotKey] as? Data { apply(d) }
    }

    private func apply(_ data: Data) {
        guard let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return }
        snapshot = s
        s.save()   // the complication reads it from the App Group
        WidgetCenter.shared.reloadAllTimelines()
        outbox.reconcile(acked: Set(s.acked ?? []), rejected: Set(s.rejected ?? []))
        outbox.save()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        nonisolated(unsafe) let ctx = session.receivedApplicationContext
        Task { @MainActor in
            self.apply(context: ctx)
            self.phoneNear = WCSession.default.isReachable
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) {
        nonisolated(unsafe) let c = ctx
        Task { @MainActor in self.apply(context: c) }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.phoneNear = WCSession.default.isReachable }
    }
    /// The phone has the entry (not yet saved: SAVED waits for the ack).
    nonisolated func session(_ session: WCSession, didFinish t: WCSessionUserInfoTransfer, error: Error?) {
        let id = (t.userInfo["id"] as? String).flatMap(UUID.init)
        let failed = error != nil
        Task { @MainActor in
            guard let id else { return }
            self.outbox.set(id, failed ? .failed : .sent)
            self.outbox.save()
        }
    }
}

/// Resumes a continuation exactly once, whichever of the reply, the error or the timeout comes first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<WatchLink.DetailResult, Never>?
    init(_ c: CheckedContinuation<WatchLink.DetailResult, Never>) { continuation = c }
    func finish(_ r: WatchLink.DetailResult) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(returning: r)
    }
}

/// The approved haptic set (WATCH-DESIGN §2).
enum Haptic {
    static func play(_ type: WKHapticType) { WKInterfaceDevice.current().play(type) }
    static func press() { play(.click) }
    static func saved(phoneNear: Bool) { play(phoneNear ? .success : .retry) }   // away: retry (Q4)
    static func confirmDelete() { play(.retry) }                                    // Q3
    static func limitUp() { play(.directionUp) }
    static func limitDown() { play(.directionDown) }
    static func away() { play(.failure) }
}
