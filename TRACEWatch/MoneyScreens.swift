import SwiftUI

/// The week's spend and the last 30 expenses, inside the app only (never on a face, decision 103).
struct MoneyListView: View {
    private let link = WatchLink.shared
    /// Read once when the list opens; the refusals are cleared at the same moment, so they show this once.
    @State private var changed = false
    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if changed {
                    Text("CHANGED ON PHONE").font(.oswald(15, .semibold)).tracking(1).foregroundStyle(Color.accent)
                        .padding(.top, 2)
                        .accessibilityLabel("An edit was not saved: the expense was changed on the phone")
                }
                if let l = link.ledgerDisplay {
                    VStack(spacing: 0) {
                        Text(Money.format(l.weekMinor)).font(.oswald(30, .bold)).monospacedDigit().foregroundStyle(Color.ink)
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Text("THIS WEEK").caption()
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    if l.entries.isEmpty { Text("NO EXPENSES YET").caption().padding(.top, 12) }
                    ForEach(l.entries) { e in
                        let waiting = link.outbox.waiting.contains { $0.id == e.id || $0.target == e.id }
                        NavigationLink(value: Route.expense(e.id)) {
                            RowCell(title: Money.format(e.amountMinor),
                                    detail: "\(e.category.uppercased()) · " + (waiting ? "WAITING" : e.at.rideDay))
                        }.buttonStyle(PressStyle())
                    }
                } else {
                    Text("OPEN TRACE ON PHONE").caption().multilineTextAlignment(.center).padding(.top, 20)
                }
            }.padding(.horizontal, 4)
        }
        .debugScrollAnchor()
        .navigationTitle("MONEY").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !link.outbox.changedOnPhone.isEmpty else { return }
            changed = true
            link.clearChangedOnPhone()
        }
    }
}

/// One expense: what, when, and EDIT AMOUNT, CATEGORY and a held DELETE. Nothing while a change is on its way.
struct ExpenseView: View {
    let id: UUID
    let sent: (OutboxEntry, String, String) -> Void
    private let link = WatchLink.shared
    @State private var fired = false

    var body: some View {
        let e = link.ledgerDisplay?.entries.first { $0.id == id }
        let pending = link.outbox.pending(expense: id)
        ScrollView {
            VStack(spacing: 6) {
                if let e {
                    Text(Money.format(e.amountMinor)).font(.oswald(34, .bold)).monospacedDigit().foregroundStyle(Color.ink)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text("\(e.category.uppercased()) · \(e.at.rideDay) · \(e.at.formatted(date: .omitted, time: .shortened))").caption()
                        .multilineTextAlignment(.center)
                    if let pending {   // already sent: nothing to press twice
                        Text(pending.kind == .expenseDelete ? "DELETE" : "EDIT").font(.oswald(22, .bold)).tracking(2).foregroundStyle(Color.ink).padding(.top, 8)
                        Text(status(pending, phoneNear: link.phoneNear)).caption().multilineTextAlignment(.center)
                    } else {
                        NavigationLink(value: Route.editAmount(id)) { Pill(text: "EDIT AMOUNT", size: 17) }.buttonStyle(PressStyle())
                        if e.fuel {
                            Text("FUEL FILL · CATEGORY ON PHONE").caption().multilineTextAlignment(.center)
                        } else {
                            NavigationLink(value: Route.editCategory(id)) { Pill(text: "CATEGORY", kind: .secondary, size: 17) }.buttonStyle(PressStyle())
                        }
                        HoldPill(text: "HOLD TO DELETE") {
                            guard !fired, link.outbox.pending(expense: id) == nil else { return }
                            fired = true
                            sent(link.deleteExpense(id), "DELETED", "\(Money.format(e.amountMinor)) · \(e.category.uppercased())")
                        }
                    }
                } else {
                    Text("NOT ON PHONE ANY MORE").caption().padding(.top, 20)
                }
            }.padding(.horizontal, 4)
        }
        .debugScrollAnchor()
        .navigationTitle("EXPENSE").navigationBarTitleDisplayMode(.inline)
    }
}

/// Press and hold until the pill fills; letting go early does nothing. A tap could delete by accident on a wrist.
/// Same look as the phone's HOLD TO STOP: amber fill, KEEP HOLDING, no red (red is for overdue only, invariant 9).
struct HoldPill: View {
    let text: String
    var seconds = 1.5
    let done: () -> Void
    @State private var holding = false

    var body: some View {
        Text(holding ? "KEEP HOLDING" : text).font(.oswald(16, .bold)).tracking(1.5).foregroundStyle(Color.ink)
            .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(Color.accent.opacity(0.35))
                        .frame(width: holding ? g.size.width : 0)
                        .animation(holding ? .linear(duration: seconds) : .easeOut(duration: 0.15), value: holding)
                }
            }
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.surfaceRule, lineWidth: 1))
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: seconds, maximumDistance: 30) {
                holding = false
                done()
            } onPressingChanged: { pressing in
                holding = pressing
                if pressing { Haptic.press() }
            }
            .accessibilityLabel("Delete expense")
            .accessibilityHint("Press and hold to delete")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { done() }
    }
}

/// The amount dial from adding, started at the expense's amount; SAVE sends only a changed amount.
struct EditAmountView: View {
    let id: UUID
    let sent: (OutboxEntry, String) -> Void
    @State private var draft: AmountDraft
    @State private var fired = false
    private let start: Int

    init(id: UUID, sent: @escaping (OutboxEntry, String) -> Void) {
        self.id = id
        self.sent = sent
        let original = WatchLink.shared.ledgerDisplay?.entries.first { $0.id == id }?.amountMinor ?? 0
        start = max(1, min(original / 100, WatchAmount.maxRupees))
        _draft = State(initialValue: AmountDraft(rupees: start))
    }

    var body: some View {
        let minor = WatchAmount.paise(rupees: draft.rupees)
        AmountDial(draft: draft) {
            Button {
                guard !fired, WatchLink.shared.outbox.pending(expense: id) == nil else { return }
                fired = true
                sent(WatchLink.shared.editExpense(id, amountMinor: minor), Money.format(minor))
            } label: { Pill(text: "SAVE", kind: draft.rupees == start ? .secondary : .primary, size: 18) }
                // Unchanged sends nothing: ₹410.50 shows as ₹410 on the dial and must not be saved as ₹410.
                .buttonStyle(PressStyle(haptic: false)).disabled(draft.rupees == start)
        }
    }
}

/// The five categories, the current one marked; a fuel fill never gets here (its litres need the category).
struct EditCategoryView: View {
    let id: UUID
    let sent: (OutboxEntry, String) -> Void
    @State private var fired = false
    var body: some View {
        let current = WatchLink.shared.ledgerDisplay?.entries.first { $0.id == id }?.category
        ScrollView {
            VStack(spacing: 6) {
                ForEach(WatchAmount.categories, id: \.self) { c in
                    Button {
                        guard !fired, c != current, WatchLink.shared.outbox.pending(expense: id) == nil else { return }
                        fired = true
                        sent(WatchLink.shared.editExpense(id, category: c), c.uppercased())
                    } label: { RowCell(title: c.uppercased(), value: c == current ? "✓" : nil, valueColor: .accent) }
                        .buttonStyle(PressStyle(haptic: false))
                        .accessibilityAddTraits(c == current ? .isSelected : [])
                }
            }.padding(.horizontal, 4)
        }
        .navigationTitle("CATEGORY").navigationBarTitleDisplayMode(.inline)
    }
}
