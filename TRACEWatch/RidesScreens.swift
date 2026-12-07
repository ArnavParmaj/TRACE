import SwiftUI

/// The last 20 rides, newest first, as the phone's Rides tab lists them.
struct RidesListView: View {
    private let link = WatchLink.shared
    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if let rides = link.rides {
                    if rides.items.isEmpty { Text("NO RIDES YET").caption().padding(.top, 20) }
                    ForEach(rides.items) { r in
                        NavigationLink(value: Route.ride(r.id)) {
                            RowCell(title: r.name.uppercased(), detail: "\(r.startedAt.rideDay) · \(WatchRides.km(r.distanceM)) KM", titleLines: 2)
                        }.buttonStyle(PressStyle())
                    }
                } else {
                    Text("OPEN TRACE ON PHONE").caption().multilineTextAlignment(.center).padding(.top, 20)
                }
            }.padding(.horizontal, 4)
        }
        .navigationTitle("RIDES").navigationBarTitleDisplayMode(.inline)
    }
}

extension Date {
    /// "SAT 18 OCT": the phone's date, without the comma the locale puts in, which the wrist has no room for.
    var rideDay: String { "\(formatted(.dateTime.weekday(.abbreviated))) \(formatted(.dateTime.day())) \(formatted(.dateTime.month(.abbreviated)))".uppercased() }
}

/// One ride: its numbers from the list, its route and height from the phone (or the last 10 cached).
struct RideDetailView: View {
    let id: UUID
    private let link = WatchLink.shared
    @State private var load: Load
    @State private var attempt = 0

    enum Load: Equatable { case loading, ready(WatchRideDetail), phoneNeeded, none }

    init(id: UUID) {
        self.id = id
        _load = State(initialValue: WatchLink.shared.cachedDetail(id).map(Load.ready) ?? .loading)
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: 6) {
                if let r = link.rides?.items.first(where: { $0.id == id }) {
                    Text(r.name.uppercased()).font(.oswald(20, .bold)).tracking(1).foregroundStyle(Color.ink)
                        .lineLimit(3).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                    Text("\(r.startedAt.rideDay) · \(r.startedAt.formatted(date: .omitted, time: .shortened))").caption()
                    LazyVGrid(columns: [GridItem(spacing: 6), GridItem()], spacing: 6) {
                        StatTile(value: WatchRides.km(r.distanceM), unit: "KM")
                        StatTile(value: WatchRides.clock(r.movingS), unit: "MOVING")
                        StatTile(value: WatchRides.clock(r.elapsedS), unit: "ELAPSED")
                        StatTile(value: "+\(r.climbM)", unit: "M CLIMB")
                        StatTile(value: String(format: "%.0f", r.avgKph), unit: "AVG KM/H")
                        StatTile(value: String(format: "%.0f", r.maxKph), unit: "MAX KM/H")
                    }
                    route.id("route")
                } else {
                    Text("NOT ON PHONE ANY MORE").caption().padding(.top, 20)
                }
            }.padding(.horizontal, 4)
        }
        .onAppear {   // debug only
            let a = ProcessInfo.processInfo.arguments
            if a.contains("-scrollRoute") { proxy.scrollTo("route", anchor: a.contains("-scrollBottom") ? .bottom : .top) }
        }
        }
        .navigationTitle("RIDE").navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard !{ if case .ready = load { true } else { false } }() else { return }
            load = .loading
            switch await link.detail(of: id) {
            case .ready(let d): load = .ready(d)
            case .phoneNeeded: load = .phoneNeeded
            case .none: load = .none
            }
        }
    }

    private var route: some View {
        VStack(spacing: 6) { routeContent }
    }

    @ViewBuilder private var routeContent: some View {
        switch load {
        case .ready(let d):
            RouteCard(poly: d.poly)
            ElevationCard(elev: d.elev)
        case .loading:
            Text("LOADING ROUTE").caption().frame(maxWidth: .infinity, minHeight: 60)
        case .phoneNeeded:
            Text("PHONE NEEDED").font(.oswald(18, .semibold)).tracking(1).foregroundStyle(Color.ink).padding(.top, 6)
            Text("ROUTE IS ON THE PHONE").caption()
            Button { attempt += 1 } label: { Pill(text: "TRY AGAIN", kind: .secondary, size: 16) }.buttonStyle(PressStyle())
        case .none:
            Text("NO ROUTE ON PHONE").caption().frame(maxWidth: .infinity, minHeight: 60)
        }
    }
}

/// A figure over its unit, in a rounded tile.
struct StatTile: View {
    let value: String
    let unit: String
    var body: some View {
        VStack(spacing: 0) {
            Text(value).font(.oswald(24, .bold)).monospacedDigit().foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.5)
            Text(unit).font(.condensed(10)).tracking(1).foregroundStyle(Color.inkMuted).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 60)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.surfaceRule, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(unit)")
    }
}

/// The route as a line on black: offline-safe, no map tiles. Start is a ring, end a square, as on the phone.
struct RouteCard: View {
    let poly: [Double]
    var body: some View {
        Canvas { ctx, size in
            let pts = Self.fit(poly, in: size, inset: 16)
            guard let first = pts.first, let last = pts.last else { return }
            var line = Path()
            line.addLines(pts)
            ctx.stroke(line, with: .color(.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            ctx.stroke(Path(ellipseIn: CGRect(x: first.x - 5, y: first.y - 5, width: 10, height: 10)), with: .color(.ink), lineWidth: 2)
            ctx.fill(Path(CGRect(x: last.x - 4.5, y: last.y - 4.5, width: 9, height: 9)), with: .color(.ink))
        }
        .frame(height: 150)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.ground))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.surfaceRule, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route")
    }

    /// Latitude, longitude pairs scaled to fit `size`, north up, the shape kept (longitude shrunk by the latitude).
    static func fit(_ poly: [Double], in size: CGSize, inset: CGFloat) -> [CGPoint] {
        let n = poly.count / 2
        guard n > 0 else { return [] }
        let lats = (0..<n).map { poly[$0 * 2] }, lons = (0..<n).map { poly[$0 * 2 + 1] }
        let k = cos((lats.min()! + lats.max()!) / 2 * .pi / 180)
        let w = (lons.max()! - lons.min()!) * k, h = lats.max()! - lats.min()!
        let box = CGSize(width: max(size.width - 2 * inset, 1), height: max(size.height - 2 * inset, 1))
        // A route with no extent (every fix in one spot) is a dot in the middle, not a divide by zero.
        let scale = max(w, h) > 0 ? min(box.width / max(w, 1e-12), box.height / max(h, 1e-12)) : 0
        let ox = (size.width - w * scale) / 2, oy = (size.height - h * scale) / 2
        return (0..<n).map { i in
            CGPoint(x: ox + (lons[i] - lons.min()!) * k * scale, y: oy + (lats.max()! - lats[i]) * scale)
        }
    }
}

/// Height against distance, a line with a faint fill, and the lowest and highest point in words.
struct ElevationCard: View {
    let elev: [Double]
    var body: some View {
        let ys = stride(from: 1, to: elev.count, by: 2).map { elev[$0] }
        if ys.count >= 2, let lo = ys.min(), let hi = ys.max() {
            VStack(spacing: 4) {
                Canvas { ctx, size in
                    let span = max(hi - lo, 1)
                    let pts = ys.enumerated().map { i, y in
                        CGPoint(x: 8 + CGFloat(i) / CGFloat(ys.count - 1) * (size.width - 16), y: 6 + (1 - CGFloat((y - lo) / span)) * (size.height - 12))
                    }
                    var area = Path()
                    area.move(to: CGPoint(x: pts[0].x, y: size.height))
                    for p in pts { area.addLine(to: p) }   // addLines would start a new subpath at the first point
                    area.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: size.height))
                    ctx.fill(area, with: .color(Color.accent.opacity(0.18)))
                    var line = Path()
                    line.addLines(pts)
                    ctx.stroke(line, with: .color(.accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
                .frame(height: 64)
                Text("HEIGHT \(Int(lo))–\(Int(hi)) M").caption()
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.surfaceRule, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Height from \(Int(lo)) to \(Int(hi)) metres")
        }
    }
}
