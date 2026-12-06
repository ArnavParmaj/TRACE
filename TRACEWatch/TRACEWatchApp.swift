import SwiftUI

/// S1.0 placeholder: shows the next due line the phone pushes. LOG and expenses come in later stages.
@main
struct TRACEWatchApp: App {
    init() { WatchLink.shared.start() }
    var body: some Scene { WindowGroup { RootView() } }
}

struct RootView: View {
    private let link = WatchLink.shared
    var body: some View {
        let l = LockLines(link.snapshot.state(at: .now))
        VStack(spacing: 4) {
            Text(l.kicker).font(.caption2)
            Text(l.title).font(.headline).multilineTextAlignment(.center)
            if !l.detail.isEmpty { Text(l.detail).font(.footnote) }
        }
    }
}
