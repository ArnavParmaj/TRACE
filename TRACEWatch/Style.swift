import CoreText
import SwiftUI

/// The Dial look from the approved flow (mockup direction B): black ground, rounded pills and rows,
/// Oswald numerals, a three-quarter ring for the next due and a dotted dial for the amount.
enum Fonts {
    /// The watch app has no UIAppFonts entry, so the fonts are registered when it starts.
    static func register() {
        for name in ["Oswald", "RobotoCondensed"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }
}

enum PillKind { case primary, secondary, alert }

/// 60 pt tall, fully rounded: the one button shape (touch targets, invariant 10).
struct Pill: View {
    let text: String
    var kind = PillKind.primary
    var size: CGFloat = 22
    var body: some View {
        Text(text).font(.oswald(size, .bold)).tracking(size > 18 ? 3 : 1.5).foregroundStyle(kind == .secondary ? Color.inkDim : Color.ink)
            .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 60)
            .overlay(Capsule().stroke(kind == .alert ? Color.alarm : kind == .primary ? Color.accent : Color.surfaceRule, lineWidth: kind == .secondary ? 1 : 2))
            .contentShape(Capsule())
    }
}

/// A list row: title and a small line on the left, a value or chevron on the right.
struct RowCell: View {
    let title: String
    var detail: String?
    var value: String?
    var valueColor = Color.ink
    var alarm = false
    var titleLines = 1
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.oswald(18, .semibold)).tracking(1).foregroundStyle(Color.ink).lineLimit(titleLines).minimumScaleFactor(0.7)
                if let detail { Text(detail).font(.condensed(11)).tracking(1).foregroundStyle(Color.inkMuted).lineLimit(1).minimumScaleFactor(0.7) }
            }
            Spacer(minLength: 0)
            if let value { Text(value).font(.oswald(18, .semibold)).foregroundStyle(valueColor).lineLimit(1) }
        }
        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(alarm ? Color.alarm : Color.surfaceRule, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A big square tile, for the presets.
struct TileCell: View {
    let text: String
    var body: some View {
        Text(text).font(.oswald(21, .semibold)).tracking(1).foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, minHeight: 76)
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.surfaceRule, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// Three-quarter gauge, open at the bottom: the share of the interval still left.
struct GaugeRing: View {
    var value: Double
    var color: Color
    var width: CGFloat = 4
    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(Color.surfaceLine, style: StrokeStyle(lineWidth: width, lineCap: .butt)).rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * max(0, min(1, value))).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .butt)).rotationEffect(.degrees(135))
        }
    }
}

/// The amount dial: a dotted track and an orange dot that moves round as the amount changes.
struct DialRing: View {
    var rupees: Int
    var step: Int
    var body: some View {
        GeometryReader { g in
            let c = g.size.width / 2, r = c - 6
            let a = Double(rupees) / Double(step) * 14 * .pi / 180 - .pi / 2
            ZStack {
                Circle().stroke(Color.surfaceRule, style: StrokeStyle(lineWidth: 3, dash: [1.5, 7])).padding(6)
                Circle().fill(Color.accent).frame(width: 10, height: 10)
                    .position(x: c + r * cos(a), y: c + r * sin(a))
            }
        }
    }
}

struct CheckMark: View {
    var size: CGFloat = 84
    var body: some View {
        ZStack {
            Circle().stroke(Color.accent, lineWidth: 3)
            Path { p in
                p.move(to: CGPoint(x: size * 0.29, y: size * 0.515)); p.addLine(to: CGPoint(x: size * 0.45, y: size * 0.665)); p.addLine(to: CGPoint(x: size * 0.725, y: size * 0.36))
            }.stroke(Color.ink, lineWidth: 4)
        }.frame(width: size, height: size)
    }
}

extension Text {
    /// The small grey caption used under figures.
    func caption() -> some View { font(.condensed(11)).tracking(1).foregroundStyle(Color.inkMuted) }
}

extension View {
    /// Debug only: `-scrollBottom` opens a scrolling screen at its end, so the simulator can show it.
    func debugScrollAnchor() -> some View {
        defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-scrollBottom") ? .bottom : .top)
    }
}
