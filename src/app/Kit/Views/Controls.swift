import AppKit
import SwiftUI

/// A one-point line between regions.
struct Hairline: View {
    var vertical = false
    var color = Theme.separator

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// Flat button background: nothing at rest, a tint on hover, darker when pressed.
struct FlatButtonStyle: ButtonStyle {
    var selected = false
    var radius: CGFloat = Theme.cornerRadius

    func makeBody(configuration: Configuration) -> some View {
        FlatButtonBody(configuration: configuration, selected: selected, radius: radius)
    }

    private struct FlatButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let radius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(fill)
                )
                .opacity(enabled ? 1 : 0.38)
                .contentShape(Rectangle())
                .onHover { hovering = $0 && enabled }
        }

        private var fill: Color {
            if configuration.isPressed { return Theme.pressed }
            if selected { return Theme.pressed }
            if hovering { return Theme.hover }
            return .clear
        }
    }
}

/// A small icon-only button that runs a command. Its tooltip names the
/// command and its shortcut, since the icon alone does not.
struct ToolButton: View {
    let app: AppModel
    let command: Command
    var size: CGFloat = 22
    var tint: Color?

    var body: some View {
        Button { app.perform(command) } label: {
            Image(systemName: command.symbol)
                .font(.system(size: 12))
                .foregroundStyle(app.isChecked(command) ? Theme.accent : (tint ?? Theme.text))
                .frame(width: size, height: size)
        }
        .buttonStyle(FlatButtonStyle(selected: app.isChecked(command)))
        .disabled(!app.isEnabled(command))
        .help(command.tooltip)
        .accessibilityLabel(command.title)
    }
}

/// A plain icon button for actions that are not commands.
struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 20
    var tint: Color = Theme.textSecondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
        }
        .buttonStyle(FlatButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The header strip of a panel.
struct PanelHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(Theme.Font.header)
                .foregroundStyle(Theme.text)
            Spacer(minLength: 4)
            trailing
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: Theme.panelHeaderHeight)
        .background(Theme.panelHeader)
        .overlay(alignment: .bottom) { Hairline(color: Theme.divider) }
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// A labeled row in a properties form.
struct FormRow<Content: View>: View {
    let label: String
    var alignment: VerticalAlignment = .firstTextBaseline
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: alignment, spacing: 8) {
            Text(label)
                .font(Theme.Font.label)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 58, alignment: .trailing)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A section title inside a panel.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Font.header)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
    }
}

/// A text field drawn to match the panels: flat, hairline border.
struct PanelTextField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(Theme.Font.body)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 3).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.fieldBorder, lineWidth: 1))
            .onSubmit(onSubmit)
    }
}

/// A color chip for a card or category color.
struct Swatch: View {
    let rgb: UInt32
    var size: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Theme.color(rgb: rgb))
            .frame(width: size, height: size)
    }
}

/// The vertical or horizontal handle between two resizable regions.
struct SplitHandle: View {
    enum Axis { case horizontal, vertical }

    let axis: Axis
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// True when dragging toward the leading edge grows the value.
    var inverted = false
    @State private var start: Double?

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: axis == .horizontal ? 6 : nil, height: axis == .vertical ? 6 : nil)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside {
                    (axis == .horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let base = start ?? value
                        if start == nil { start = value }
                        let delta = axis == .horizontal ? drag.translation.width : drag.translation.height
                        value = (base + (inverted ? -delta : delta)).clamped(range.lowerBound, range.upperBound)
                    }
                    .onEnded { _ in start = nil }
            )
    }
}

/// Lets the window be dragged by an empty part of the title row.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

extension Date {
    /// "5 min ago", "Yesterday", "Mar 3".
    var relativeDescription: String {
        let seconds = Date().timeIntervalSince(self)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        if seconds < 6 * 86_400 { return formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(self, equalTo: Date(), toGranularity: .year) {
            return formatted(.dateTime.month(.abbreviated).day())
        }
        return formatted(.dateTime.month(.abbreviated).day().year())
    }
}
