import Foundation
import SwiftData

/// Builds what the watch is sent about money and rides, and answers its ride-detail request.
/// Pure reads through the repositories, so every query stays owner-scoped (invariant 4).
@MainActor
enum WatchFeed {
    static func ledger(context: ModelContext, user: any CurrentUser, now: Date = .now) -> WatchLedger {
        let all = (try? Ledger(context: context, user: user).all()) ?? []
        let week = MoneyView.Period.week.span(offset: 0, now: now)
        return WatchLedger(
            entries: all.prefix(WatchLedger.maxEntries).map {
                .init(id: $0.id, at: $0.occurredAt, category: $0.category.rawValue, amountMinor: $0.amountMinor,
                      fuel: $0.litres != nil, updatedAt: $0.updatedAt)
            },
            weekMinor: all.filter { week.contains($0.occurredAt) }.reduce(0) { $0 + $1.amountMinor })
    }

    static func rides(context: ModelContext, user: any CurrentUser) -> WatchRides {
        let finished = (try? Repository<Ride>(context: context, user: user).finished()) ?? []
        return WatchRides(items: finished.prefix(WatchRides.maxItems).compactMap { r in
            guard let end = r.endedAt else { return nil }
            return .init(id: r.id, name: r.displayName, startedAt: r.startedAt, endedAt: end, distanceM: r.distanceM,
                         movingS: r.movingDurationS, elapsedS: r.elapsedDurationS, climbM: r.climbM,
                         avgKph: r.avgSpeedKph, maxKph: r.maxSpeedKph)
        })
    }

    /// The route and height of one ride, thinned. Nil when the ride is gone or has no usable fixes.
    nonisolated static func detail(container: ModelContainer, user: any CurrentUser, rideID: UUID) -> WatchRideDetail? {
        guard let a = try? Review.analysis(container: container, user: user, rideID: rideID) else { return nil }
        return detail(of: a, id: rideID)
    }

    /// The same line the phone's replay draws: every segment's points in order, the joints counted once.
    nonisolated static func detail(of a: RideAnalysis, id: UUID) -> WatchRideDetail? {
        var line: [(lat: Double, lon: Double)] = []
        for p in a.segments.flatMap(\.points) where line.last.map({ $0.lat != p.lat || $0.lon != p.lon }) ?? true {
            line.append((p.lat, p.lon))
        }
        guard line.count >= 2 else { return nil }
        let round5 = { (v: Double) in (v * 100_000).rounded() / 100_000 }
        let poly = RouteThin.simplify(line).flatMap { [round5($0.lat), round5($0.lon)] }
        let elev = RouteThin.sample(a.elevation, maxCount: WatchRideDetail.maxHeights)
            .flatMap { [($0.km * 100).rounded() / 100, $0.metres.rounded()] }
        return WatchRideDetail(id: id, poly: poly, elev: elev)
    }
}
