import Foundation

/// The lock-screen and watch-face text of the TRACE widget (decision 99): the same state ladder as the home
/// screen, in three short lines. State is told in words, never by colour alone. No money here, ever.
struct LockLines: Equatable {
    var kicker: String
    var title: String
    var detail: String
    /// The circular shape: one big figure and its unit.
    var big: String
    var unit: String

    init(_ state: WidgetState) {
        func km(_ v: Double) -> String { v < 10 ? String(format: "%.1f", v) : String(Int(v.rounded())) }
        switch state {
        case .riding(let live): self.init("REC", live.pausedS == nil ? "RIDING" : "PAUSED", "", "REC", "")
        case .due(let line):
            let when = line.amount == 0 ? "TODAY" : "\(line.amount.formatted()) \(line.unit) \(line.urgency == .overdue ? "OVER" : "LEFT")"
            self.init(line.urgency == .overdue ? "OVERDUE" : line.urgency == .soon ? "DUE SOON" : "NEXT DUE", line.label, when,
                      line.amount == 0 ? "TODAY" : line.amount.formatted(), line.amount == 0 ? "" : line.unit)
        case .drafts(let n): self.init("TO COMPLETE", "\(n) \(n == 1 ? "LOG" : "LOGS")", "", "\(n)", n == 1 ? "LOG" : "LOGS")
        case .recap(let r): self.init("RIDE DONE", "\(km(r.km)) KM", "\(r.minutes) MIN · TOP \(r.topKph)", km(r.km), "KM")
        case .best(let b): self.init("NEW BEST", b.title, "\(b.value) \(b.unit)", "PB", "")
        case .parked(let days, _): self.init("PARKED", "\(days) \(days == 1 ? "DAY" : "DAYS")", "", "\(days)", days == 1 ? "DAY" : "DAYS")
        case .empty(let text): self.init("TRACE", text, "", "TRACE", "")
        }
    }

    private init(_ kicker: String, _ title: String, _ detail: String, _ big: String, _ unit: String) {
        self.kicker = kicker; self.title = title; self.detail = detail; self.big = big; self.unit = unit
    }
}
