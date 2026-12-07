import SwiftUI

@main
struct TRACEWatchApp: App {
    init() {
        Fonts.register()
        WatchLink.shared.start()
        if ProcessInfo.processInfo.arguments.contains("-sampleSnapshot") { WatchLink.shared.useSampleSnapshot() }   // debug only
    }
    var body: some Scene { WindowGroup { HomeView() } }
}

enum Route: Hashable {
    case glance, outbox, amount, presets
    case category(rupees: Int)
    case logged(UUID)
    case saved(UUID, line: String, title: String = "SAVED")
    case task(UUID)
    case markDone(UUID)
    case odometer, docs
    case rides, ride(UUID)
    case money, expense(UUID), editAmount(UUID), editCategory(UUID)
}

/// What the rider sees about an entry's journey: sent, queued, saved.
func status(_ e: OutboxEntry?, phoneNear: Bool) -> String {
    switch e?.state {
    case .queued: phoneNear ? "SENT TO PHONE" : "QUEUED · SENDS WHEN PHONE IS NEAR"
    case .sent: "SENT TO PHONE"
    case .saved: "SAVED ON PHONE"
    case .failed: "FAILED · RETRY IN OUTBOX"
    case .refused: "PHONE REFUSED IT"
    case nil: ""
    }
}

struct HomeView: View {
    private let link = WatchLink.shared
    @State private var path: [Route] = Self.debugPath()

    /// Debug only: `-openOdometer`, `-openDocs`, `-openOutbox`, `-openAmount`, `-openTask <label>`, `-openMarkDone <label>` (with `-sampleSnapshot`).
    private static func debugPath() -> [Route] {
        let a = ProcessInfo.processInfo.arguments
        if a.contains("-openAmount") { return [.amount] }
        if let i = a.firstIndex(of: "-openTask"), i + 1 < a.count { return [.glance, .task(WatchLink.sampleID(a[i + 1]))] }
        if let i = a.firstIndex(of: "-openMarkDone"), i + 1 < a.count { return [.glance, .task(WatchLink.sampleID(a[i + 1])), .markDone(WatchLink.sampleID(a[i + 1]))] }
        if a.contains("-openGlance") { return [.glance] }
        if a.contains("-openOdometer") { return [.glance, .odometer] }
        if a.contains("-openDocs") { return [.glance, .docs] }
        if a.contains("-openOutbox") { return [.outbox] }
        if a.contains("-openRides") { return [.rides] }
        if a.contains("-openMoney") { return [.money] }
        if let i = a.firstIndex(of: "-openExpense"), i + 1 < a.count { return [.money, .expense(WatchLink.sampleID("expense\(a[i + 1])"))] }
        if let i = a.firstIndex(of: "-openEditAmount"), i + 1 < a.count { let id = WatchLink.sampleID("expense\(a[i + 1])"); return [.money, .expense(id), .editAmount(id)] }
        if let i = a.firstIndex(of: "-openEditCategory"), i + 1 < a.count { let id = WatchLink.sampleID("expense\(a[i + 1])"); return [.money, .expense(id), .editCategory(id)] }
        if let i = a.firstIndex(of: "-openRide"), i + 1 < a.count { return [.rides, .ride(WatchLink.sampleID("ride\(a[i + 1])"))] }
        return []
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 6) {
                    NavigationLink(value: Route.glance) { DueRing(snapshot: link.display) }.buttonStyle(.plain)
                    HStack(spacing: 6) {
                        Button { path = [.logged(link.log().id)] } label: { Pill(text: "LOG") }
                            .buttonStyle(PressStyle(haptic: false))
                        NavigationLink(value: Route.amount) {
                            Text("₹").font(.oswald(26, .bold)).foregroundStyle(Color.ink).frame(width: 60, height: 60)
                                .overlay(Circle().stroke(Color.accent, lineWidth: 2))
                        }.buttonStyle(PressStyle()).accessibilityLabel("Add expense")
                    }
                    HStack(spacing: 6) {
                        NavigationLink(value: Route.rides) { Pill(text: "RIDES", kind: .secondary, size: 17) }.buttonStyle(PressStyle())
                        NavigationLink(value: Route.money) { Pill(text: "MONEY", kind: .secondary, size: 17) }.buttonStyle(PressStyle())
                    }
                    footer
                }
                .padding(.horizontal, 4)
            }
            .debugScrollAnchor()
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .glance: GlanceView(snapshot: link.display)
                case .odometer: OdometerView(snapshot: link.display) { entry, line in path = [.saved(entry.id, line: line)] }
                case .docs: DocsView(snapshot: link.display)
                case .rides: RidesListView()
                case .ride(let id): RideDetailView(id: id)
                case .money: MoneyListView()
                case .expense(let id): ExpenseView(id: id) { entry, title, line in path = [.saved(entry.id, line: line, title: title)] }
                case .editAmount(let id): EditAmountView(id: id) { entry, line in path = [.saved(entry.id, line: line, title: "EDITED")] }
                case .editCategory(let id): EditCategoryView(id: id) { entry, line in path = [.saved(entry.id, line: line, title: "EDITED")] }
                case .task(let id): TaskView(id: id, snapshot: link.display) { entry, title, line in path = [.saved(entry.id, line: line, title: title)] }
                case .markDone(let id): MarkDoneView(id: id, snapshot: link.display) { entry, line in path = [.saved(entry.id, line: line, title: "DONE")] }
                case .outbox: OutboxView()
                case .amount: AmountView()
                case .presets: PresetsView { AmountDraft.shared.rupees = $0; path.removeLast() }
                case .category(let rupees): CategoryView(rupees: rupees) { entry, line in path = [.saved(entry.id, line: line)] }
                case .logged(let id): ResultView(title: "LOGGED", line: nil, id: id, note: "FINISH IT IN THE APP LATER") { path = [] }
                case .saved(let id, let line, let title): ResultView(title: title, line: line, id: id, note: nil) { path = [] }
                }
            }
        }
        .onOpenURL { _ in path = [] }
        .background(Color.ground)
    }

    /// Anything still waiting or failed, as a quiet line.
    @ViewBuilder private var footer: some View {
        let o = link.outbox
        if !o.refused.isEmpty {
            NavigationLink(value: Route.outbox) { Text("\(o.refused.count) REFUSED BY PHONE").font(.oswald(13, .semibold)).tracking(1).foregroundStyle(Color.alarmInk) }.buttonStyle(.plain)
        } else if !o.failed.isEmpty {
            NavigationLink(value: Route.outbox) { Text("\(o.failed.count) FAILED · RETRY").font(.oswald(13, .semibold)).tracking(1).foregroundStyle(Color.alarmInk) }.buttonStyle(.plain)
        } else if !o.waiting.isEmpty {
            NavigationLink(value: Route.outbox) { Text("\(o.waiting.count) WAITING FOR PHONE").font(.oswald(13, .semibold)).tracking(1).foregroundStyle(Color.inkMuted) }.buttonStyle(.plain)
        } else if let last = o.entries.last {
            Text(status(last, phoneNear: link.phoneNear)).caption()
        }
    }
}

/// The next thing due, as the gauge: a number in the middle, what it counts and what it is.
struct DueRing: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        let state = snapshot.state(at: .now)
        let l = LockLines(state)
        let line: DueLine? = if case .due(let d) = state { d } else { nil }
        let over = line?.urgency == .overdue
        let tint: Color = over ? .alarm : line?.urgency == .soon ? .accent : .inkMuted
        ZStack {
            GaugeRing(value: line == nil ? 0 : over ? 1 : 1 - (line?.progress ?? 0), color: tint)
            if case .empty = state {
                Text(l.title).font(.oswald(18, .bold)).tracking(1).foregroundStyle(Color.inkDim).multilineTextAlignment(.center).padding(.horizontal, 18)
            } else {
            VStack(spacing: 1) {
                Text(over ? "−\(l.big)" : l.big).font(.oswald(l.big.count > 4 ? 28 : 38, .bold)).monospacedDigit()
                    .foregroundStyle(over ? Color.alarmInk : Color.ink).lineLimit(1).minimumScaleFactor(0.5)
                if line != nil {
                    Text(over ? "OVERDUE" : l.unit.isEmpty ? l.kicker : "\(l.unit) TO").caption()
                    Text(l.title).font(.condensed(11, .bold)).tracking(1).foregroundStyle(Color.inkDim).lineLimit(1).minimumScaleFactor(0.6)
                } else {   // riding, logs to finish, recap, parked: the unit, then what it is
                    if !l.unit.isEmpty { Text(l.unit).caption() }
                    Text(l.kicker).font(.condensed(11, .bold)).tracking(1).foregroundStyle(Color.inkDim).lineLimit(1).minimumScaleFactor(0.6)
                }
            }.padding(.horizontal, 14)
            }
        }
        .frame(width: 112, height: 112)
        .accessibilityElement(children: .combine)
    }
}

struct GlanceView: View {
    let snapshot: WidgetSnapshot

    struct Row { let task: WidgetSnapshot.Task; let status: DueStatus }
    private func sortedTasks(_ now: Date) -> [Row] {
        let rows = snapshot.tasks.map { Row(task: $0, status: snapshot.status(of: $0, at: now)) }
        return rows.sorted { a, b in
            if a.status.urgency != b.status.urgency { return a.status.urgency < b.status.urgency }
            return a.task.label < b.task.label
        }
    }
    var body: some View {
        let now = Date.now
        // Every task, even one with no history or one snoozed: the rider must be able to open it.
        let tasks = sortedTasks(now)
        ScrollView {
            VStack(spacing: 6) {
                if tasks.isEmpty { Text(snapshot.hasBike ? "NO TASKS · ADD IN TRACE" : "OPEN TRACE ON PHONE").caption().padding(.top, 20) }
                ForEach(Array(tasks.enumerated()), id: \.offset) { _, row in
                    let t = row.task, st = row.status
                    NavigationLink(value: Route.task(t.id!)) {
                        RowCell(title: t.label.uppercased(), detail: t.isSnoozed(at: now) ? "SNOOZED" : st.text,
                                valueColor: .ink, alarm: st.urgency == .overdue && !t.isSnoozed(at: now))
                    }.buttonStyle(PressStyle())
                }
                if snapshot.hasBike {
                    NavigationLink(value: Route.odometer) { RowCell(title: "ODOMETER", detail: "\(snapshot.odometerKm.formatted()) KM") }.buttonStyle(PressStyle())
                    NavigationLink(value: Route.docs) { RowCell(title: "DOCUMENTS", detail: snapshot.docs.isEmpty ? "NONE YET" : "\(snapshot.docs.count)") }.buttonStyle(PressStyle())
                }
            }.padding(.horizontal, 4)
        }
        .navigationTitle("DUE").navigationBarTitleDisplayMode(.inline)
    }
}

extension DueLine {
    /// The task behind a row; nil for a document.
    var taskID: UUID? { target.flatMap { $0.hasPrefix("task/") ? UUID(uuidString: String($0.dropFirst(5))) : nil } }
}

/// One service task: how it stands, then MARK DONE, and SNOOZE only when the phone would allow it.
struct TaskView: View {
    let id: UUID
    let snapshot: WidgetSnapshot
    let sent: (OutboxEntry, String, String) -> Void
    private let link = WatchLink.shared
    var body: some View {
        let now = Date.now
        let pending = link.outbox.pending(for: id)
        let task = snapshot.tasks.first { $0.id == id }
        let st = task.map { snapshot.status(of: $0, at: now) }
        let canSnooze = (st.map { $0.urgency <= .soon } ?? false) && !(task?.isSnoozed(at: now) ?? false)
        ScrollView {
            VStack(spacing: 6) {
                if let task, let st {
                    Text(task.label.uppercased()).font(.oswald(20, .bold)).tracking(1).foregroundStyle(Color.ink).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                    Text(task.isSnoozed(at: now) ? "SNOOZED" : st.text).caption().foregroundStyle(st.urgency == .overdue ? Color.alarmInk : Color.inkMuted)
                    if let pending {   // already sent: nothing to press twice
                        Text(pending.kind == .snooze ? "SNOOZE" : "DONE").font(.oswald(22, .bold)).tracking(2).foregroundStyle(Color.ink).padding(.top, 8)
                        Text(status(pending, phoneNear: link.phoneNear)).caption().multilineTextAlignment(.center)
                    } else {
                    NavigationLink(value: Route.markDone(id)) { Pill(text: "MARK DONE", size: 18) }.buttonStyle(PressStyle())
                    }
                    if canSnooze && pending == nil {
                        Button { sent(WatchLink.shared.snooze(task: id, label: task.label), "SNOOZED", "\(task.label.uppercased()) · \(WatchSnooze.days) DAYS") } label: { Pill(text: "SNOOZE \(WatchSnooze.days) DAYS", kind: .secondary, size: 15) }
                            .buttonStyle(PressStyle(haptic: false))
                    }
                } else {
                    Text("NOT ON PHONE ANY MORE").caption().padding(.top, 20)
                }
            }.padding(.horizontal, 4)
        }
        .navigationTitle("TASK").navigationBarTitleDisplayMode(.inline)
    }
}

/// Turn the crown until the ring is full to confirm. A tap would be too easy to do by accident on a wrist.
struct MarkDoneView: View {
    let id: UUID
    let snapshot: WidgetSnapshot
    let sent: (OutboxEntry, String) -> Void
    @State private var crown = 0.0
    @State private var fired = false
    var body: some View {
        let task = snapshot.tasks.first { $0.id == id }
        ZStack {
            GaugeRing(value: crown / 10, color: .accent, width: 6)
            VStack(spacing: 2) {
                Text(crown >= 10 ? "DONE?" : "TURN CROWN").font(.oswald(crown >= 10 ? 30 : 20, .bold)).tracking(1).foregroundStyle(Color.ink)
                Text(task?.label.uppercased() ?? "").caption().lineLimit(1)
                Text("AT \(snapshot.odometerKm.formatted()) KM").caption()
            }.padding(.horizontal, 14)
        }
        .frame(width: 150, height: 150)
        .focusable()
        .digitalCrownRotation($crown, from: 0, through: 10, by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, v in
            guard v >= 10, !fired, WatchLink.shared.outbox.pending(for: id) == nil, let task else { return }
            fired = true
            sent(WatchLink.shared.markDone(task: id, label: task.label), "\(task.label.uppercased()) · \(snapshot.odometerKm.formatted()) KM")
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
}

/// The amount being entered. Shared, so the presets screen can set it and the dial shows it on return.
@MainActor @Observable final class AmountDraft {
    static let shared = AmountDraft()
    var rupees = 250
    init(rupees: Int = 250) { self.rupees = rupees }
}

/// Crown sets the amount; tapping the dial cycles the step 1, 10, 100, 1000.
struct AmountView: View {
    private let draft = AmountDraft.shared
    var body: some View {
        AmountDial(draft: draft) {
            NavigationLink(value: Route.presets) { Pill(text: "PRESETS", kind: .secondary, size: 15) }.buttonStyle(PressStyle())
            NavigationLink(value: Route.category(rupees: draft.rupees)) { Pill(text: "NEXT", size: 18) }.buttonStyle(PressStyle())
        }
    }
}

/// The amount dial and its crown; the buttons under it are the caller's (add: PRESETS and NEXT, edit: SAVE).
struct AmountDial<Buttons: View>: View {
    let draft: AmountDraft
    @ViewBuilder let buttons: () -> Buttons
    @State private var step = 1
    @State private var crown = 0.0
    @State private var lastWhole = 0   // the crown is continuous: count whole units, never lose the fraction

    var body: some View {
        let rupees = draft.rupees
        VStack(spacing: 4) {
            Button { step = WatchAmount.nextStep(after: step); Haptic.press() } label: {
                ZStack {
                    Text("₹\(rupees.formatted())").font(.oswald(rupees >= 1_000_000 ? 30 : rupees >= 100_000 ? 38 : 46, .bold)).monospacedDigit()
                        .foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 4)
                }
                .frame(maxWidth: .infinity, minHeight: 92)
            }
            .buttonStyle(.plain).focusable()
            .digitalCrownRotation($crown, from: 0, through: 100, by: 1, sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true)
            .accessibilityLabel("Amount \(rupees) rupees, step \(step). Tap to change the step.")
            Text("STEP ₹\(step.formatted()) · TAP NUMBER").caption()
            HStack(spacing: 6) { buttons() }
        }
        .padding(.horizontal, 4)
        .onChange(of: crown) { _, new in
            let whole = Int(new.rounded(.down))
            var d = whole - lastWhole
            lastWhole = whole
            if d > 50 { d -= 100 } else if d < -50 { d += 100 }   // the crown wraps from 100 to 0
            guard d != 0 else { return }
            let r = WatchAmount.adjust(draft.rupees, by: d, step: step)
            draft.rupees = r.value
            if r.hitLimit { d > 0 ? Haptic.limitUp() : Haptic.limitDown() }
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
}

struct PresetsView: View {
    let pick: (Int) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(spacing: 6), GridItem()], spacing: 6) {
            ForEach(WatchAmount.presets, id: \.self) { p in
                Button { Haptic.press(); pick(p) } label: { TileCell(text: "₹\(p)") }.buttonStyle(PressStyle(haptic: false))
            }
        }
        .padding(.horizontal, 4).padding(.top, 14)
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
}

struct CategoryView: View {
    let rupees: Int
    let done: (OutboxEntry, String) -> Void
    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(Array(WatchAmount.categories.enumerated()), id: \.offset) { i, c in
                    Button {
                        done(WatchLink.shared.addExpense(amountMinor: WatchAmount.paise(rupees: rupees), category: c), "₹\(rupees.formatted()) · \(c.uppercased())")
                    } label: { RowCell(title: c.uppercased(), value: "\(i + 1)", valueColor: .inkMuted) }
                        .buttonStyle(PressStyle(haptic: false))
                }
            }.padding(.horizontal, 4)
        }
        .navigationTitle("₹\(rupees.formatted())").navigationBarTitleDisplayMode(.inline)
    }
}

/// LOGGED or SAVED: the check, what happened, where it stands. Goes home on its own.
struct ResultView: View {
    let title: String
    let line: String?
    let id: UUID
    let note: String?
    let done: () -> Void
    private let link = WatchLink.shared

    var body: some View {
        VStack(spacing: 8) {
            CheckMark()
            Text(title).font(.oswald(26, .bold)).tracking(3).foregroundStyle(Color.ink)
            if let line { Text(line).font(.condensed(13, .bold)).tracking(1).foregroundStyle(Color.inkDim) }
            Text(status(link.outbox.entries.first { $0.id == id }, phoneNear: link.phoneNear)).caption().multilineTextAlignment(.center)
            if let note { Text(note).caption() }
        }
        .padding(.horizontal, 6)
        .navigationBarBackButtonHidden()
        .task { try? await Task.sleep(for: .seconds(2.2)); done() }
    }
}

struct OutboxView: View {
    private let link = WatchLink.shared
    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if link.outbox.entries.allSatisfy({ $0.state == .saved }) { Text("NOTHING WAITING").caption().padding(.top, 20) }
                ForEach(link.outbox.entries.filter { $0.state != .saved }) { e in
                    VStack(spacing: 6) {
                        RowCell(title: outboxTitle(e),
                                detail: e.state == .refused && e.kind == .odometer ? "REFUSED · TOO LOW" : e.state == .refused && e.kind == .expenseEdit ? "CHANGED ON PHONE" : e.state.rawValue.uppercased(), alarm: e.state == .failed || e.state == .refused)
                        if e.state == .refused {
                            Button { Haptic.confirmDelete(); link.discard(e.id) } label: { Pill(text: "DISCARD", kind: .secondary, size: 16) }.buttonStyle(PressStyle(haptic: false))
                        }
                        if e.state == .failed {
                            Button { link.retry(e.id) } label: { Pill(text: "RETRY", size: 16) }.buttonStyle(PressStyle())
                            Button { Haptic.confirmDelete(); link.discard(e.id) } label: { Pill(text: "DISCARD", kind: .secondary, size: 16) }.buttonStyle(PressStyle(haptic: false))
                        }
                    }
                }
            }.padding(.horizontal, 4)
        }
        .navigationTitle("OUTBOX").navigationBarTitleDisplayMode(.inline)
    }
}

private func outboxTitle(_ e: OutboxEntry) -> String {
    switch e.kind {
    case .log: "LOG"
    case .expense: "₹\(((e.amountMinor ?? 0) / 100).formatted()) \((e.category ?? "").uppercased())"
    case .taskDone: "DONE · \(e.label ?? "TASK")"
    case .snooze: "SNOOZE · \(e.label ?? "TASK")"
    case .odometer: "ODOMETER"
    case .expenseEdit: e.amountMinor.map { "EDIT \(Money.format($0))" } ?? "EDIT \((e.category ?? "").uppercased())"
    case .expenseDelete: "DELETE EXPENSE"
    }
}

/// Odometer entry: the crown moves it up from the current reading, tapping the number cycles the step 1, 10, 100.
struct OdometerView: View {
    let snapshot: WidgetSnapshot
    let sent: (OutboxEntry, String) -> Void
    @State private var km: Int?
    @State private var step = 1
    @State private var crown = 0.0
    @State private var lastWhole = 0

    var body: some View {
        if !snapshot.hasBike {
            Text("OPEN TRACE ON PHONE").caption().multilineTextAlignment(.center).navigationTitle("ODOMETER").navigationBarTitleDisplayMode(.inline)
        } else {
            let floor = snapshot.odometerKm, value = km ?? floor
            VStack(spacing: 4) {
                Button { step = WatchOdometer.nextStep(after: step); Haptic.press() } label: {
                    Text(value.formatted()).font(.oswald(value >= 1_000_000 ? 30 : 40, .bold)).monospacedDigit().foregroundStyle(Color.ink)
                        .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, minHeight: 70)
                }
                .buttonStyle(.plain).focusable()
                .digitalCrownRotation($crown, from: 0, through: 100, by: 1, sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true)
                .accessibilityLabel("Odometer \(value) kilometres, step \(step). Tap to change the step.")
                Text("KM · STEP \(step) · TAP NUMBER").caption()
                Button {
                    sent(WatchLink.shared.setOdometer(km: value), "\(value.formatted()) KM")
                } label: { Pill(text: "SAVE", kind: value == floor ? .secondary : .primary, size: 20) }
                    .buttonStyle(PressStyle()).disabled(value == floor)
                if value == floor { Text("TURN UP FROM \(floor.formatted())").caption() }
            }
            .padding(.horizontal, 4)
            .onChange(of: crown) { _, new in
                let whole = Int(new.rounded(.down))
                var d = whole - lastWhole
                lastWhole = whole
                if d > 50 { d -= 100 } else if d < -50 { d += 100 }
                guard d != 0 else { return }
                let r = WatchOdometer.adjust(km ?? floor, by: d, step: step, floor: floor)
                km = r.value
                if r.hitLimit { d > 0 ? Haptic.limitUp() : Haptic.limitDown() }
            }
            .navigationTitle("ODOMETER").navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Read-only: each document with the same expiry words as the phone.
struct DocsView: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        let now = Date.now
        let docs = snapshot.docs.sorted { $0.expiresOn < $1.expiresOn }
        ScrollView {
            VStack(spacing: 6) {
                if docs.isEmpty { Text("NO DOCUMENTS · ADD IN TRACE").caption().multilineTextAlignment(.center).padding(.top, 20) }
                ForEach(Array(docs.enumerated()), id: \.offset) { _, d in
                    let st = Due.document(expiresOn: d.expiresOn, now: now)
                    RowCell(title: d.label.uppercased(), detail: st.text, alarm: st.urgency == .overdue)
                }
            }.padding(.horizontal, 4)
        }
        .navigationTitle("DOCUMENTS").navigationBarTitleDisplayMode(.inline)
    }
}
