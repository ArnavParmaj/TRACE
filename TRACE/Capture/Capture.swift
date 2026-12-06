import Foundation
import SwiftData

extension Notification.Name {
    /// Posted after a draft is logged, so an open Today screen reloads its queue.
    static let draftCaptured = Notification.Name("draftCaptured")
}

/// The capture queue: one press writes a draft (invariant 7), the app later turns it
/// into an expense (S08) or discards it.
@MainActor
struct Capture {
    private let drafts: Repository<CaptureDraft>
    private let rides: Repository<Ride>
    private let expenses: Repository<Expense>

    init(context: ModelContext, user: any CurrentUser) {
        drafts = Repository(context: context, user: user)
        rides = Repository(context: context, user: user)
        expenses = Repository(context: context, user: user)
    }

    /// Never waits on anything: time, last known place, the ride that was open at `time`.
    /// `id` lets a queued log from the watch be saved once however often it arrives.
    @discardableResult
    func log(id: UUID? = nil, at time: Date = .now, lat: Double? = nil, lon: Double? = nil) throws -> CaptureDraft {
        let draft = CaptureDraft(capturedAt: time)
        if let id { draft.id = id }
        draft.lat = lat
        draft.lon = lon
        draft.rideID = try ride(at: time)?.id
        drafts.insert(draft)
        try drafts.save()
        NotificationCenter.default.post(name: .draftCaptured, object: nil)
        return draft
    }

    /// The ride `time` falls in: a closed ride's span (a log queued on the watch arrives after the ride)
    /// or the ride still open and started by then.
    private func ride(at time: Date) throws -> Ride? {
        if let closed = try rides.finished().first(where: { r in r.endedAt.map { r.startedAt <= time && time <= $0 } ?? false }) { return closed }
        return try rides.openRide().flatMap { $0.startedAt <= time ? $0 : nil }
    }

    /// Drafts waiting to be completed, newest first.
    func pending() throws -> [CaptureDraft] {
        try drafts.all(sortBy: [SortDescriptor(\.capturedAt, order: .reverse)])
    }

    /// Promotes the draft to an expense at the draft's capture time.
    @discardableResult
    func complete(_ draft: CaptureDraft, category: ExpenseCategory, amountMinor: Int,
                  litres: Double? = nil, isFullTank: Bool? = nil, odometerKm: Int? = nil,
                  note: String? = nil) throws -> Expense {
        let expense = Expense(amountMinor: amountMinor, category: category, occurredAt: draft.capturedAt)
        expense.rideID = draft.rideID
        expense.fill(category: category, amountMinor: amountMinor, litres: litres, isFullTank: isFullTank,
                     odometerKm: odometerKm, note: note)
        expenses.insert(expense)
        drafts.softDelete(draft)
        try expenses.save()
        return expense
    }

    func discard(_ draft: CaptureDraft) throws {
        drafts.softDelete(draft)
        try drafts.save()
    }

    /// UNDO after a discard: the draft is back in the queue.
    func restore(_ draft: CaptureDraft) throws {
        drafts.restore(draft)
        try drafts.save()
        NotificationCenter.default.post(name: .draftCaptured, object: nil)   // Today reloads its queue
    }

    /// Paise per litre, rounded to the nearest paisa. Nil without a positive litre count.
    nonisolated static func pricePerLitreMinor(amountMinor: Int, litres: Double?) -> Int? {
        guard let litres, litres > 0 else { return nil }
        return Int((Double(amountMinor) / litres).rounded())
    }
}
