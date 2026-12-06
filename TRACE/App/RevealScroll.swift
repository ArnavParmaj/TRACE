import SwiftUI

/// Where a form should scroll so the field being edited stays in view.
/// `system` waits for the system keyboard to finish rising; an in-layout keypad is ready at once.
struct ScrollTarget: Hashable {
    let id: AnyHashable
    var system = false
    init(_ id: some Hashable, system: Bool = false) { self.id = AnyHashable(id); self.system = system }
}

private struct RevealKey: EnvironmentKey { static var defaultValue: @MainActor (ScrollTarget) -> Void { { _ in } } }
extension EnvironmentValues {
    /// Set by `RevealScroll`; a field calls it when it takes focus.
    var reveal: @MainActor (ScrollTarget) -> Void {
        get { self[RevealKey.self] }
        set { self[RevealKey.self] = newValue }
    }
}

/// Whether the system keyboard is up, and the field waiting for it to finish rising.
@MainActor private final class KeyboardWatch { var up = false; var pending: ScrollTarget? }

/// A form's ScrollView that brings the active field into view when the keypad or keyboard opens,
/// so the rider never scrolls up by hand. Rows tag themselves with `.id(...)`. `target` is for a screen
/// that drives its own keypad; fields using the system keyboard (`FieldBox`) call `\.reveal` instead.
struct RevealScroll<Content: View>: View {
    var target: ScrollTarget?
    @ViewBuilder let content: Content
    @State private var keyboard = KeyboardWatch()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: target) { _, new in if let new { reveal(proxy, new) } }
                .environment(\.reveal) { reveal(proxy, $0) }
                // Scrolling before the keyboard has finished rising lands in the old, taller viewport.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    keyboard.up = true
                    if let t = keyboard.pending { keyboard.pending = nil; scroll(proxy, t, after: 50) }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in keyboard.up = false }
        }
    }

    private func reveal(_ proxy: ScrollViewProxy, _ t: ScrollTarget) {
        guard t.system, !keyboard.up else { return scroll(proxy, t, after: 120) }
        keyboard.pending = t
        // shortcut: a hardware keyboard never posts keyboardDidShow, so fall back to a timer.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            if keyboard.pending == t { keyboard.pending = nil; scroll(proxy, t, after: 0) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, _ t: ScrollTarget, after ms: Int) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(ms))
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(t.id, anchor: .center) }
        }
    }
}
