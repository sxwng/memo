import SwiftUI

extension View {
    /// Small grey text that explains something.
    func note(_ theme: Theme) -> some View { font(.system(size: 12)).foregroundStyle(theme.muted) }
    /// A thin line along the top or bottom of a bar.
    func ruled(_ edge: Alignment, _ theme: Theme) -> some View { overlay(alignment: edge) { Rectangle().fill(theme.line).frame(height: 1) } }
}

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

/// How large a note's text is.
struct TextSizeSlider: View {
    @Binding var size: Double
    var body: some View {
        HStack { Slider(value: $size, in: 11...32, step: 1).frame(width: 190); Text("\(Int(size))").monospacedDigit().frame(width: 24, alignment: .trailing) }
    }
}
