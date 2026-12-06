import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// Reads the snapshot the watch app saved. Day counts are worked out at draw time from `Due`, so the
/// face stays right with no phone contact; entries are cut at each state change.
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: WidgetSnapshot()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: WidgetSnapshot.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let snap = WidgetSnapshot.load()
        let now = Date.now
        let dates = [now] + snap.changeDates(after: now).prefix(7)
        completion(Timeline(entries: dates.map { Entry(date: $0, snapshot: snap) }, policy: .after(dates.last!.addingTimeInterval(6 * 3600))))
    }
}

/// Next due: the same state ladder and words as the phone's lock-screen widget. No money (invariant 1).
struct NextDueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "nextDue", provider: Provider()) { entry in
            NextDueView(lines: LockLines(entry.snapshot.state(at: entry.date)))
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Next due")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

struct NextDueView: View {
    let lines: LockLines
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .accessoryInline: Text([lines.title, lines.detail].filter { !$0.isEmpty }.joined(separator: " · "))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(lines.kicker).font(.caption2).widgetAccentable()
                Text(lines.title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                if !lines.detail.isEmpty { Text(lines.detail).font(.footnote).lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner:
            Text(lines.big).font(.title3).widgetCurvesContent().widgetLabel(lines.unit.isEmpty ? lines.title : "\(lines.unit) · \(lines.title)")
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text(lines.big).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    if !lines.unit.isEmpty { Text(lines.unit).font(.system(size: 9)) }
                }
            }
        }
    }
}

/// Quick LOG: a complication cannot hold a button, so a tap opens the watch app, whose first
/// screen is the LOG button (decision 107).
struct QuickLogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "quickLog", provider: Provider()) { _ in
            QuickLogView().containerBackground(.black, for: .widget).widgetURL(URL(string: "tracewatch://log"))
        }
        .configurationDisplayName("Quick LOG")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct QuickLogView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .accessoryInline: Text("LOG")
        case .accessoryRectangular: Text("LOG").font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCorner: Text("LOG").font(.title3).widgetCurvesContent().widgetLabel("TRACE")
        default: ZStack { AccessoryWidgetBackground(); Text("LOG").font(.headline) }
        }
    }
}

@main
struct WatchWidgetBundle: WidgetBundle {
    var body: some Widget { NextDueWidget(); QuickLogWidget() }
}
