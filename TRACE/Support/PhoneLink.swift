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

    /// Latest snapshot wins; the system keeps only the newest context.
    func push(_ snapshot: WidgetSnapshot) {
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        try? s.updateApplicationContext([WatchContext.snapshotKey: data])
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
                try Ledger(context: context, user: user)
                    .add(id: id, category: ExpenseCategory(rawValue: category) ?? .other, amountMinor: amountMinor, at: at)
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
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in self.push(WidgetSnapshot.load()) }   // a freshly paired watch gets the current state
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        nonisolated(unsafe) let info = userInfo
        Task { @MainActor in self.receive(info) }
    }
}
