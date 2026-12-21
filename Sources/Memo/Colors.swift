import AppKit
import SwiftUI

/// Color arithmetic: how well two colors can be told apart, and moving along or adjusting them the way eyes see them.
struct RGB: Equatable {
    var r: Double, g: Double, b: Double // sRGB, 0...1

    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(hex: String) {
        let c = NSColor(hex: hex)
        self.init(c.redComponent, c.greenComponent, c.blueComponent)
    }
    var hex: String { NSColor(srgbRed: r, green: g, blue: b, alpha: 1).hex }

    private static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    private static func gamma(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }

    /// WCAG's contrast: 1 (the same) to 21. Text needs 4.5 to be read easily; icons, buttons and other shapes 3.
    func contrast(_ other: RGB) -> Double {
        func light(_ c: RGB) -> Double { 0.2126 * Self.linear(c.r) + 0.7152 * Self.linear(c.g) + 0.0722 * Self.linear(c.b) }
        let a = light(self), b = light(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
    /// How different two colors look, hue and strength included: about 0.02 can just be seen, black to white is 1.
    func difference(_ other: RGB) -> Double {
        let a = lch, b = other.lch
        return hypot(a.l - b.l, hypot(a.c * cos(a.h) - b.c * cos(b.h), a.c * sin(a.h) - b.c * sin(b.h)))
    }
    /// This color laid over another, partly see-through.
    func over(_ under: RGB, _ opacity: Double) -> RGB {
        RGB(r * opacity + under.r * (1 - opacity), g * opacity + under.g * (1 - opacity), b * opacity + under.b * (1 - opacity))
    }

    /// Oklch: lightness, strength and hue (in radians), where equal steps look equal.
    var lch: (l: Double, c: Double, h: Double) {
        let r = Self.linear(r), g = Self.linear(g), b = Self.linear(b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, hypot(x, y), atan2(y, x))
    }
    /// The nearest color a screen can show: strength gives way first, so lightness and hue stay.
    init(l: Double, c: Double, h: Double) {
        func convert(_ c: Double) -> (Double, Double, Double) {
            let x = c * cos(h), y = c * sin(h)
            let a = pow(l + 0.3963377774 * x + 0.2158037573 * y, 3), b = pow(l - 0.1055613458 * x - 0.0638541728 * y, 3), d = pow(l - 0.0894841775 * x - 1.2914855480 * y, 3)
            return (4.0767416621 * a - 3.3077115913 * b + 0.2309699292 * d, -1.2684380046 * a + 2.6097574011 * b - 0.3413193965 * d, -0.0041960863 * a - 0.7034186147 * b + 1.7076147010 * d)
        }
        func fits(_ v: (Double, Double, Double)) -> Bool { [v.0, v.1, v.2].allSatisfy { $0 >= -0.0005 && $0 <= 1.0005 } }
        var strength = c
        if !fits(convert(c)) {
            var low = 0.0, high = c
            for _ in 0..<16 { let mid = (low + high) / 2; if fits(convert(mid)) { low = mid } else { high = mid } }
            strength = low
        }
        let v = convert(strength)
        func channel(_ v: Double) -> Double { Self.gamma(min(1, max(0, v))) }
        self.init(channel(v.0), channel(v.1), channel(v.2))
    }

    /// This color if it stands out from every one of `surfaces`; otherwise the same hue made just dark enough (on light
    /// surfaces) or light enough (on dark ones) that it does.
    func standingOut(from surfaces: [RGB], by ratio: Double, dark: Bool) -> RGB {
        // Checked as it will be drawn, rounded to a hex color.
        func enough(_ c: RGB) -> Bool { let drawn = RGB(hex: c.hex); return surfaces.allSatisfy { drawn.contrast($0) >= ratio } }
        if enough(self) { return self }
        let own = lch
        var near = own.l, far = dark ? 1.0 : 0.0
        for _ in 0..<18 { let mid = (near + far) / 2; if enough(RGB(l: mid, c: own.c, h: own.h)) { far = mid } else { near = mid } }
        return RGB(l: far, c: own.c, h: own.h)
    }
}

/// The colors to choose from: Memo's eight, and everything between each and the next. A place on it is 0...1.
enum AccentScale {
    static let stops = Settings.accents
    private static let colors = stops.map { RGB(hex: $0.hex) }
    static func place(ofStop i: Int) -> Double { Double(i) / Double(stops.count - 1) }

    static func hex(at place: Double) -> String {
        let at = min(1, max(0, place)) * Double(stops.count - 1), i = min(stops.count - 2, Int(at)), t = at - Double(i)
        if t < 0.0001 { return stops[i].hex }
        if t > 0.9999 { return stops[i + 1].hex }
        let a = colors[i].lch, b = colors[i + 1].lch
        // Graphite has next to no hue of its own, so the way to it only fades.
        let from = a.c < 0.03 ? b.h : a.h, to = b.c < 0.03 ? a.h : b.h
        var turn = to - from
        if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
        return RGB(l: a.l + (b.l - a.l) * t, c: a.c + (b.c - a.c) * t, h: from + turn * t).hex
    }

    /// Where a color is on the scale, or the place that looks most like it.
    static func place(of hex: String) -> Double {
        if let i = stops.firstIndex(where: { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }) { return place(ofStop: i) }
        let c = RGB(hex: hex).lch
        return samples.min { distance($0.lch, c) < distance($1.lch, c) }!.place
    }
    private static let samples = (0...700).map { i in (place: Double(i) / 700, lch: RGB(hex: hex(at: Double(i) / 700)).lch) }
    private static func distance(_ a: (l: Double, c: Double, h: Double), _ b: (l: Double, c: Double, h: Double)) -> Double {
        let x = a.c * cos(a.h) - b.c * cos(b.h), y = a.c * sin(a.h) - b.c * sin(b.h)
        return (a.l - b.l) * (a.l - b.l) + x * x + y * y
    }

    /// Letting go near one of the eight colors gives exactly that one.
    static func snapped(_ place: Double) -> Double {
        let nearest = (place * Double(stops.count - 1)).rounded() / Double(stops.count - 1)
        return abs(place - nearest) < 0.016 ? nearest : min(1, max(0, place))
    }
    static func name(at place: Double) -> String {
        let at = min(1, max(0, place)) * Double(stops.count - 1), low = Int(at.rounded(.down)), high = Int(at.rounded(.up))
        return low == high ? stops[low].name : "Between \(stops[low].name) and \(stops[high].name)"
    }
}

/// Picks a color by sliding between Memo's eight, which are the dots on the track. The track shows each color as Memo
/// will use it in this mode.
struct AccentSlider: View {
    var label: String
    var theme: Theme
    @Binding var hex: String
    /// While dragging, the exact place: many places next to each other round to one color.
    @State private var dragged: Double?
    static let height: CGFloat = 22, thumb: CGFloat = 20

    var body: some View {
        let place = dragged ?? AccentScale.place(of: hex)
        GeometryReader { box in
            let room = box.size.width - Self.thumb
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: (0...42).map { theme.visible(AccentScale.hex(at: Double($0) / 42)) }, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 8).padding(.horizontal, Self.thumb / 2 - 4)
                ForEach(AccentScale.stops.indices, id: \.self) { i in
                    Circle().fill(theme.page).frame(width: 4, height: 4).offset(x: Self.thumb / 2 - 2 + room * AccentScale.place(ofStop: i))
                }
                Circle().fill(theme.visible(hex)).overlay(Circle().strokeBorder(theme.page, lineWidth: 2.5)).overlay(Circle().strokeBorder(theme.muted, lineWidth: 0.75))
                    .frame(width: Self.thumb, height: Self.thumb).offset(x: room * place)
            }
            .frame(height: Self.height).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { pick(($0.location.x - Self.thumb / 2) / room) }
                .onEnded { _ in dragged = nil })
        }
        .frame(height: Self.height)
        .help(AccentScale.name(at: place))
        .focusable(interactions: .activate)
        .onKeyPress(.leftArrow) { pick(place - 0.02); dragged = nil; return .handled }
        .onKeyPress(.rightArrow) { pick(place + 0.02); dragged = nil; return .handled }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { place }, set: { hex = AccentScale.hex(at: AccentScale.snapped($0)) }), in: 0...1) { Text(label) }.accessibilityValue(AccentScale.name(at: place))
        }
    }

    private func pick(_ place: Double) {
        let place = AccentScale.snapped(place), color = AccentScale.hex(at: place)
        dragged = place
        if color != hex { hex = color }
    }
}
