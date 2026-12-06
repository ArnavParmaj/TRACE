import Foundation

/// What the watch sends the phone. Plist types only, so `transferUserInfo` can queue it
/// while the phone is out of reach. `id` makes a retried transfer harmless.
enum WatchMessage: Equatable, Sendable {
    case log(id: UUID, at: Date)
    case expense(id: UUID, category: String, amountMinor: Int, at: Date)

    var userInfo: [String: Any] {
        switch self {
        case let .log(id, at):
            ["v": 1, "kind": "log", "id": id.uuidString, "at": at.timeIntervalSince1970]
        case let .expense(id, category, amountMinor, at):
            ["v": 1, "kind": "expense", "id": id.uuidString, "category": category, "amount": amountMinor, "at": at.timeIntervalSince1970]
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
        default: return nil
        }
    }

    var id: UUID {
        switch self { case let .log(id, _), let .expense(id, _, _, _): id }
    }
}

/// The phone-to-watch application context: the widget snapshot, which holds no money.
enum WatchContext {
    static let snapshotKey = "snapshot"
}

/// Amount entry on the watch: presets, the crown's range and the categories. Money is `Int` paise (invariant 2).
enum WatchAmount {
    static let presets = [100, 200, 500, 1000]
    /// The phone's ExpenseSheet cap: seven whole digits.
    static let maxRupees = 9_999_999
    /// Same raw values as the phone's `ExpenseCategory`, in its order.
    static let categories = ["fuel", "food", "parts", "parking", "other"]

    static func paise(rupees: Int) -> Int { max(0, min(rupees, maxRupees)) * 100 }

    /// The crown turns in steps, not rupees: 1 rupee a step up to 1,000, then 10, 100, 1,000 and 10,000 a step.
    /// A crown with ten million 1-rupee detents killed the watch app on load, so the range is a few thousand.
    static func rupees(steps: Int) -> Int {
        var r = 0, s = max(0, steps), step = 1, span = 1000
        while s > span { r += span * step; s -= span; step *= 10; span = 900 }
        return min(r + s * step, maxRupees)
    }

    /// The first crown position that shows at least `rupees` (a preset puts the crown there).
    static func steps(forRupees rupees: Int) -> Int {
        var s = 0, step = 1, span = 1000, rem = min(max(0, rupees), maxRupees)
        while rem > span * step { rem -= span * step; s += span; step *= 10; span = 900 }
        return s + (rem + step - 1) / step
    }

    static var maxSteps: Int { steps(forRupees: maxRupees) }
}
