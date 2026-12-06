import SwiftUI

/// Plain placeholder styling on the real tokens: restyle once the mockup direction is picked.
@main
struct TRACEWatchApp: App {
    init() { WatchLink.shared.start() }
    var body: some Scene { WindowGroup { HomeView() } }
}

enum Route: Hashable {
    case glance, amount, outbox
    case category(amountMinor: Int)
}

struct HomeView: View {
    private let link = WatchLink.shared
    @State private var path: [Route] = ProcessInfo.processInfo.arguments.contains("-openAmount") ? [.amount] : []   // debug only

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 8) {
                    NavigationLink(value: Route.glance) { DueTile(snapshot: link.snapshot) }
                        .buttonStyle(PressStyle())
                    Button { link.log() } label: { Tile("LOG", fill: .accent, ink: .ground) }
                        .buttonStyle(PressStyle(haptic: false))
                    NavigationLink(value: Route.amount) { Tile("ADD EXPENSE", fill: .surfaceRule, ink: .ink) }
                        .buttonStyle(PressStyle())
                    status
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .glance: GlanceView(snapshot: link.snapshot)
                case .amount: AmountView()
                case .category(let amount): CategoryView(amountMinor: amount) { path = [] }
                case .outbox: OutboxView()
                }
            }
        }
        .onOpenURL { _ in path = [] }   // the quick-LOG complication lands here, on the LOG button
        .background(Color.ground)
    }

    /// What happened to the last entry, then anything still waiting or failed.
    @ViewBuilder private var status: some View {
        let o = link.outbox
        if let last = o.entries.last {
            Text(describe(last)).font(.footnote).foregroundStyle(Color.inkDim)
        }
        if !o.failed.isEmpty {
            NavigationLink(value: Route.outbox) { Text("\(o.failed.count) FAILED · RETRY").foregroundStyle(Color.alarmInk) }
        } else if o.waiting.count > 1 {
            NavigationLink(value: Route.outbox) { Text("\(o.waiting.count) WAITING FOR PHONE").foregroundStyle(Color.inkDim) }
        }
    }

    private func describe(_ e: OutboxEntry) -> String {
        let what = e.kind == .log ? "LOG" : "EXPENSE"
        return switch e.state {
        case .queued: "\(what) QUEUED"
        case .sent: "\(what) SENT TO PHONE"
        case .saved: "\(what) SAVED"
        case .failed: "\(what) FAILED"
        }
    }
}

struct Tile: View {
    let text: String, fill: Color, ink: Color, height: CGFloat
    init(_ text: String, fill: Color, ink: Color, height: CGFloat = 44) { self.text = text; self.fill = fill; self.ink = ink; self.height = height }
    var body: some View {
        Text(text).font(.headline).foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: .rect(cornerRadius: 26))
    }
}

/// Next thing due, in the words of the home-screen widget.
struct DueTile: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        let l = LockLines(snapshot.state(at: .now))
        VStack(alignment: .leading, spacing: 2) {
            Text(l.kicker).font(.caption2).foregroundStyle(Color.inkMuted)
            Text(l.title).font(.headline).foregroundStyle(l.kicker == "OVERDUE" ? Color.alarmInk : Color.ink).lineLimit(1)
            if !l.detail.isEmpty { Text(l.detail).font(.footnote).foregroundStyle(Color.inkDim) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GlanceView: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        let lines = snapshot.dueLines(at: .now)
        List {
            if lines.isEmpty { Text(snapshot.hasBike ? "ALL CLEAR" : "OPEN TRACE ON PHONE").foregroundStyle(Color.inkDim) }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                VStack(alignment: .leading) {
                    Text(l.label).font(.headline).foregroundStyle(l.urgency == .overdue ? Color.alarmInk : Color.ink)
                    Text(l.amount == 0 ? "TODAY" : "\(l.amount) \(l.unit) \(l.urgency == .overdue ? "OVER" : "LEFT")")
                        .font(.footnote).foregroundStyle(Color.inkDim)
                }
            }
        }
        .navigationTitle("DUE")
    }
}

struct AmountView: View {
    @State private var steps = 0.0   // crown position; WatchAmount turns it into rupees
    private var rupees: Int { WatchAmount.rupees(steps: Int(steps)) }

    var body: some View {
        ScrollView {
          VStack(spacing: 6) {
            Text("₹\(rupees.formatted())").font(.title3.monospacedDigit()).foregroundStyle(Color.ink)
                .focusable().digitalCrownRotation($steps, from: 0, through: Double(WatchAmount.maxSteps), by: 1,
                                                  sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            LazyVGrid(columns: [GridItem(), GridItem()], spacing: 6) {
                ForEach(WatchAmount.presets, id: \.self) { p in
                    Button { steps = Double(WatchAmount.steps(forRupees: p)) } label: { Tile("₹\(p)", fill: .surfaceRule, ink: .ink, height: 38) }
                        .buttonStyle(PressStyle())
                }
            }
            NavigationLink(value: Route.category(amountMinor: WatchAmount.paise(rupees: rupees))) { Tile("NEXT", fill: .accent, ink: .ground, height: 38) }
                .buttonStyle(PressStyle()).disabled(rupees < 1)
          }
        }
        .onChange(of: steps) { old, new in
            if new >= Double(WatchAmount.maxSteps), old < new { Haptic.limitUp() }
            if new <= 0, old > new { Haptic.limitDown() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CategoryView: View {
    let amountMinor: Int
    let done: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(WatchAmount.categories, id: \.self) { c in
                    Button { WatchLink.shared.addExpense(amountMinor: amountMinor, category: c); done() } label: {
                        Tile(c.uppercased(), fill: .surfaceRule, ink: .ink)
                    }
                    .buttonStyle(PressStyle(haptic: false))
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("₹\((amountMinor / 100).formatted())")
    }
}

struct OutboxView: View {
    private let link = WatchLink.shared
    var body: some View {
        List {
            ForEach(link.outbox.entries.filter { $0.state != .saved }) { e in
                VStack(alignment: .leading) {
                    Text(e.kind == .log ? "LOG" : "₹\(((e.amountMinor ?? 0) / 100).formatted()) \((e.category ?? "").uppercased())").font(.headline)
                    Text(e.state.rawValue.uppercased()).font(.footnote).foregroundStyle(e.state == .failed ? Color.alarmInk : Color.inkDim)
                    if e.state == .failed {
                        Button("RETRY") { link.retry(e.id) }
                        Button("DISCARD") { Haptic.confirmDelete(); link.discard(e.id) }
                    }
                }
            }
        }
        .navigationTitle("OUTBOX")
    }
}
