import Foundation

/// What the watch sends the phone. Plist types only, so `transferUserInfo` can queue it
/// while the phone is out of reach. `id` makes a retried transfer harmless.
enum WatchMessage: Equatable, Sendable {
    case log(id: UUID, at: Date)
    case expense(id: UUID, category: String, amountMinor: Int, at: Date)
    /// Mark a service task done. `odometerKm` nil means "at the current reading".
    case taskDone(id: UUID, taskID: UUID, odometerKm: Int?, at: Date)
    /// Hide a task for `days` from the phone's today. The phone works out the date (decision 97).
    case snooze(id: UUID, taskID: UUID, days: Int, at: Date)
    case odometer(id: UUID, km: Int, at: Date)
    /// Change an expense's amount or category (not both required). `at` is when the rider edited it.
    case expenseEdit(id: UUID, target: UUID, amountMinor: Int?, category: String?, at: Date)
    case expenseDelete(id: UUID, target: UUID, at: Date)

    var userInfo: [String: Any] {
        switch self {
        case let .log(id, at):
            ["v": 1, "kind": "log", "id": id.uuidString, "at": at.timeIntervalSince1970]
        case let .expense(id, category, amountMinor, at):
            ["v": 1, "kind": "expense", "id": id.uuidString, "category": category, "amount": amountMinor, "at": at.timeIntervalSince1970]
        case let .taskDone(id, taskID, km, at):
            { var i: [String: Any] = ["v": 1, "kind": "taskDone", "id": id.uuidString, "task": taskID.uuidString, "at": at.timeIntervalSince1970]
              i["km"] = km
              return i }()
        case let .snooze(id, taskID, days, at):
            ["v": 1, "kind": "snooze", "id": id.uuidString, "task": taskID.uuidString, "days": days, "at": at.timeIntervalSince1970]
        case let .odometer(id, km, at):
            ["v": 1, "kind": "odometer", "id": id.uuidString, "km": km, "at": at.timeIntervalSince1970]
        case let .expenseEdit(id, target, amount, category, at):
            { var i: [String: Any] = ["v": 1, "kind": "expenseEdit", "id": id.uuidString, "target": target.uuidString, "at": at.timeIntervalSince1970]
              i["amount"] = amount
              i["category"] = category
              return i }()
        case let .expenseDelete(id, target, at):
            ["v": 1, "kind": "expenseDelete", "id": id.uuidString, "target": target.uuidString, "at": at.timeIntervalSince1970]
        }
    }

    init?(userInfo i: [String: Any]) {
        guard (i["v"] as? Int ?? 1) == 1, let kind = i["kind"] as? String, let s = i["id"] as? String, let id = UUID(uuidString: s),
              let t = i["at"] as? TimeInterval else { return nil }
        let at = Date(timeIntervalSince1970: t)
        switch kind {
        case "log": self = .log(id: id, at: at)
        case "expense":
            guard let c = i["category"] as? String, let a = i["amount"] as? Int else { return nil }
            self = .expense(id: id, category: c, amountMinor: a, at: at)
        case "taskDone":
            guard let ts = i["task"] as? String, let task = UUID(uuidString: ts) else { return nil }
            self = .taskDone(id: id, taskID: task, odometerKm: i["km"] as? Int, at: at)
        case "snooze":
            guard let ts = i["task"] as? String, let task = UUID(uuidString: ts), let d = i["days"] as? Int else { return nil }
            self = .snooze(id: id, taskID: task, days: d, at: at)
        case "odometer":
            guard let km = i["km"] as? Int else { return nil }
            self = .odometer(id: id, km: km, at: at)
        case "expenseEdit":
            guard let ts = i["target"] as? String, let target = UUID(uuidString: ts) else { return nil }
            self = .expenseEdit(id: id, target: target, amountMinor: i["amount"] as? Int, category: i["category"] as? String, at: at)
        case "expenseDelete":
            guard let ts = i["target"] as? String, let target = UUID(uuidString: ts) else { return nil }
            self = .expenseDelete(id: id, target: target, at: at)
        default: return nil
        }
    }

    var id: UUID {
        switch self {
        case let .log(id, _), let .expense(id, _, _, _), let .taskDone(id, _, _, _), let .snooze(id, _, _, _), let .odometer(id, _, _),
             let .expenseEdit(id, _, _, _, _), let .expenseDelete(id, _, _): id
        }
    }
}

/// The phone-to-watch application context: the widget snapshot (no money), the ledger and the rides.
enum WatchContext {
    static let snapshotKey = "snapshot"
    /// Money and rides ride in their own keys, never in the snapshot (WATCH-DESIGN §0.4).
    static let ledgerKey = "ledger"
    static let ridesKey = "rides"
}

/// Snooze lengths the watch may ask for. The phone's own button is 7 days.
enum WatchSnooze { static let days = 7 }

/// Odometer entry on the watch: the crown moves it up from the current reading, never below it.
enum WatchOdometer {
    static let maxKm = 9_999_999
    static let steps = [1, 10, 100]
    static func nextStep(after step: Int) -> Int { steps[((steps.firstIndex(of: step) ?? -1) + 1) % steps.count] }

    /// Moves `km` by `detents` clicks of `step`, held between `floor` (the current reading) and the cap.
    /// `hitLimit` is true when cut short, so the watch can play the limit haptic.
    static func adjust(_ km: Int, by detents: Int, step: Int, floor: Int) -> (value: Int, hitLimit: Bool) {
        let want = km + detents * step
        let value = max(floor, min(want, maxKm))
        return (value, value != want)
    }
}

/// Amount entry on the watch: presets, the crown's range and the categories. Money is `Int` paise (invariant 2).
enum WatchAmount {
    static let presets = [100, 200, 500, 1000]
    /// The phone's ExpenseSheet cap: seven whole digits.
    static let maxRupees = 9_999_999
    /// Same raw values as the phone's `ExpenseCategory`, in its order.
    static let categories = ["fuel", "food", "parts", "parking", "other"]

    static func paise(rupees: Int) -> Int { max(0, min(rupees, maxRupees)) * 100 }

    /// The step the crown moves the amount by, in rupees. Tapping the dial cycles it.
    static let steps = [1, 10, 100, 1000]
    static func nextStep(after step: Int) -> Int {
        steps[((steps.firstIndex(of: step) ?? -1) + 1) % steps.count]
    }

    /// Moves `rupees` by `detents` crown clicks of `step` each, held between 1 and the cap.
    /// `hitLimit` is true when the move was cut short, so the watch can play the limit haptic.
    /// The crown itself has only a hundred clicks; a ten-million-click crown killed the app on load.
    static func adjust(_ rupees: Int, by detents: Int, step: Int) -> (value: Int, hitLimit: Bool) {
        let want = rupees + detents * step
        let value = max(1, min(want, maxRupees))
        return (value, value != want)
    }
}
