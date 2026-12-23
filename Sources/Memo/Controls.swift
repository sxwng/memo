import SwiftUI

extension View {
    /// Small grey text that explains something.
    func note(_ theme: Theme) -> some View { font(.system(size: 12)).foregroundStyle(theme.muted) }
    /// A thin line along the top or bottom of a bar.
    func ruled(_ edge: Alignment, _ theme: Theme) -> some View { overlay(alignment: edge) { Rectangle().fill(theme.line).frame(height: 1) } }
}

/// For labels in a list: every icon takes the same width, so the words start at one line.
struct ListedLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) { configuration.icon.frame(width: 18); configuration.title }
    }
}

/// The height of the strips along the bottom of the window, so the lines above them meet.
let bottomBarHeight: CGFloat = 28

/// A small borderless button with an icon.
struct IconButton: View {
    var symbol: String
    var help: String
    var theme: Theme
    var size: CGFloat = 13
    var on = false
    /// Off for buttons that have a label of Memo's own (see Tips).
    var systemTip = true
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).foregroundStyle(on ? theme.accent : theme.muted)
                .frame(width: size + 13, height: size + 12)
                .background(hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(systemTip ? help : "").accessibilityLabel(help).onHover { hovering = $0 }
    }
}

/// The other choice beside an AccentButton: the same size, without the color.
struct OutlineButton: ButtonStyle {
    var theme: Theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text).padding(.horizontal, 14).padding(.vertical, 6)
            .background(configuration.isPressed ? theme.selected : theme.hover, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.line))
    }
}

struct AccentButton: ButtonStyle {
    var theme: Theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(theme.accentText).padding(.horizontal, 14).padding(.vertical, 6)
            .background(theme.accent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 7))
    }
}

/// A setting: its name, on one line, and what changes it at the right edge.
struct SettingRow<Control: View>: View {
    var name: String
    @ViewBuilder var control: Control
    init(_ name: String, @ViewBuilder control: () -> Control) { self.name = name; self.control = control() }
    var body: some View {
        HStack(spacing: 8) { Text(name).font(.system(size: 13)).lineLimit(1).fixedSize(); Spacer(minLength: 8); control }
    }
}

/// The highlight colors as they look in a note, to choose from. The list after == in the editor looks the same.
struct HighlightColors: View {
    var theme: Theme
    var current: HighlightColor
    /// nil takes highlights away.
    var pick: (HighlightColor?) -> Void
    @State private var over: String?
    static let rowHeight: CGFloat = 28, edge: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(HighlightColor.allCases, id: \.self) { color in row(color.label, color) }
            Rectangle().fill(theme.line).frame(height: 1).padding(.vertical, 4)
            row("No highlight", nil)
        }.padding(Self.edge).frame(width: 178)
    }
    private func row(_ label: String, _ color: HighlightColor?) -> some View {
        Button { pick(color) } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3).fill(color.map { Color(hex: $0.hex(dark: theme.dark)) } ?? .clear)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(theme.text.opacity(color == nil ? 0.4 : 0.18))).frame(width: 28, height: 15)
                Text(label).font(.system(size: 13)).foregroundStyle(theme.text)
                Spacer(minLength: 0)
                if color == current { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.muted) }
            }
            .padding(.horizontal, 8).frame(height: Self.rowHeight)
            .background(over == label ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 ? label : over == label ? nil : over }
        .accessibilityLabel(label).accessibilityAddTraits(color == current ? .isSelected : [])
    }
}

/// How large a note's text is.
struct TextSizeSlider: View {
    @Binding var size: Double
    /// With the number.
    var width: CGFloat = 222
    var body: some View {
        HStack(spacing: 8) { Slider(value: $size, in: 11...32, step: 1).frame(width: width - 32); Text("\(Int(size))").monospacedDigit().frame(width: 24, alignment: .trailing) }
    }
}
