import Foundation
import SwiftData
import WatchConnectivity

/// The phone's end of the watch link. The phone owns every store; the watch only sends
/// entries here and receives the money-free snapshot (WATCH-PLAN.md).
@MainActor
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()
    private static let seenKey = "watchSeenIDs"

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Latest snapshot wins; the system keeps only the newest context.
    func push(_ snapshot: WidgetSnapshot) {
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        try? s.updateApplicationContext([WatchContext.snapshotKey: data])
    }

    private func handle(_ info: [String: Any]) {
        guard let msg = WatchMessage(userInfo: info) else { return }
        var seen = UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? []
        guard !seen.contains(msg.id.uuidString) else { return }
        let context = Store.shared.mainContext, user = LocalStubUser.load()
        do {
            switch msg {
            case let .log(_, at):
                try Capture(context: context, user: user).log(at: at)
            case let .expense(_, category, amountMinor, at):
                try Ledger(context: context, user: user)
                    .add(category: ExpenseCategory(rawValue: category) ?? .other, amountMinor: amountMinor, at: at)
            }
        } catch { return }   // not marked seen, so a redelivery tries again
        seen.append(msg.id.uuidString)
        UserDefaults.standard.set(Array(seen.suffix(200)), forKey: Self.seenKey)
        WidgetFeed.refresh(context: context, recorder: nil)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in self.push(WidgetSnapshot.load()) }   // a freshly paired watch gets the current state
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        nonisolated(unsafe) let info = userInfo
        Task { @MainActor in self.handle(info) }
    }
}
