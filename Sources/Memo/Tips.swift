import SwiftUI

/// What a label under a button says: what the button does, and its shortcut.
struct TipLine: Equatable {
    var title: String, key: String
    /// `title` is for a button that says it more exactly than the menu does.
    init(_ command: Command, _ settings: SettingsStore, title: String? = nil) {
        let hotkey = settings.hotkey(command)
        self.title = title ?? command.title
        key = hotkey.key.isEmpty ? "" : hotkey.label
    }
}

/// Decides which button's label shows. Unlike macOS's own tooltips, the first comes quickly, and going on to
/// the next button changes it at once.
final class Tips: ObservableObject {
    @Published private(set) var shown: String?
    private var over: String?, left = Date.distantPast
    private var waiting: Task<Void, Never>?

    func enter(_ id: String) {
        over = id
        waiting?.cancel()
        if shown != nil || Date().timeIntervalSince(left) < 0.3 { shown = id; return }
        waiting = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { shown = id }
        }
    }
    /// Going from one button to the next can report the new one before the old one is left.
    func leave(_ id: String) {
        guard over == id else { return }
        if shown != nil { left = Date() }
        dismiss()
    }
    /// After a click the label goes away until the pointer comes back.
    func dismiss() {
        over = nil
        waiting?.cancel()
        shown = nil
    }
}

private struct TipPlaces: PreferenceKey {
    struct Place { var bounds: Anchor<CGRect>, lines: [TipLine] }
    static let defaultValue: [String: Place] = [:]
    static func reduce(value: inout [String: Place], nextValue: () -> [String: Place]) { value.merge(nextValue()) { $1 } }
}

extension View {
    /// Gives a button a label, shown by the `tipLabels` around it.
    func tip(_ id: String, _ lines: [TipLine], _ tips: Tips) -> some View {
        onHover { $0 ? tips.enter(id) : tips.leave(id) }
            .onDisappear { tips.leave(id) }
            .anchorPreference(key: TipPlaces.self, value: .bounds) { [id: .init(bounds: $0, lines: lines)] }
    }
    func tipLabels(_ tips: Tips, _ theme: Theme) -> some View {
        let shown = tips.shown // read here: SwiftUI would skip a closure that only holds `tips`, which stays the same object
        return overlayPreferenceValue(TipPlaces.self) { places in
            GeometryReader { space in
                if let id = shown, let place = places[id] {
                    UnderBar(button: space[place.bounds]) { TipLabel(lines: place.lines, theme: theme) }
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Puts a label under the bar, centered on its button but inside the window.
private struct UnderBar: Layout {
    var button: CGRect
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for label in subviews {
            let width = label.sizeThatFits(.unspecified).width
            let x = max(6, min(button.midX - width / 2, bounds.width - width - 6))
            label.place(at: CGPoint(x: bounds.minX + x, y: bounds.maxY + 2), proposal: .unspecified)
        }
    }
}

private struct TipLabel: View {
    var lines: [TipLine]
    var theme: Theme
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
            ForEach(lines, id: \.title) { line in
                GridRow {
                    Text(line.title).foregroundStyle(theme.text)
                    if !line.key.isEmpty {
                        Text(line.key).foregroundStyle(theme.muted).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(theme.hover, in: RoundedRectangle(cornerRadius: 4)).gridColumnAlignment(.trailing)
                    }
                }
            }
        }
        .font(.system(size: 12)).fixedSize().padding(.horizontal, 9).padding(.vertical, 5)
        .background(theme.side, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.line)).shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }
}
