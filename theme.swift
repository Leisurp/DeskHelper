// The look of the settings panel: a dark dashboard of rounded cards with big rounded numbers,
// small chips and pill buttons. Every view in ui.swift is built from the parts in this file,
// so a new settings section only needs these parts to look the same.

import AppKit
import SwiftUI

enum Theme {
    static let background = Color(red: 0.055, green: 0.06, blue: 0.055)
    static let card = Color.white.opacity(0.045)
    static let cardBorder = Color.white.opacity(0.07)
    static let chip = Color.white.opacity(0.08)
    static let pill = Color.white.opacity(0.07)
    static let pillOn = Color.white.opacity(0.2)
    static let text = Color.white.opacity(0.93)
    static let dim = Color.white.opacity(0.6)
    static let faint = Color.white.opacity(0.14)

    static let green = Color(red: 0.32, green: 0.85, blue: 0.5)
    static let orange = Color(red: 1.0, green: 0.62, blue: 0.3)
    static let yellow = Color(red: 0.93, green: 0.87, blue: 0.5)
    static let blue = Color(red: 0.27, green: 0.56, blue: 0.95)
    static let cyan = Color(red: 0.33, green: 0.76, blue: 1.0)
    static let purple = Color(red: 0.7, green: 0.55, blue: 1.0)
    static let pink = Color(red: 1.0, green: 0.5, blue: 0.62)

    static let radius: CGFloat = 14

    /// The big numbers: "61 %", "4 273 RPM".
    static func big(_ size: CGFloat = 30) -> Font { .system(size: size, weight: .bold, design: .rounded) }
    static let unit = Font.system(size: 13, weight: .semibold, design: .rounded)
    static let label = Font.system(size: 13, weight: .semibold, design: .rounded)
    static let small = Font.system(size: 12, weight: .medium, design: .rounded)
}

/// A rounded card with a soft tint of its accent colour at the top.
struct Card<Content: View>: View {
    var tint: Color = .clear
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.07), .clear], startPoint: .top, endPoint: .bottom))
                    .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.card))
            )
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(Theme.cardBorder, lineWidth: 1))
    }
}

/// Icon and title on the left, an optional chip on the right.
struct CardHeader<Trailing: View>: View {
    let icon: String
    let title: String
    let color: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            Text(title).font(Theme.label).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 4)
            trailing
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(icon: String, title: String, color: Color) {
        self.init(icon: icon, title: title, color: color) { EmptyView() }
    }
}

/// A big rounded value with a small unit after it.
struct BigValue: View {
    let value: String
    var unit: String = ""
    var size: CGFloat = 28
    var color: Color = Theme.text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(Theme.big(size)).foregroundStyle(color).contentTransition(.numericText())
            if !unit.isEmpty { Text(unit).font(Theme.unit).foregroundStyle(Theme.dim) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// A small grey label in a rounded box: "M1 Pro", "16 GB", "Normal".
struct Chip: View {
    let text: String
    var icon: String? = nil
    var color: Color = Theme.text

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
            Text(text).font(Theme.small).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.chip))
        .fixedSize()
    }
}

/// A chip that switches a setting on and off. It is green when on.
struct ToggleChip: View {
    let text: String
    @Binding var isOn: Bool
    var color: Color = Theme.green

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() } } label: {
            HStack(spacing: 4) {
                Circle().fill(isOn ? color : Theme.dim.opacity(0.5)).frame(width: 6, height: 6)
                Text(text).font(Theme.small).lineLimit(1)
            }
            .foregroundStyle(isOn ? Theme.text : Theme.dim)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isOn ? color.opacity(0.18) : Theme.chip))
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// A capsule button. A selected pill is lighter, like "Max" in Auto / Cool / Max.
struct PillStyle: ButtonStyle {
    var selected: Bool
    var tint: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, selected: selected, tint: tint)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let selected: Bool
        let tint: Color
        @State private var hover = false

        var body: some View {
            configuration.label
                .font(Theme.small)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(selected ? Theme.text : Theme.dim)
                .padding(.horizontal, 5).padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(selected ? tint.opacity(0.26) : Color.white.opacity(hover ? 0.1 : 0.06)))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Capsule())
                .onHover { hover = $0 }
        }
    }
}

/// A row of pills where one is picked (Short / Medium / Long).
struct PillPicker<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    var tint: Color = .white
    let title: (T) -> String

    var body: some View {
        HStack(spacing: 5) {
            ForEach(options, id: \.self) { o in
                Button(title(o)) { withAnimation(.easeOut(duration: 0.15)) { selection = o } }
                    .buttonStyle(PillStyle(selected: o == selection, tint: tint))
            }
        }
    }
}

/// A pill that switches one setting on and off.
struct PillToggle: View {
    let title: String
    @Binding var isOn: Bool
    var tint: Color = .white

    var body: some View {
        Button(title) { withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() } }
            .buttonStyle(PillStyle(selected: isOn, tint: tint))
    }
}

/// A row of short dashes. The first `filled` dashes are in colour, like the CPU card.
struct DashBar: View {
    let filled: Int
    let total: Int
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<total, id: \.self) { i in
                Capsule().fill(i < filled ? color : Theme.faint).frame(height: i < filled ? 4 : 2)
            }
        }
        .frame(height: 4)
    }
}

/// A thin bar that is filled to `value` (0…1), like the free space card.
struct MeterBar: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.faint.opacity(0.6))
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, g.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 8)
    }
}

/// A thin line graph with a soft glow, like the network card.
struct LineGraph: View {
    let points: [Double] // 0…1, left to right
    let color: Color

    private func path(in size: CGSize) -> Path {
        Path { p in
            guard points.count > 1 else { return }
            let step = size.width / CGFloat(points.count - 1)
            for (i, v) in points.enumerated() {
                let pt = CGPoint(x: CGFloat(i) * step, y: size.height * (1 - CGFloat(min(max(v, 0), 1))))
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
        }
    }

    var body: some View {
        GeometryReader { g in
            ZStack {
                path(in: g.size).stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)).blur(radius: 3)
                path(in: g.size).stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(height: 22)
    }
}

/// A ring with an icon in the middle, like the battery rings. A full ring means on.
struct StatusRing: View {
    let icon: String
    let on: Bool
    var color: Color = Theme.green

    var body: some View {
        ZStack {
            Circle().stroke(Theme.faint, lineWidth: 4)
            Circle().trim(from: 0, to: on ? 1 : 0).stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? Theme.text : Theme.dim)
        }
        .frame(width: 40, height: 40)
    }
}

/// A big number over a small label, for the row at the bottom of the panel.
struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(Theme.big(26)).foregroundStyle(Theme.text).contentTransition(.numericText())
            Text(label).font(Theme.label).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A thin dark slider with a round knob, in the card's accent colour.
/// `onEnd` runs when the drag ends (the resolution slider only changes the mode then).
struct DashSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double? = nil
    var color: Color = Theme.blue
    var onEnd: () -> Void = {}

    private func fraction(_ v: Double) -> Double { (v - range.lowerBound) / max(range.upperBound - range.lowerBound, .ulpOfOne) }

    var body: some View {
        GeometryReader { g in
            let knob: CGFloat = 14
            let f = CGFloat(min(max(fraction(value), 0), 1))
            let x = (g.size.width - knob) * f
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.faint.opacity(0.6)).frame(height: 6)
                Capsule().fill(LinearGradient(colors: [color.opacity(0.7), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: x + knob / 2, height: 6)
                Circle().fill(Color.white).frame(width: knob, height: knob).shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    let t = Double(min(max((d.location.x - knob / 2) / max(g.size.width - knob, 1), 0), 1))
                    var v = range.lowerBound + t * (range.upperBound - range.lowerBound)
                    if let step { v = (v / step).rounded() * step }
                    if v != value { value = v }
                }
                .onEnded { _ in onEnd() })
        }
        .frame(height: 18)
    }
}

/// A slider with an icon or word at each end.
struct SliderRow: View {
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var color: Color = Theme.blue
    var left: String? = nil
    var right: String? = nil
    /// The value text on the right. The default is the percent of the range.
    var format: ((Double) -> String)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(Theme.small).foregroundStyle(Theme.dim)
                Spacer()
                Text(format?(value) ?? "\(Int(((value - range.lowerBound) / (range.upperBound - range.lowerBound) * 100).rounded())) %")
                    .font(Theme.small).foregroundStyle(Theme.dim).monospacedDigit()
            }
            HStack(spacing: 8) {
                if let left { Text(left).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(Theme.dim) }
                DashSlider(value: $value, range: range, color: color)
                if let right { Text(right).font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(Theme.dim) }
            }
        }
    }
}

/// A grey note under a setting.
struct Note: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(Theme.dim.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A label on the left and a control on the right, inside a card.
struct Row<Control: View>: View {
    let label: String
    @ViewBuilder var control: Control
    init(_ label: String, @ViewBuilder control: () -> Control) { self.label = label; self.control = control() }
    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 6)
            control
        }
    }
}

/// A menu item that runs a closure when clicked.
final class ClosureItem: NSMenuItem {
    private var handler: () -> Void = {}
    convenience init(_ title: String, on: Bool, _ handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.target = self
        self.handler = handler
        state = on ? .on : .off
    }
    @objc private func fire() { handler() }
}

/// One choice in a ChipMenu.
struct MenuChoice {
    let title: String
    var on = false
    let action: () -> Void
}

/// A chip with a small arrow. A click opens a normal macOS menu of choices under the pointer.
struct ChipMenu: View {
    let text: String
    var icon: String? = nil
    let choices: () -> [MenuChoice]

    var body: some View {
        Button {
            let menu = NSMenu()
            for c in choices() { menu.addItem(ClosureItem(c.title, on: c.on, c.action)) }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
                Text(text).font(Theme.small).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim)
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.chip))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A "···" button that opens a normal macOS menu of choices.
struct DotsMenu: View {
    let choices: () -> [MenuChoice]
    var body: some View {
        Button {
            let menu = NSMenu()
            for c in choices() { menu.addItem(ClosureItem(c.title, on: c.on, c.action)) }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.dim)
                .frame(width: 22, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A dark text field.
struct DashField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Theme.dim.opacity(0.7)))
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.pill))
            .onSubmit(onSubmit)
    }
}

/// A title that opens and closes the content under it.
struct Expander<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                    Text(title).font(Theme.small)
                }
                .foregroundStyle(Theme.dim)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content }
        }
    }
}

/// Big tab buttons with an icon over a word. The selected tab is lighter.
struct TabBar<T: Hashable>: View {
    let tabs: [T]
    @Binding var selection: T
    let title: (T) -> String
    let icon: (T) -> String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tabs, id: \.self) { t in
                Button { selection = t } label: {
                    VStack(spacing: 3) {
                        Image(systemName: icon(t)).font(.system(size: 15, weight: .semibold)).frame(height: 18)
                        Text(title(t)).font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(selection == t ? Theme.text : Theme.dim)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(selection == t ? Theme.pillOn : Theme.pill))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
