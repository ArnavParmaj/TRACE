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
    /// What the screens show: the phone's snapshot plus what the rider just confirmed (see `Outbox.applying`).
    var display: WidgetSnapshot { outbox.applying(to: snapshot) }

    private override init() { super.init() }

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
        outbox = Outbox(entries: [])
        let chain = Self.sampleID("Chain lube")
        if args.contains("-samplePending") { outbox.entries = [OutboxEntry(id: UUID(), kind: .taskDone, at: now, taskID: chain, label: "Chain lube")] }
        if args.contains("-sampleRefused") {
            var e = OutboxEntry(id: UUID(), kind: .odometer, at: now, km: 12_000)
            e.state = .refused
            outbox.entries = [e]
        }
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

    private func queue(_ entry: OutboxEntry) -> OutboxEntry {
        phoneNear = WCSession.default.isReachable
        outbox.entries.append(entry)
        outbox.save()
        WCSession.default.transferUserInfo(entry.message.userInfo)
        Haptic.saved(phoneNear: phoneNear)
        return entry
    }

    // MARK: Receiving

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
            if let d = ctx[WatchContext.snapshotKey] as? Data { self.apply(d) }
            self.phoneNear = WCSession.default.isReachable
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) {
        nonisolated(unsafe) let c = ctx
        Task { @MainActor in if let d = c[WatchContext.snapshotKey] as? Data { self.apply(d) } }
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
