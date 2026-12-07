import Foundation

/// One thing the rider entered on the watch, kept until the phone says it is saved.
/// queued: handed to the system. sent: the phone has it. saved: the phone acked it. failed: needs RETRY.
struct OutboxEntry: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case log, expense, taskDone, snooze, odometer, expenseEdit, expenseDelete }
    enum State: String, Codable { case queued, sent, saved, failed, refused }

    let id: UUID
    let kind: Kind
    let at: Date
    var category: String?
    var amountMinor: Int?
    var taskID: UUID?
    var km: Int?
    /// The expense an edit or delete is for.
    var target: UUID?
    var label: String?   // what the rider sees in the outbox: the task's name
    var state = State.queued
    var queuedAt = Date.now

    var message: WatchMessage {
        switch kind {
        case .log: .log(id: id, at: at)
        case .expense: .expense(id: id, category: category ?? "other", amountMinor: amountMinor ?? 0, at: at)
        case .taskDone: .taskDone(id: id, taskID: taskID ?? id, odometerKm: nil, at: at)
        case .snooze: .snooze(id: id, taskID: taskID ?? id, days: WatchSnooze.days, at: at)
        case .odometer: .odometer(id: id, km: km ?? 0, at: at)
        case .expenseEdit: .expenseEdit(id: id, target: target ?? id, amountMinor: amountMinor, category: category, at: at)
        case .expenseDelete: .expenseDelete(id: id, target: target ?? id, at: at)
        }
    }
}

/// Persisted, so a relaunch keeps what is still waiting (WATCH-DESIGN §2).
struct Outbox {
    private static let key = "outbox"
    static let failAfter: TimeInterval = 24 * 3600
    static let keepSaved = 5

    var entries: [OutboxEntry]

    static func load() -> Outbox {
        Outbox(entries: UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([OutboxEntry].self, from: $0) } ?? [])
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }

    /// Entries not yet saved by the phone.
    var waiting: [OutboxEntry] { entries.filter { $0.state == .queued || $0.state == .sent } }
    var failed: [OutboxEntry] { entries.filter { $0.state == .failed } }
    var refused: [OutboxEntry] { entries.filter { $0.state == .refused } }

    /// A done or snooze for this task that is still on its way or stuck, so the watch offers nothing twice.
    func pending(for task: UUID) -> OutboxEntry? {
        entries.first { $0.taskID == task && ($0.state == .queued || $0.state == .sent || $0.state == .failed) }
    }

    /// An add, edit or delete of this expense still on its way or stuck, so the watch offers nothing twice.
    func pending(expense id: UUID) -> OutboxEntry? {
        entries.first { e in
            e.target == id && (e.kind == .expenseEdit || e.kind == .expenseDelete) && (e.state == .queued || e.state == .sent || e.state == .failed)
        }
    }

    /// Edits the phone refused because it changed the expense first: shown once as CHANGED ON PHONE.
    var changedOnPhone: [OutboxEntry] { entries.filter { $0.kind == .expenseEdit && $0.state == .refused } }

    mutating func set(_ id: UUID, _ state: OutboxEntry.State) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].state != .saved, entries[i].state != .refused else { return }
        entries[i].state = state
    }

    /// Marks acked entries saved, fails any that waited too long, drops all but the last few saved.
    /// `rejected` is checked first: the phone acks a refusal too, so it is in both lists.
    mutating func reconcile(acked: Set<UUID>, rejected: Set<UUID> = [], now: Date = .now) {
        for i in entries.indices {
            if rejected.contains(entries[i].id) { entries[i].state = .refused }
            else if acked.contains(entries[i].id) { entries[i].state = .saved }
            else if entries[i].state != .saved, entries[i].state != .refused, now.timeIntervalSince(entries[i].queuedAt) > Self.failAfter { entries[i].state = .failed }
        }
        let saved = entries.filter { $0.state == .saved || $0.state == .refused }
        if saved.count > Self.keepSaved {
            let drop = Set(saved.dropLast(Self.keepSaved).map(\.id))
            entries.removeAll { drop.contains($0.id) }
        }
    }

    /// The ledger with adds, edits and deletes still on their way already applied, as `applying(to:)` does for tasks.
    /// The week total moves with them. Once the phone saves an entry, its own ledger carries the change.
    func applying(to ledger: WatchLedger?, now: Date = .now) -> WatchLedger? {
        let mine = waiting.filter { $0.kind == .expense || $0.kind == .expenseEdit || $0.kind == .expenseDelete }
        guard !mine.isEmpty else { return ledger }
        var l = ledger ?? WatchLedger()
        let week = Calendar(identifier: .iso8601).dateInterval(of: .weekOfYear, for: now)
        func inWeek(_ d: Date) -> Bool { week?.contains(d) ?? false }
        for e in mine.sorted(by: { $0.at < $1.at }) {
            switch e.kind {
            case .expense where !l.entries.contains { $0.id == e.id }:
                let entry = WatchLedger.Entry(id: e.id, at: e.at, category: e.category ?? "other", amountMinor: e.amountMinor ?? 0, fuel: false, updatedAt: e.at)
                l.entries.insert(entry, at: l.entries.firstIndex { $0.at < entry.at } ?? l.entries.endIndex)
                if inWeek(e.at) { l.weekMinor += entry.amountMinor }
            case .expenseEdit:
                guard let i = l.entries.firstIndex(where: { $0.id == e.target }) else { continue }
                if let a = e.amountMinor {
                    if inWeek(l.entries[i].at) { l.weekMinor += a - l.entries[i].amountMinor }
                    l.entries[i].amountMinor = a
                }
                if let c = e.category, !l.entries[i].fuel { l.entries[i].category = c }
            case .expenseDelete:
                guard let i = l.entries.firstIndex(where: { $0.id == e.target }) else { continue }
                if inWeek(l.entries[i].at) { l.weekMinor -= l.entries[i].amountMinor }
                l.entries.remove(at: i)
            default: break
            }
        }
        return l
    }

    /// The snapshot with entries still on their way to the phone already applied, so the ring and the list
    /// change the moment the rider confirms. Once the phone saves one, its own snapshot carries the change.
    func applying(to snapshot: WidgetSnapshot, calendar: Calendar = .current) -> WidgetSnapshot {
        var s = snapshot
        for e in waiting where e.kind == .odometer {
            if let km = e.km { s.odometerKm = max(s.odometerKm, km) }
        }
        for e in waiting {
            guard let id = e.taskID, let i = s.tasks.firstIndex(where: { $0.id == id }) else { continue }
            switch e.kind {
            case .taskDone:
                s.tasks[i].lastDoneOdoKm = s.odometerKm
                s.tasks[i].lastDoneAt = e.at
                s.tasks[i].snoozedUntil = nil
            case .snooze:
                s.tasks[i].snoozedUntil = calendar.date(byAdding: .day, value: WatchSnooze.days, to: calendar.startOfDay(for: e.at))
            default: break
            }
        }
        return s
    }
}
