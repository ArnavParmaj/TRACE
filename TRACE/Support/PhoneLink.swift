import Foundation
import SwiftData
import WatchConnectivity

/// The phone's end of the watch link. The phone owns every store; the watch only sends
/// entries here and receives the money-free snapshot (WATCH-PLAN.md).
@MainActor
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        drain()
    }

    private var lastContext: [String: Data] = [:]

    /// Latest context wins; the system keeps only the newest one, so all three keys go every time.
    /// Skipped when nothing changed since the last send, unless `force` (a freshly paired watch).
    func push(_ snapshot: WidgetSnapshot, ledger: WatchLedger, rides: WatchRides, force: Bool = false) {
        let s = WCSession.default
        let enc = JSONEncoder()
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled,
              let snap = try? enc.encode(snapshot), let led = try? enc.encode(ledger), let rid = try? enc.encode(rides) else { return }
        let context = [WatchContext.snapshotKey: snap, WatchContext.ledgerKey: led, WatchContext.ridesKey: rid]
        guard force || context != lastContext else { return }
        lastContext = context
        try? s.updateApplicationContext(context)
    }

    /// Written to disk before anything else, then saved; the file goes after the save (WatchInbox).
    private func receive(_ info: [String: Any]) {
        guard let msg = WatchMessage(userInfo: info) else { return }   // unknown kind or version: dropped
        WatchInbox.store(info, id: msg.id)
        drain()
    }

    /// Saves every waiting entry. Runs on arrival, at launch and on every foreground, so one that
    /// failed once is tried again.
    func drain() {
        let context = Store.shared.mainContext, user = LocalStubUser.load()
        if WatchInbox.process({ try Self.save($0, context: context, user: user) }) > 0 {
            WidgetFeed.refresh(context: context, recorder: nil)   // carries the acks to the watch
        }
    }

    /// One entry into the store. The message id is the record id, so a repeat is found, not saved twice.
    static func save(_ msg: WatchMessage, context: ModelContext, user: any CurrentUser) throws {
        switch msg {
        case let .log(id, at):
            if try Repository<CaptureDraft>(context: context, user: user).find(id) == nil {
                try Capture(context: context, user: user).log(id: id, at: at)
            }
        case let .expense(id, category, amountMinor, at):
            if try Repository<Expense>(context: context, user: user).find(id) == nil {
                let e = try Ledger(context: context, user: user)
                    .add(id: id, category: ExpenseCategory(rawValue: category) ?? .other, amountMinor: amountMinor, at: at)
                e.updatedAt = at   // when the rider added it, so an edit made right after is newer, not "changed on phone"
                try context.save()
            }
        case let .taskDone(id, taskID, km, at):
            guard try Repository<ServiceEvent>(context: context, user: user).find(id) == nil else { return }
            let garage = Garage(context: context, user: user)
            guard let bike = try garage.bike(), let task = try garage.tasks(bike).first(where: { $0.id == taskID }) else {
                return   // task or bike is gone: nothing to do, and no point retrying
            }
            let reading = km ?? bike.odometerKm
            guard reading >= bike.odometerKm else { WatchInbox.reject(id); return }
            try garage.markDone(task, bike: bike, odometerKm: reading, at: at, id: id)
            Reminders.refresh(garage)
        case let .snooze(id, taskID, days, _):
            let garage = Garage(context: context, user: user)
            guard let bike = try garage.bike(), let task = try garage.tasks(bike).first(where: { $0.id == taskID }) else { return }
            // Same gate as the watch: only a task that is due soon or overdue can be snoozed.
            guard garage.due(task, bike).urgency <= .soon, days == WatchSnooze.days else { WatchInbox.reject(id); return }
            garage.snooze(task, days: days)
            try context.save()
            Reminders.refresh(garage)
        case let .odometer(id, km, at):
            let garage = Garage(context: context, user: user)
            guard let bike = try garage.bike() else { return }
            do { try garage.setOdometer(bike, km: km, at: at) } catch Garage.Failure.odometerWentDown { WatchInbox.reject(id) }
        case let .expenseEdit(id, target, amountMinor, category, at):
            let ledger = Ledger(context: context, user: user)
            // Gone or deleted on the phone: delete beats edit, and there is nothing to retry.
            guard let e = try Repository<Expense>(context: context, user: user).find(target) else { return }
            if at == e.updatedAt { return }   // this edit already applied (a redelivery after the ack list rolled over)
            let newCategory = category.map { ExpenseCategory(rawValue: $0) } ?? e.category
            let minor = amountMinor ?? e.amountMinor
            // The phone wins a tie or a newer phone edit; a fuel fill keeps its category (the litres would be lost);
            // an amount of zero or past the sheet's cap is not an amount.
            guard at > e.updatedAt, let newCategory, newCategory == e.category || e.litres == nil,
                  minor > 0, minor <= WatchAmount.maxRupees * 100 else { WatchInbox.reject(id); return }
            try ledger.update(e, category: newCategory, amountMinor: minor, at: e.occurredAt, litres: e.litres,
                              isFullTank: e.isFullTank, odometerKm: e.odometerKm, note: e.note)
            e.updatedAt = at   // the rider's moment, so a second queued edit is not mistaken for a phone edit
            try context.save()
        case let .expenseDelete(_, target, _):
            let ledger = Ledger(context: context, user: user)
            if let e = try Repository<Expense>(context: context, user: user).find(target) { try ledger.delete(e) }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in WidgetFeed.refresh(context: Store.shared.mainContext, recorder: nil, force: true) }   // a freshly paired watch gets the current state
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    /// The watch asks for one ride's route. Answered only while the watch is reachable, which is the only time it can ask.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        nonisolated(unsafe) let reply = replyHandler
        guard message["kind"] as? String == WatchRideDetail.requestKind, let s = message["ride"] as? String, let id = UUID(uuidString: s) else {
            reply(["ok": false, "error": "unknown"]); return
        }
        Task { @MainActor in
            let container = Store.shared, user = LocalStubUser.load()
            let detail = await Task.detached(priority: .userInitiated) { WatchFeed.detail(container: container, user: user, rideID: id) }.value
            if let detail, let data = try? JSONEncoder().encode(detail) { reply(["ok": true, "detail": data]) }
            else { reply(["ok": false, "error": "gone"]) }
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        nonisolated(unsafe) let info = userInfo
        Task { @MainActor in self.receive(info) }
    }
}
