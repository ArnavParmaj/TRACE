import Foundation

/// What the phone sends the watch about money and rides. Each travels in its own application-context
/// key and never inside `WidgetSnapshot`: a watch face is seen by bystanders, the ledger is not for them
/// (WATCH-DESIGN §0.4, decision 103). Plain values, so the same file builds on both sides.

/// The last 30 expenses and the week's total, shown inside the watch app only.
struct WatchLedger: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var at: Date
        var category: String
        var amountMinor: Int
        /// Fuel with litres on the phone: the watch may change its amount but not its category (that would drop the litres).
        var fuel: Bool
        /// When the phone last changed it. A watch edit older than this is refused (WATCH-DESIGN §6).
        var updatedAt: Date
    }
    static let maxEntries = 30

    var entries: [Entry] = []
    /// This ISO week's spend, from every expense, not only the 30 listed.
    var weekMinor = 0
}

/// The last 20 finished rides, as the Rides tab lists them.
struct WatchRides: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        /// The phone's own `displayName`: the rider's title, else the places, else the date.
        var name: String
        var startedAt: Date
        var endedAt: Date
        var distanceM: Int
        var movingS: Int
        var elapsedS: Int
        var climbM: Int
        var avgKph: Double
        var maxKph: Double
    }
    static let maxItems = 20

    var items: [Item] = []

    /// The phone's `StatCell.clock`, so a time reads the same on both.
    static func clock(_ seconds: Int) -> String {
        seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    static func km(_ distanceM: Int) -> String { String(format: "%.1f", Double(distanceM) / 1000) }
}

/// One ride's route and height, thinned for the wrist. Sent on request over `sendMessage`.
struct WatchRideDetail: Codable, Equatable, Sendable {
    var id: UUID
    /// Latitude, longitude, latitude, longitude ... at most `maxPoints` pairs, start and end kept.
    var poly: [Double]
    /// Kilometre, metres, kilometre, metres ... at most `maxHeights` pairs.
    var elev: [Double]

    static let maxPoints = 200
    static let maxHeights = 60
    static let toleranceM = 10.0

    static let requestKind = "rideDetail"
}

enum RouteThin {
    /// Douglas-Peucker at `toleranceM`, widened until at most `maxPoints` remain. The first and last point always stay.
    static func simplify(_ pts: [(lat: Double, lon: Double)], maxPoints: Int = WatchRideDetail.maxPoints,
                         toleranceM: Double = WatchRideDetail.toleranceM) -> [(lat: Double, lon: Double)] {
        guard pts.count > 2 else { return pts }
        // Flat metres around the route's own centre: exact enough for a wrist-sized line.
        let lat0 = pts.reduce(0) { $0 + $1.lat } / Double(pts.count)
        let kx = 111_320 * cos(lat0 * .pi / 180), ky = 110_540.0
        let xy = pts.map { (x: $0.lon * kx, y: $0.lat * ky) }
        var tol = toleranceM
        while true {
            let keep = keepMask(xy, tolerance: tol)
            let kept = pts.indices.filter { keep[$0] }
            if kept.count <= maxPoints { return kept.map { pts[$0] } }
            tol *= 1.5
        }
    }

    private static func keepMask(_ p: [(x: Double, y: Double)], tolerance: Double) -> [Bool] {
        var keep = [Bool](repeating: false, count: p.count)
        keep[0] = true; keep[p.count - 1] = true
        var stack = [(0, p.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b - a > 1 else { continue }
            var far = -1, farD = tolerance
            for i in (a + 1)..<b {
                let d = distance(p[i], p[a], p[b])
                if d > farD { far = i; farD = d }
            }
            if far >= 0 { keep[far] = true; stack.append((a, far)); stack.append((far, b)) }
        }
        return keep
    }

    private static func distance(_ q: (x: Double, y: Double), _ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(q.x - a.x, q.y - a.y) }
        let t = max(0, min(1, ((q.x - a.x) * dx + (q.y - a.y) * dy) / len2))
        return hypot(q.x - (a.x + t * dx), q.y - (a.y + t * dy))
    }

    /// At most `maxCount` evenly spaced items, the last one always kept.
    static func sample<T>(_ items: [T], maxCount: Int) -> [T] {
        guard items.count > maxCount, maxCount >= 2 else { return items }
        return (0..<maxCount).map { items[$0 * (items.count - 1) / (maxCount - 1)] }
    }
}
