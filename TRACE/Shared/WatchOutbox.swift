import Foundation

/// One thing the rider entered on the watch, kept until the phone says it is saved.
/// queued: handed to the system. sent: the phone has it. saved: the phone acked it. failed: needs RETRY.
struct OutboxEntry: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case log, expense, taskDone, snooze, odometer }
    enum State: String, Codable { case queued, sent, saved, failed, refused }

    let id: UUID
    let kind: Kind
    let at: Date
    var category: String?
    var amountMinor: Int?
    var taskID: UUID?
    var km: Int?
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
