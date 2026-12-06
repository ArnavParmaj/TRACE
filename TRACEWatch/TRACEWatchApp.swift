import SwiftUI

/// Plain placeholder styling on the real tokens: restyle once the mockup direction is picked.
@main
struct TRACEWatchApp: App {
    init() { WatchLink.shared.start() }
    var body: some Scene { WindowGroup { HomeView() } }
}

enum Route: Hashable {
    case glance, outbox
}

struct HomeView: View {
    private let link = WatchLink.shared
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 8) {
                    NavigationLink(value: Route.glance) { DueTile(snapshot: link.snapshot) }
                        .buttonStyle(PressStyle())
                    Button { link.log() } label: { Tile("LOG", fill: .accent, ink: .ground) }
                        .buttonStyle(PressStyle(haptic: false))
                    Tile("ADD EXPENSE", fill: .surfaceLine, ink: .inkFaint)   // S1.4
                    status
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .glance: GlanceView(snapshot: link.snapshot)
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
    let text: String, fill: Color, ink: Color
    init(_ text: String, fill: Color, ink: Color) { self.text = text; self.fill = fill; self.ink = ink }
    var body: some View {
        Text(text).font(.headline).foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 52)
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

struct OutboxView: View {
    private let link = WatchLink.shared
    var body: some View {
        List {
            ForEach(link.outbox.entries.filter { $0.state != .saved }) { e in
                VStack(alignment: .leading) {
                    Text("LOG").font(.headline)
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
