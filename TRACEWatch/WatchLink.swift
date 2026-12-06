import Foundation
import Observation
import WatchConnectivity
import WidgetKit

/// The watch's end of the link: sends entries to the phone, keeps the latest snapshot.
@MainActor @Observable
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    private(set) var snapshot = WidgetSnapshot.load()
    /// Entries queued here that the phone has not confirmed yet. A count, no retry logic: the system queues them.
    private(set) var pending: Int { didSet { UserDefaults.standard.set(pending, forKey: "pending") } }

    private override init() {
        pending = UserDefaults.standard.integer(forKey: "pending")
        super.init()
    }

    func start() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ message: WatchMessage) {
        WCSession.default.transferUserInfo(message.userInfo)
        pending = WCSession.default.outstandingUserInfoTransfers.count
    }

    private func apply(_ data: Data) {
        guard let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return }
        snapshot = s
        s.save()   // the complication reads it from the App Group
        WidgetCenter.shared.reloadAllTimelines()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        nonisolated(unsafe) let ctx = session.receivedApplicationContext
        Task { @MainActor in
            if let d = ctx[WatchContext.snapshotKey] as? Data { self.apply(d) }
            self.pending = WCSession.default.outstandingUserInfoTransfers.count
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) {
        nonisolated(unsafe) let c = ctx
        Task { @MainActor in if let d = c[WatchContext.snapshotKey] as? Data { self.apply(d) } }
    }
    nonisolated func session(_ session: WCSession, didFinish t: WCSessionUserInfoTransfer, error: Error?) {
        Task { @MainActor in self.pending = WCSession.default.outstandingUserInfoTransfers.count }
    }
}
