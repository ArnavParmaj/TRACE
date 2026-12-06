import SwiftUI

/// Placeholder UI: plumbing only. Restyle once a mockup direction is picked.
@main
struct TRACEWatchApp: App {
    init() { WatchLink.shared.start() }
    var body: some Scene { WindowGroup { RootView() } }
}

struct RootView: View {
    private let link = WatchLink.shared
    var body: some View {
        VStack(spacing: 8) {
            let line = link.snapshot.state(at: .now)
            Text(describe(line)).font(.footnote).multilineTextAlignment(.center)
            Button("LOG") { link.send(.log(id: UUID(), at: .now)) }
            if link.pending > 0 { Text("\(link.pending) waiting for phone").font(.caption2) }
        }
    }

    private func describe(_ s: WidgetState) -> String {
        switch s {
        case let .due(l): "\(l.label) \(l.amount) \(l.unit)"
        case let .drafts(n): "\(n) to complete"
        case let .empty(t): t
        default: "TRACE"
        }
    }
}
