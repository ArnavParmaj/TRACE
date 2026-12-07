import SwiftUI

/// Where a form should scroll so the field being edited stays in view.
struct ScrollTarget: Hashable {
    let id: AnyHashable
    var anchor: UnitPoint = .center
    init(_ id: some Hashable, anchor: UnitPoint = .center) { self.id = AnyHashable(id); self.anchor = anchor }
}

private struct RevealKey: EnvironmentKey { static var defaultValue: @MainActor (ScrollTarget) -> Void { { _ in } } }
extension EnvironmentValues {
    /// Set by `RevealScroll`; a text field calls it when it takes focus.
    var reveal: @MainActor (ScrollTarget) -> Void {
        get { self[RevealKey.self] }
        set { self[RevealKey.self] = newValue }
    }
}

/// A form's ScrollView that keeps the active field in view while the keypad or keyboard opens,
/// so the rider never scrolls up by hand. Rows tag themselves with `.id(...)`. `target` is for a screen
/// that drives its own keypad; fields using the system keyboard (`FieldBox`) call `\.reveal` instead.
/// The keypad and keyboard shrink the viewport over several frames, so the scroll is repeated each time
/// the viewport height changes (not once on a timer, which lands mid-animation on a real phone).
struct RevealScroll<Content: View>: View {
    var target: ScrollTarget?
    @ViewBuilder let content: Content
    @State private var active: ScrollTarget?
    @State private var pending = false   // a scroll is waiting for the viewport to finish resizing

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: target) { _, new in set(proxy, new) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                    // One animated scroll, on the keyboard's own curve and length, once the viewport has its new size.
                    guard let active else { return }
                    pending = false
                    withAnimation(Self.curve) { proxy.scrollTo(active.id, anchor: active.anchor) }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                    if target == nil { active = nil }
                }
                .environment(\.reveal) { set(proxy, $0) }
                .onAppear { set(proxy, target) }
        }
    }

    private func set(_ proxy: ScrollViewProxy, _ t: ScrollTarget?) {
        let viewportSettled = active != nil   // keypad already open: switching fields resizes nothing
        active = t
        guard let t else { return }
        if viewportSettled {
            withAnimation(Self.curve) { proxy.scrollTo(t.id, anchor: t.anchor) }
            return
        }
        // Opening: the viewport is about to shrink, so wait for it (one move, not two); fall back if it never does.
        pending = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if pending, active == t { pending = false; withAnimation(Self.curve) { proxy.scrollTo(t.id, anchor: t.anchor) } }
        }
    }

    /// The system keyboard's feel: ease-out over 0.25 s.
    static var curve: Animation { .easeOut(duration: 0.25) }
}

/// Whether the system keyboard is up. A bar that appears after the keyboard (the keypad closing) still reads it right.
@MainActor @Observable private final class KeyboardState {
    static let shared = KeyboardState()
    var up = false
    private init() {
        let c = NotificationCenter.default
        c.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { self.up = true } }
        c.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { self.up = false } }
    }
}

/// A bottom bar that steps aside while the system keyboard is up, so a short form keeps room for the field.
private struct HiddenWhileKeyboardUp: ViewModifier {
    private let keyboard = KeyboardState.shared

    func body(content: Content) -> some View {
        let up = keyboard.up
        content
            .frame(height: up ? 0 : nil).opacity(up ? 0 : 1).clipped().accessibilityHidden(up)
            .animation(.easeOut(duration: 0.25), value: up)
    }
}

extension View {
    func hiddenWhileKeyboardUp() -> some View { modifier(HiddenWhileKeyboardUp()) }
}
